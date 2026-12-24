import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/attendance_dao.dart';
import 'package:qrscan_flutter/features/attendance/attendance_account_resolver.dart';
import 'package:qrscan_flutter/features/transfer/backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

typedef CloudAutoBackupNowProvider = DateTime Function();

class CloudAutoBackupService {
  const CloudAutoBackupService({
    required this.database,
    BackupService? backupService,
    CloudBackupService? cloudBackupService,
    AttendanceAccountResolver? attendanceAccountResolver,
    Future<Directory> Function()? documentsDirectoryProvider,
    CloudAutoBackupNowProvider? nowProvider,
  })  : _backupService = backupService,
        _cloudBackupService = cloudBackupService,
        _attendanceAccountResolver = attendanceAccountResolver,
        _documentsDirectoryProvider = documentsDirectoryProvider,
        _nowProvider = nowProvider;

  final AppDatabase database;
  final BackupService? _backupService;
  final CloudBackupService? _cloudBackupService;
  final AttendanceAccountResolver? _attendanceAccountResolver;
  final Future<Directory> Function()? _documentsDirectoryProvider;
  final CloudAutoBackupNowProvider? _nowProvider;

  static const _settingsFileName = 'cloud_auto_backup_state.json';

  /// 库存及未变化的签到每天备份；签到变化不受该间隔限制。
  static const Duration autoBackupInterval = Duration(hours: 24);

  Future<CloudAutoBackupResult> runIfDue() async {
    final now = (_nowProvider ?? DateTime.now)();
    final state = await _readState();

    final businessDue = _isDue(state.lastBusinessRunAt, now);
    final cloudService = _cloudBackupService ??
        CloudBackupService(api: SupabaseCloudBackupApi());
    final session = await cloudService.loadSavedSession();
    if (session == null) {
      return const CloudAutoBackupResult.skipped('no_cloud_session');
    }

    var businessUploaded = false;
    var attendanceUploaded = false;
    String? attendanceAccountKey;
    String? attendanceFingerprint;
    final errors = <String>[];

    if (session.canUpload && businessDue) {
      try {
        final backupService = _backupService ??
            BackupService(
              databaseFileName: 'jiemei.sqlite',
              nowProvider: _nowProvider,
            );
        final package = await backupService.createSharePackage();
        await cloudService.uploadPackage(
          session: session,
          packageFile: File(package.filePath),
        );
        businessUploaded = true;
      } catch (error) {
        errors.add('business: $error');
      }
    }

    try {
      // Bind the exported rows and remote path to this exact cloud session.
      final accountKey = _attendanceAccountResolver == null
          ? AttendanceAccountResolver.normalize(session.email)
          : await _attendanceAccountResolver.resolve();
      if (accountKey != AttendanceAccountResolver.normalize(session.email) ||
          accountKey == AttendanceAccountResolver.localAccountKey) {
        throw StateError('签到账号与云账号不一致，未上传');
      }
      final dao = AttendanceDao(database, accountKey: accountKey);
      final jsonText = await dao.exportAttendanceJson();
      final snapshot = jsonDecode(jsonText) as Map<String, dynamic>;
      // Export time changes on every check and is not a business change.
      snapshot.remove('exportedAt');
      final fingerprint =
          sha256.convert(utf8.encode(jsonEncode(snapshot))).toString();
      final attendanceDue = state.lastAttendanceAccountKey != accountKey ||
          state.lastAttendanceFingerprint != fingerprint ||
          _isDue(state.lastAttendanceRunAt, now);
      // A fresh install, failed restore or cleared account must not replace
      // its only remote attendance backup with an empty snapshot.
      if ((snapshot['records'] as List).isNotEmpty && attendanceDue) {
        await cloudService.uploadAttendanceBackup(
          session: session,
          accountKey: accountKey,
          jsonText: jsonText,
        );
        attendanceUploaded = true;
        attendanceAccountKey = accountKey;
        attendanceFingerprint = fingerprint;
      }
    } catch (error) {
      errors.add('attendance: $error');
    }

    if (businessUploaded || attendanceUploaded) {
      await _writeState(
        _CloudAutoBackupState(
          lastBusinessRunAt: businessUploaded ? now : state.lastBusinessRunAt,
          lastAttendanceRunAt:
              attendanceUploaded ? now : state.lastAttendanceRunAt,
          lastAttendanceAccountKey:
              attendanceAccountKey ?? state.lastAttendanceAccountKey,
          lastAttendanceFingerprint:
              attendanceFingerprint ?? state.lastAttendanceFingerprint,
        ),
      );
    }

    return CloudAutoBackupResult(
      ran: businessUploaded || attendanceUploaded,
      businessUploaded: businessUploaded,
      attendanceUploaded: attendanceUploaded,
      errors: errors,
    );
  }

  bool _isDue(DateTime? lastRunAt, DateTime now) {
    if (lastRunAt == null) {
      return true;
    }
    return now.difference(lastRunAt) >= autoBackupInterval;
  }

  Future<_CloudAutoBackupState> _readState() async {
    final file = await _settingsFile();
    if (!await file.exists()) {
      return const _CloudAutoBackupState();
    }
    try {
      final decoded = jsonDecode(await SecurityFiles.readText(file) ?? '');
      if (decoded is Map<String, dynamic>) {
        return _CloudAutoBackupState(
          lastBusinessRunAt: _parseDate(decoded['lastBusinessRunAt']),
          lastAttendanceRunAt: _parseDate(decoded['lastAttendanceRunAt']),
          lastAttendanceAccountKey:
              decoded['lastAttendanceAccountKey'] as String?,
          lastAttendanceFingerprint:
              decoded['lastAttendanceFingerprint'] as String?,
        );
      }
    } catch (_) {}
    return const _CloudAutoBackupState();
  }

  Future<void> _writeState(_CloudAutoBackupState state) async {
    final file = await _settingsFile();
    await file.parent.create(recursive: true);
    await SecurityFiles.writeText(
        file,
        jsonEncode({
          'lastBusinessRunAt': state.lastBusinessRunAt?.toIso8601String(),
          'lastAttendanceRunAt': state.lastAttendanceRunAt?.toIso8601String(),
          'lastAttendanceAccountKey': state.lastAttendanceAccountKey,
          'lastAttendanceFingerprint': state.lastAttendanceFingerprint,
        }));
  }

  Future<File> _settingsFile() async {
    final docs = await (_documentsDirectoryProvider ?? appDocumentsDirectory)();
    return File(p.join(docs.path, _settingsFileName));
  }

  static DateTime? _parseDate(Object? value) {
    if (value == null) {
      return null;
    }
    return DateTime.tryParse(value.toString());
  }
}

class CloudAutoBackupResult {
  const CloudAutoBackupResult({
    required this.ran,
    required this.businessUploaded,
    required this.attendanceUploaded,
    this.errors = const [],
  });

  const CloudAutoBackupResult.skipped(String reason)
      : ran = false,
        businessUploaded = false,
        attendanceUploaded = false,
        errors = const [];

  final bool ran;
  final bool businessUploaded;
  final bool attendanceUploaded;
  final List<String> errors;
}

class _CloudAutoBackupState {
  const _CloudAutoBackupState({
    this.lastBusinessRunAt,
    this.lastAttendanceRunAt,
    this.lastAttendanceAccountKey,
    this.lastAttendanceFingerprint,
  });

  final DateTime? lastBusinessRunAt;
  final DateTime? lastAttendanceRunAt;
  final String? lastAttendanceAccountKey;
  final String? lastAttendanceFingerprint;
}
