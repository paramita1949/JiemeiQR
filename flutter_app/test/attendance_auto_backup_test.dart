import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/attendance_dao.dart';
import 'package:qrscan_flutter/features/transfer/backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_auto_backup_service.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

class _Cloud extends CloudBackupService {
  _Cloud() : super(api: SupabaseCloudBackupApi());
  CloudBackupSession? session = const CloudBackupSession(
      email: 'worker@example.test',
      role: CloudBackupRole.viewer,
      accessToken: 'fixture');
  final uploads = <Map<String, dynamic>>[];
  bool fail = false;
  Completer<void>? gate;
  Completer<void>? entered;
  @override
  Future<CloudBackupSession?> loadSavedSession() async => session;
  @override
  Future<void> uploadAttendanceBackup(
      {required CloudBackupSession session,
      required String accountKey,
      required String jsonText}) async {
    entered?.complete();
    await gate?.future;
    if (fail) {
      throw const CloudBackupRequestException(
          statusCode: 503, message: 'fixture offline');
    }
    final payload = jsonDecode(jsonText) as Map<String, dynamic>;
    expect(payload['accountKey'], accountKey);
    uploads.add(payload);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late Directory root;
  late _Cloud cloud;
  late DateTime now;
  const account = 'worker@example.test';
  CloudAutoBackupService service() => CloudAutoBackupService(
      database: db,
      cloudBackupService: cloud,
      documentsDirectoryProvider: () async => root,
      nowProvider: () => now);
  AttendanceDao dao([String key = account]) =>
      AttendanceDao(db, accountKey: key);
  File stateFile() => File(p.join(root.path, 'cloud_auto_backup_state.json'));
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    root = await Directory.systemTemp.createTemp('attendance-auto-');
    cloud = _Cloud();
    now = DateTime(2026, 12, 24, 8);
  });
  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });
  test(
      'check-in and checkout upload within 24h; unchanged data does not upload',
      () async {
    await dao().checkInOrOut(now: now);
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    now = now.add(const Duration(minutes: 1));
    expect((await service().runIfDue()).attendanceUploaded, isFalse);
    now = DateTime(2026, 12, 24, 17);
    await dao().checkInOrOut(now: now);
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    expect(cloud.uploads.length, 2);
    expect((cloud.uploads.last['records'] as List).single['checkOutAt'],
        isNotNull);
    debugPrint(
        'check-in=uploaded; unchanged=skipped; checkout=uploaded before 24h');
  });
  test(
      'failed checkout remains pending across service restart and retries latest data',
      () async {
    await dao().checkInOrOut(now: now);
    await service().runIfDue();
    final previous = await stateFile().readAsString();
    now = DateTime(2026, 12, 24, 17);
    await dao().checkInOrOut(now: now);
    cloud.fail = true;
    final failed = await service().runIfDue();
    expect(failed.attendanceUploaded, isFalse);
    expect(failed.errors.single, startsWith('attendance:'));
    expect(await stateFile().readAsString(), previous);
    cloud.fail = false;
    now = now.add(const Duration(minutes: 1));
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    expect(cloud.uploads.length, 2);
    debugPrint(
        'offline=error, success state unchanged; next check=latest checkout uploaded');
  });
  test(
      'empty attendance never overwrites cloud even with a rule or after clearing',
      () async {
    await dao().getRule();
    expect((await service().runIfDue()).attendanceUploaded, isFalse);
    expect(cloud.uploads, isEmpty);
    await dao().checkInOrOut(now: now);
    await service().runIfDue();
    await dao().clearCurrentAccountAttendance();
    now = now.add(const Duration(days: 1));
    expect((await service().runIfDue()).attendanceUploaded, isFalse);
    expect(cloud.uploads.length, 1);
    debugPrint('empty/rule-only/cleared=no attendance upload');
  });
  test(
      'account switches cannot reuse another account success state or upload local rows',
      () async {
    await dao().checkInOrOut(now: now);
    await dao('local').checkInOrOut(now: now);
    await service().runIfDue();
    const other = 'other@example.test';
    cloud.session = const CloudBackupSession(
        email: other, role: CloudBackupRole.viewer, accessToken: 'fixture-2');
    await dao(other).checkInOrOut(now: now);
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    expect(cloud.uploads.map((e) => e['accountKey']), [account, other]);
    expect((cloud.uploads.last['records'] as List).single['accountKey'], other);
  });
  test('legacy time-only state migrates without delaying an existing check-in',
      () async {
    await dao().checkInOrOut(now: now);
    await stateFile().writeAsString(
        jsonEncode({'lastAttendanceRunAt': now.toIso8601String()}));
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    expect((await service().runIfDue()).attendanceUploaded, isFalse);
  });
  test('rule edits and manual correction are backed up without waiting a day',
      () async {
    await dao().checkInOrOut(now: now);
    await service().runIfDue();
    await dao()
        .saveRule(const AttendanceRulesCompanion(hourlyWage: Value(25.0)));
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    final row = (await db.select(db.attendanceRecords).get()).single;
    await dao().updateRecordManual(recordId: row.id, note: 'corrected');
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    expect(cloud.uploads.length, 3);
  });
  test('a change while uploading is detected on the next check', () async {
    await dao().checkInOrOut(now: now);
    cloud.gate = Completer<void>();
    cloud.entered = Completer<void>();
    final pending = service().runIfDue();
    await cloud.entered!.future;
    now = DateTime(2026, 12, 24, 17);
    await dao().checkInOrOut(now: now);
    cloud.gate!.complete();
    await pending;
    cloud.entered = null;
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
    expect(cloud.uploads.length, 2);
  });
  test('no cloud session leaves data local; login uploads pending check-in',
      () async {
    await dao().checkInOrOut(now: now);
    final session = cloud.session;
    cloud.session = null;
    expect((await service().runIfDue()).ran, isFalse);
    expect(await stateFile().exists(), isFalse);
    cloud.session = session;
    expect((await service().runIfDue()).attendanceUploaded, isTrue);
  });
  test(
      'inventory still runs daily, independently of attendance changes and failures',
      () async {
    cloud.session = const CloudBackupSession(
        email: account, role: CloudBackupRole.admin, accessToken: 'fixture');
    final business = _Business(root);
    final admin = _AdminCloud(cloud.session!);
    CloudAutoBackupService auto() => CloudAutoBackupService(
        database: db,
        cloudBackupService: admin,
        backupService: business,
        documentsDirectoryProvider: () async => root,
        nowProvider: () => now);
    await dao().checkInOrOut(now: now);
    expect((await auto().runIfDue()).businessUploaded, isTrue);
    now = DateTime(2026, 12, 24, 17);
    await dao().checkInOrOut(now: now);
    final changed = await auto().runIfDue();
    expect(changed.businessUploaded, isFalse);
    expect(changed.attendanceUploaded, isTrue);
    expect(business.calls, 1);
    now = DateTime(2026, 12, 25, 8);
    admin.fail = true;
    final daily = await auto().runIfDue();
    expect(daily.businessUploaded, isTrue);
    expect(business.calls, 2);
  });
}

class _Business extends BackupService {
  _Business(this.root) : super(databaseFileName: 'fixture.sqlite');
  final Directory root;
  int calls = 0;
  @override
  Future<SharePackageResult> createSharePackage({String? snapshotPath}) async {
    calls++;
    final file = File(p.join(root.path, 'fixture.jiemei'));
    await file.writeAsBytes([1, 2, 3]);
    return SharePackageResult(
        fileName: 'fixture.jiemei',
        filePath: file.path,
        createdAt: DateTime(2026));
  }
}

class _AdminCloud extends _Cloud {
  _AdminCloud(CloudBackupSession value) {
    session = value;
  }
  @override
  Future<void> uploadPackage(
      {required CloudBackupSession session, required File packageFile}) async {}
}
