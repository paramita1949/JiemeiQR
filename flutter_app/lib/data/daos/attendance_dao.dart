import 'dart:convert';
import 'dart:io';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/shared/utils/attendance_notification_log.dart';
import 'package:qrscan_flutter/shared/utils/attendance_backup_name.dart';

class AttendanceDao {
  AttendanceDao(
    this._db, {
    String accountKey = 'local',
  }) : accountKey = _normalizeAccountKey(accountKey);

  final AppDatabase _db;
  final String accountKey;

  static const int _payrollBlockMinutes = 30;

  static String _normalizeAccountKey(String value) {
    final trimmed = value.trim().toLowerCase();
    return trimmed.isEmpty ? 'local' : trimmed;
  }

  Future<bool> adoptLegacyLocalDataIfAccountEmpty() async {
    if (accountKey == 'local') {
      return false;
    }
    final currentRows = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.accountKey.equals(accountKey))
          ..limit(1))
        .get();
    if (currentRows.isNotEmpty) {
      return false;
    }
    final legacyRows = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.accountKey.equals('local'))
          ..limit(1))
        .get();
    if (legacyRows.isEmpty) {
      return false;
    }

    await _db.transaction(() async {
      await (_db.delete(_db.attendanceRules)
            ..where((t) => t.accountKey.equals(accountKey)))
          .go();
      await (_db.update(_db.attendanceRules)
            ..where((t) => t.accountKey.equals('local')))
          .write(AttendanceRulesCompanion(accountKey: Value(accountKey)));
      await (_db.update(_db.attendanceRecords)
            ..where((t) => t.accountKey.equals('local')))
          .write(AttendanceRecordsCompanion(accountKey: Value(accountKey)));
      await (_db.update(_db.patchRequests)
            ..where((t) => t.accountKey.equals('local')))
          .write(PatchRequestsCompanion(accountKey: Value(accountKey)));
      await (_db.update(_db.geofenceDailyStates)
            ..where((t) => t.accountKey.equals('local')))
          .write(GeofenceDailyStatesCompanion(accountKey: Value(accountKey)));
    });
    return true;
  }

  Future<AttendanceRule> getRule() async {
    final existing = await (_db.select(
      _db.attendanceRules,
    )
          ..where((t) => t.accountKey.equals(accountKey))
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) return existing;
    await _db
        .into(_db.attendanceRules)
        .insert(AttendanceRulesCompanion(accountKey: Value(accountKey)));
    return (_db.select(_db.attendanceRules)
          ..where((t) => t.accountKey.equals(accountKey))
          ..limit(1))
        .getSingle();
  }

  Future<void> saveRule(AttendanceRulesCompanion companion) async {
    if (companion.workStartTime.present) {
      _parseWorkTimeMinutes(companion.workStartTime.value, 'workStartTime');
    }
    if (companion.workEndTime.present) {
      _parseWorkTimeMinutes(companion.workEndTime.value, 'workEndTime');
    }
    if (companion.restStartTime.present) {
      _parseRestStartMinutes(companion.restStartTime.value);
    }
    if (companion.restMinutes.present) {
      _validateRestMinutes(companion.restMinutes.value);
    }
    final rule = await getRule();
    await (_db.update(_db.attendanceRules)
          ..where(
              (t) => t.id.equals(rule.id) & t.accountKey.equals(accountKey)))
        .write(
      companion.copyWith(updatedAt: Value(DateTime.now())),
    );
  }

  /// 清理当前账号的签到记录及签到附属状态，不删除计薪规则或其他业务数据。
  Future<void> clearCurrentAccountAttendance() async {
    await _db.transaction(() async {
      await (_db.delete(_db.geofenceDailyStates)
            ..where((t) => t.accountKey.equals(accountKey)))
          .go();
      await (_db.delete(_db.patchRequests)
            ..where((t) => t.accountKey.equals(accountKey)))
          .go();
      await (_db.delete(_db.attendanceRecords)
            ..where((t) => t.accountKey.equals(accountKey)))
          .go();
    });
  }

  Future<void> checkInOrOut({DateTime? now}) async {
    final ts = now ?? DateTime.now();
    final day = DateTime(ts.year, ts.month, ts.day);
    final rule = await getRule();
    final existing = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.accountKey.equals(accountKey) & t.day.equals(day)))
        .getSingleOrNull();
    if (existing == null) {
      final id = await _db.into(_db.attendanceRecords).insert(
            AttendanceRecordsCompanion.insert(
              accountKey: Value(accountKey),
              day: day,
              checkInAt: Value(ts),
              updatedAt: Value(ts),
            ),
          );
      final inserted = await (_db.select(_db.attendanceRecords)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      await _saveNormalizedRecord(inserted, rule: rule);
      return;
    }
    if (existing.checkOutAt != null) return;

    final updated = existing.copyWith(
      checkOutAt: Value(ts),
      updatedAt: ts,
    );
    await _saveNormalizedRecord(updated, rule: rule, onlyIfNotCheckedOut: true);
  }

  /// 通知只签退载荷指定的记录，不创建签到，不覆盖已有签退。
  Future<bool> checkoutFromReminder({
    required int recordId,
    required DateTime expectedCheckInAt,
    required DateTime reminderAt,
    DateTime? now,
  }) async {
    final ts = now ?? DateTime.now();
    Future<bool> rejected(String reason) async {
      await AttendanceNotificationLog.write(
          'checkout_rejected', {'recordId': recordId, 'reason': reason});
      return false;
    }

    return _db.transaction(() async {
      final row = await (_db.select(_db.attendanceRecords)
            ..where(
                (t) => t.id.equals(recordId) & t.accountKey.equals(accountKey)))
          .getSingleOrNull();
      if (row == null) return rejected('record_not_found');
      if (row.checkInAt != expectedCheckInAt) {
        return rejected('checkin_changed');
      }
      if (row.checkOutAt != null) return rejected('already_checked_out');
      final rule = await getRule();
      final due = checkoutReminderTime(row.day, rule);
      if (!rule.checkoutReminderEnabled) return rejected('reminder_disabled');
      if (due != reminderAt) return rejected('reminder_time_changed');
      if (ts.isBefore(due)) return rejected('before_reminder_time');
      if (!ts.isBefore(due.add(const Duration(hours: 12)))) {
        return rejected('reminder_expired');
      }
      if (expectedCheckInAt.isAfter(due)) {
        return rejected('checkin_after_reminder');
      }
      final count = await _saveNormalizedRecord(
        row.copyWith(checkOutAt: Value(ts)),
        rule: rule,
        onlyIfNotCheckedOut: true,
      );
      return count == 1;
    });
  }

  static DateTime checkoutReminderTime(DateTime day, AttendanceRule rule) {
    final start = _parseWorkTimeMinutes(rule.workStartTime, 'workStartTime');
    final end = _parseWorkTimeMinutes(rule.workEndTime, 'workEndTime');
    return DateTime(day.year, day.month, day.day + (end <= start ? 1 : 0),
        end ~/ 60, end % 60);
  }

  Future<GeofenceDecision> handleGeofenceTransition({
    required bool isInsideNow,
    DateTime? now,
  }) async {
    final ts = now ?? DateTime.now();
    final day = DateTime(ts.year, ts.month, ts.day);
    final rule = await getRule();
    if (!rule.geofenceEnabled) {
      return const GeofenceDecision(triggered: false, reason: '围栏未启用');
    }

    final daily = await (_db.select(_db.geofenceDailyStates)
          ..where((t) => t.accountKey.equals(accountKey) & t.day.equals(day)))
        .getSingleOrNull();
    final wasInside = daily?.wasInside ?? false;
    final hasTriggered = daily?.triggered ?? false;

    final todayRecord = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.accountKey.equals(accountKey) & t.day.equals(day)))
        .getSingleOrNull();
    final alreadyCheckedIn = todayRecord?.checkInAt != null;

    final enteredFence = !wasInside && isInsideNow;
    final shouldTrigger = enteredFence &&
        !hasTriggered &&
        !alreadyCheckedIn &&
        rule.checkinReminderEnabled;

    if (daily == null) {
      await _db.into(_db.geofenceDailyStates).insert(
            GeofenceDailyStatesCompanion.insert(
              accountKey: Value(accountKey),
              day: day,
              wasInside: Value(isInsideNow),
              triggered: Value(shouldTrigger),
              triggeredCount: Value(shouldTrigger ? 1 : 0),
              lastTriggeredAt: Value(shouldTrigger ? ts : null),
              updatedAt: Value(ts),
            ),
          );
    } else {
      await (_db.update(_db.geofenceDailyStates)
            ..where((t) => t.id.equals(daily.id)))
          .write(
        GeofenceDailyStatesCompanion(
          wasInside: Value(isInsideNow),
          triggered: Value(hasTriggered || shouldTrigger),
          triggeredCount: Value(
            daily.triggeredCount + (shouldTrigger ? 1 : 0),
          ),
          lastTriggeredAt: Value(
            shouldTrigger ? ts : daily.lastTriggeredAt,
          ),
          updatedAt: Value(ts),
        ),
      );
    }

    if (!enteredFence) {
      return const GeofenceDecision(triggered: false, reason: '未发生进围栏事件');
    }
    if (alreadyCheckedIn) {
      return const GeofenceDecision(triggered: false, reason: '今日已签到');
    }
    if (hasTriggered) {
      return const GeofenceDecision(triggered: false, reason: '今日已触发过提醒');
    }
    if (!rule.checkinReminderEnabled) {
      return const GeofenceDecision(triggered: false, reason: '上班提醒未启用');
    }
    await _saveAutomaticGeofenceCheckIn(ts, rule: rule);
    return GeofenceDecision(
      triggered: true,
      reason: '进入围栏，已自动上班签到',
      popupText: _normalizedPopupText(rule.autoCheckinPopupText),
    );
  }

  String? _normalizedPopupText(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _saveAutomaticGeofenceCheckIn(
    DateTime ts, {
    required AttendanceRule rule,
  }) async {
    final day = DateTime(ts.year, ts.month, ts.day);
    final existing = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.accountKey.equals(accountKey) & t.day.equals(day)))
        .getSingleOrNull();

    if (existing == null) {
      final id = await _db.into(_db.attendanceRecords).insert(
            AttendanceRecordsCompanion.insert(
              accountKey: Value(accountKey),
              day: day,
              checkInAt: Value(ts),
              source: const Value('geofence_auto'),
              updatedAt: Value(ts),
            ),
          );
      final inserted = await (_db.select(_db.attendanceRecords)
            ..where((t) => t.id.equals(id)))
          .getSingle();
      await _saveNormalizedRecord(inserted, rule: rule);
      return;
    }

    if (existing.checkInAt != null) return;
    final updated = existing.copyWith(
      checkInAt: Value(ts),
      source: 'geofence_auto',
      updatedAt: ts,
    );
    await _saveNormalizedRecord(updated, rule: rule);
  }

  Future<GeofenceDailyState?> getTodayGeofenceState({DateTime? now}) async {
    final ts = now ?? DateTime.now();
    final day = DateTime(ts.year, ts.month, ts.day);
    return (_db.select(_db.geofenceDailyStates)
          ..where((t) => t.accountKey.equals(accountKey) & t.day.equals(day)))
        .getSingleOrNull();
  }

  Future<List<AttendanceRecord>> recordsByMonth(DateTime month) async {
    final from = DateTime(month.year, month.month, 1);
    final to = DateTime(month.year, month.month + 1, 1);
    final rows = await (_db.select(_db.attendanceRecords)
          ..where((t) =>
              t.accountKey.equals(accountKey) &
              t.day.isBiggerOrEqualValue(from) &
              t.day.isSmallerThanValue(to))
          ..orderBy([(t) => OrderingTerm.desc(t.day)]))
        .get();
    return _refreshCalculatedHours(rows);
  }

  Future<List<DateTime>> recordedMonths() async {
    final rows = await (_db.select(_db.attendanceRecords)
          ..where((t) => t.accountKey.equals(accountKey)))
        .get();
    final keys = <String, DateTime>{};
    for (final row in rows) {
      final month = DateTime(row.day.year, row.day.month, 1);
      keys['${month.year}-${month.month}'] = month;
    }
    final months = keys.values.toList()..sort((a, b) => a.compareTo(b));
    return months;
  }

  Future<MonthAttendanceStats> monthStats(DateTime month) async {
    final rows = await recordsByMonth(month);
    final totalWorkdays = rows.length;
    var present = 0;
    var late = 0;
    var absent = 0;
    var leave = 0;
    var pendingPatch = 0;
    var patched = 0;
    var overtime = 0.0;
    var leaveMinutes = 0;
    var workedMinutes = 0;
    var payableMinutes = 0;
    var payableAmount = 0.0;
    var payableRecordCount = 0;
    for (final row in rows) {
      if (row.checkInAt != null || row.checkOutAt != null) present += 1;
      if (row.isLate) late += 1;
      if (row.isAbsent) absent += 1;
      if (row.isLeave) leave += 1;
      if (row.needsPatch) pendingPatch += 1;
      if (row.patched) patched += 1;
      overtime += row.overtimeHoursRounded;
      leaveMinutes += row.leaveMinutes;
      workedMinutes += row.workedMinutes;
      payableMinutes += row.payableMinutes;
      payableAmount += row.payableAmount;
      if (row.payableMinutes > 0) payableRecordCount += 1;
    }
    final hasRecords = rows.isNotEmpty;
    final fullAttendance = hasRecords &&
        absent == 0 &&
        leave == 0 &&
        late == 0 &&
        pendingPatch == 0;
    return MonthAttendanceStats(
      presentDays: present,
      lateCount: late,
      absentDays: absent,
      leaveDays: leave,
      pendingPatchCount: pendingPatch,
      patchedCount: patched,
      overtimeHours: overtime,
      leaveMinutes: leaveMinutes,
      fullAttendance: fullAttendance,
      hasRecords: hasRecords,
      workdayCount: totalWorkdays,
      workedMinutes: workedMinutes,
      payableMinutes: payableMinutes,
      payableAmount: payableAmount,
      payableRecordCount: payableRecordCount,
    );
  }

  Future<String> exportAttendanceJson() async {
    final rules = await (_db.select(_db.attendanceRules)
          ..where((t) => t.accountKey.equals(accountKey)))
        .get();
    final records = await _refreshCalculatedHours(
      await (_db.select(_db.attendanceRecords)
            ..where((t) => t.accountKey.equals(accountKey)))
          .get(),
    );
    final requests = await (_db.select(_db.patchRequests)
          ..where((t) => t.accountKey.equals(accountKey)))
        .get();
    final geofenceStates = await (_db.select(_db.geofenceDailyStates)
          ..where((t) => t.accountKey.equals(accountKey)))
        .get();
    return jsonEncode({
      'type': 'attendance-backup',
      'version': 4,
      'schemaVersion': _db.schemaVersion,
      'accountKey': accountKey,
      'exportedAt': DateTime.now().toIso8601String(),
      'rules': rules.map((e) => e.toJson()).toList(),
      'records': records.map((e) => e.toJson()).toList(),
      'patchRequests': requests.map((e) => e.toJson()).toList(),
      'geofenceDailyStates': geofenceStates.map((e) => e.toJson()).toList(),
    });
  }

  Future<AttendanceBackupSnapshot> createAttendanceBackup() async {
    final json = await exportAttendanceJson();
    final dir = await _attendanceBackupDir();
    final name = attendanceBackupName(DateTime.now());
    var file = File(p.join(dir.path, '$name.attendance.json'));
    var sequence = 2;
    // Exclusive creation also protects simultaneous exports from overwriting.
    while (true) {
      try {
        await file.create(exclusive: true);
        break;
      } on FileSystemException {
        if (!await file.exists()) rethrow;
        file = File(p.join(dir.path, '$name($sequence).attendance.json'));
        sequence++;
      }
    }
    await SecurityFiles.writeText(file, json);
    return AttendanceBackupSnapshot(
      fileName: p.basename(file.path),
      filePath: file.path,
      createdAt: await file.lastModified(),
      sizeBytes: await file.length(),
    );
  }

  Future<List<AttendanceBackupSnapshot>> listAttendanceBackups() async {
    final dir = await _attendanceBackupDir();
    final files = await dir
        .list()
        .where((e) => e is File)
        .cast<File>()
        .where((f) => f.path.toLowerCase().endsWith('.attendance.json'))
        .toList();
    final snapshots = <AttendanceBackupSnapshot>[];
    for (final file in files) {
      snapshots.add(
        AttendanceBackupSnapshot(
          fileName: p.basename(file.path),
          filePath: file.path,
          createdAt: await file.lastModified(),
          sizeBytes: await file.length(),
        ),
      );
    }
    snapshots.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return snapshots;
  }

  Future<void> deleteAttendanceBackup(String path) async {
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> importAttendanceFromFilePath(
    String path, {
    required bool overwrite,
  }) async {
    final text = utf8.decode(await SecurityFiles.readBytes(File(path)));
    await importAttendanceJson(text, overwrite: overwrite);
  }

  Future<void> updateRecordManual({
    required int recordId,
    DateTime? checkInAt,
    DateTime? checkOutAt,
    bool? isAbsent,
    bool? isLeave,
    bool? isHoliday,
    String? note,
  }) async {
    final row = await (_db.select(_db.attendanceRecords)
          ..where(
              (t) => t.id.equals(recordId) & t.accountKey.equals(accountKey)))
        .getSingle();
    final rule = await getRule();
    final updated = row.copyWith(
      checkInAt: Value(checkInAt),
      checkOutAt: Value(checkOutAt),
      isAbsent: isHoliday == true ? false : (isAbsent ?? row.isAbsent),
      isLeave: isHoliday == true ? false : (isLeave ?? row.isLeave),
      isHoliday: isHoliday ?? row.isHoliday,
      note: Value(note ?? row.note),
      updatedAt: DateTime.now(),
    );
    await _saveNormalizedRecord(updated, rule: rule);
  }

  Future<void> deleteRecordById(int recordId) async {
    await (_db.delete(_db.attendanceRecords)
          ..where(
              (t) => t.id.equals(recordId) & t.accountKey.equals(accountKey)))
        .go();
  }

  Future<AttendanceRecord> getOrCreateRecordByDay(DateTime day) async {
    final normalized = DateTime(day.year, day.month, day.day);
    final existing = await (_db.select(_db.attendanceRecords)
          ..where((t) =>
              t.accountKey.equals(accountKey) & t.day.equals(normalized)))
        .getSingleOrNull();
    if (existing != null) return existing;
    final id = await _db.into(_db.attendanceRecords).insert(
          AttendanceRecordsCompanion.insert(
            accountKey: Value(accountKey),
            day: normalized,
          ),
        );
    return (_db.select(_db.attendanceRecords)..where((t) => t.id.equals(id)))
        .getSingle();
  }

  Future<void> importAttendanceJson(
    String jsonText, {
    required bool overwrite,
  }) async {
    final map = jsonDecode(jsonText) as Map<String, dynamic>;
    final type = map['type'] as String?;
    if (type != 'attendance-backup') {
      throw const FormatException('不是考勤备份文件');
    }
    final rules = (map['rules'] as List<dynamic>? ?? const []);
    final records = (map['records'] as List<dynamic>? ?? const []);
    final requests = (map['patchRequests'] as List<dynamic>? ?? const []);
    final geofenceStates =
        (map['geofenceDailyStates'] as List<dynamic>? ?? const []);

    await _db.transaction(() async {
      if (overwrite) {
        await (_db.delete(_db.geofenceDailyStates)
              ..where((t) => t.accountKey.equals(accountKey)))
            .go();
        await (_db.delete(_db.patchRequests)
              ..where((t) => t.accountKey.equals(accountKey)))
            .go();
        await (_db.delete(_db.attendanceRecords)
              ..where((t) => t.accountKey.equals(accountKey)))
            .go();
        await (_db.delete(_db.attendanceRules)
              ..where((t) => t.accountKey.equals(accountKey)))
            .go();
      }

      for (final raw in rules) {
        final rawMap = Map<String, dynamic>.from(raw as Map<String, dynamic>);
        rawMap.putIfAbsent('hourlyWage', () => 28.85);
        rawMap.putIfAbsent('restMinutes', () => 60);
        rawMap.putIfAbsent('restStartTime', () => '11:30');
        final row = AttendanceRule.fromJson(rawMap);
        _validateRestMinutes(row.restMinutes);
        _parseRestStartMinutes(row.restStartTime);
        _parseWorkTimeMinutes(row.workStartTime, 'workStartTime');
        _parseWorkTimeMinutes(row.workEndTime, 'workEndTime');
        if (overwrite) {
          await _db.into(_db.attendanceRules).insert(
                AttendanceRulesCompanion.insert(
                  accountKey: Value(accountKey),
                  workStartTime: Value(row.workStartTime),
                  workEndTime: Value(row.workEndTime),
                  hourlyWage: Value(row.hourlyWage),
                  restMinutes: Value(row.restMinutes),
                  restStartTime: Value(row.restStartTime),
                  lateGraceMinutes: Value(row.lateGraceMinutes),
                  weekendType: Value(row.weekendType),
                  overtimeRoundingMinutes: Value(row.overtimeRoundingMinutes),
                  officeLat: Value(row.officeLat),
                  officeLng: Value(row.officeLng),
                  officeRadiusMeters: Value(row.officeRadiusMeters),
                  geofenceEnabled: Value(row.geofenceEnabled),
                  checkinReminderEnabled: Value(row.checkinReminderEnabled),
                  checkoutReminderEnabled: Value(row.checkoutReminderEnabled),
                  autoCheckinPopupText: Value(row.autoCheckinPopupText),
                  updatedAt: Value(row.updatedAt),
                ),
              );
        } else {
          final existing = await (_db.select(_db.attendanceRules)
                ..where((t) => t.accountKey.equals(accountKey))
                ..limit(1))
              .getSingleOrNull();
          if (existing == null) {
            await _db.into(_db.attendanceRules).insert(
                  AttendanceRulesCompanion.insert(
                    accountKey: Value(accountKey),
                    workStartTime: Value(row.workStartTime),
                    workEndTime: Value(row.workEndTime),
                    hourlyWage: Value(row.hourlyWage),
                    restMinutes: Value(row.restMinutes),
                    restStartTime: Value(row.restStartTime),
                    lateGraceMinutes: Value(row.lateGraceMinutes),
                    weekendType: Value(row.weekendType),
                    overtimeRoundingMinutes: Value(row.overtimeRoundingMinutes),
                    officeLat: Value(row.officeLat),
                    officeLng: Value(row.officeLng),
                    officeRadiusMeters: Value(row.officeRadiusMeters),
                    geofenceEnabled: Value(row.geofenceEnabled),
                    checkinReminderEnabled: Value(row.checkinReminderEnabled),
                    checkoutReminderEnabled: Value(row.checkoutReminderEnabled),
                    autoCheckinPopupText: Value(row.autoCheckinPopupText),
                    updatedAt: Value(row.updatedAt),
                  ),
                );
          }
        }
      }

      for (final raw in records) {
        final rawMap = Map<String, dynamic>.from(raw as Map<String, dynamic>);
        rawMap.putIfAbsent('isHoliday', () => false);
        rawMap.putIfAbsent('workedMinutes', () => 0);
        rawMap.putIfAbsent('payableMinutes', () => 0);
        rawMap.putIfAbsent('payableAmount', () => 0.0);
        final row = AttendanceRecord.fromJson(rawMap);
        final sameDay = await (_db.select(_db.attendanceRecords)
              ..where((t) =>
                  t.accountKey.equals(accountKey) & t.day.equals(row.day)))
            .getSingleOrNull();
        if (sameDay == null || overwrite) {
          await _db.into(_db.attendanceRecords).insert(
                AttendanceRecordsCompanion.insert(
                  accountKey: Value(accountKey),
                  day: row.day,
                  checkInAt: Value(row.checkInAt),
                  checkOutAt: Value(row.checkOutAt),
                  isWorkday: Value(row.isWorkday),
                  isLate: Value(row.isLate),
                  isEarlyLeave: Value(row.isEarlyLeave),
                  isAbsent: Value(row.isAbsent),
                  isLeave: Value(row.isLeave),
                  isHoliday: Value(row.isHoliday),
                  isException: Value(row.isException),
                  needsPatch: Value(row.needsPatch),
                  patched: Value(row.patched),
                  overtimeMinutesRaw: Value(row.overtimeMinutesRaw),
                  leaveMinutes: Value(row.leaveMinutes),
                  overtimeHoursRounded: Value(row.overtimeHoursRounded),
                  workedMinutes: Value(row.workedMinutes),
                  payableMinutes: Value(row.payableMinutes),
                  payableAmount: Value(row.payableAmount),
                  source: Value(row.source),
                  note: Value(row.note),
                  createdAt: Value(row.createdAt),
                  updatedAt: Value(row.updatedAt),
                ),
                mode: InsertMode.insertOrReplace,
              );
        }
      }

      for (final raw in requests) {
        final row = PatchRequest.fromJson(raw as Map<String, dynamic>);
        await _db.into(_db.patchRequests).insert(
              PatchRequestsCompanion.insert(
                accountKey: Value(accountKey),
                day: row.day,
                patchType: row.patchType,
                requestedCheckInAt: Value(row.requestedCheckInAt),
                requestedCheckOutAt: Value(row.requestedCheckOutAt),
                reason: Value(row.reason),
                status: Value(row.status),
                createdAt: Value(row.createdAt),
                reviewedAt: Value(row.reviewedAt),
              ),
              mode: overwrite ? InsertMode.insertOrReplace : InsertMode.insert,
            );
      }

      for (final raw in geofenceStates) {
        final row = GeofenceDailyState.fromJson(raw as Map<String, dynamic>);
        final sameDay = await (_db.select(_db.geofenceDailyStates)
              ..where((t) =>
                  t.accountKey.equals(accountKey) & t.day.equals(row.day)))
            .getSingleOrNull();
        if (sameDay == null || overwrite) {
          await _db.into(_db.geofenceDailyStates).insert(
                GeofenceDailyStatesCompanion.insert(
                  accountKey: Value(accountKey),
                  day: row.day,
                  wasInside: Value(row.wasInside),
                  triggered: Value(row.triggered),
                  triggeredCount: Value(row.triggeredCount),
                  lastTriggeredAt: Value(row.lastTriggeredAt),
                  updatedAt: Value(row.updatedAt),
                ),
                mode: InsertMode.insertOrReplace,
              );
        }
      }
      await _refreshCalculatedHours(
        await (_db.select(_db.attendanceRecords)
              ..where((t) => t.accountKey.equals(accountKey)))
            .get(),
      );
    });
  }

  Future<Directory> _attendanceBackupDir() async {
    final docs = await appDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'attendance_backups'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<int> _saveNormalizedRecord(
    AttendanceRecord row, {
    required AttendanceRule rule,
    bool onlyIfNotCheckedOut = false,
  }) async {
    final checkIn = row.checkInAt;
    final checkOut = row.checkOutAt;
    final hasCheckIn = checkIn != null;
    final hasCheckOut = checkOut != null;
    final exception = (hasCheckIn ^ hasCheckOut) ||
        (checkIn != null && checkOut != null && checkOut.isBefore(checkIn));
    final needsPatch = exception;
    final patched = row.patched || (row.needsPatch && !needsPatch);
    final workedMinutes = _calculateWorkedMinutes(
      checkIn,
      checkOut,
      isHoliday: row.isHoliday,
      restMinutes: rule.restMinutes,
      restStartTime: rule.restStartTime,
      workStartTime: rule.workStartTime,
    );
    final payableMinutes = _calculatePayableMinutes(workedMinutes);
    final payableAmount = _calculatePayableAmount(
      payableMinutes,
      rule.hourlyWage,
    );

    return (_db.update(_db.attendanceRecords)
          ..where((t) =>
              t.id.equals(row.id) &
              t.accountKey.equals(accountKey) &
              (onlyIfNotCheckedOut
                  ? t.checkOutAt.isNull() &
                      (row.checkInAt == null
                          ? t.checkInAt.isNull()
                          : t.checkInAt.equals(row.checkInAt!))
                  : const Constant(true))))
        .write(
      AttendanceRecordsCompanion(
        checkInAt: Value(checkIn),
        checkOutAt: Value(checkOut),
        isLate: const Value(false),
        isEarlyLeave: const Value(false),
        isException: Value(exception),
        needsPatch: Value(needsPatch),
        overtimeMinutesRaw: const Value(0),
        leaveMinutes: const Value(0),
        overtimeHoursRounded: const Value(0),
        workedMinutes: Value(workedMinutes),
        payableMinutes: Value(payableMinutes),
        payableAmount: Value(payableAmount),
        isWorkday: const Value(true),
        isAbsent: const Value(false),
        isLeave: const Value(false),
        isHoliday: Value(row.isHoliday),
        patched: Value(patched),
        source: Value(row.source),
        note: Value(row.note),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 旧记录和旧备份从原始时间重算，只更新派生工时，避免重复扣休息。
  Future<List<AttendanceRecord>> _refreshCalculatedHours(
    List<AttendanceRecord> rows,
  ) async {
    final refreshed = <AttendanceRecord>[];
    if (rows.isEmpty) return rows;
    final rule = await getRule();
    await _db.transaction(() async {
      for (final row in rows) {
        final worked = _calculateWorkedMinutes(
          row.checkInAt,
          row.checkOutAt,
          isHoliday: row.isHoliday,
          restMinutes: rule.restMinutes,
          restStartTime: rule.restStartTime,
          workStartTime: rule.workStartTime,
        );
        final payable = _calculatePayableMinutes(worked);
        if (worked == row.workedMinutes && payable == row.payableMinutes) {
          refreshed.add(row);
          continue;
        }
        // 已计薪记录沿用当时的时薪，不能用现在的规则覆盖历史工资单价。
        final wage = row.payableMinutes > 0
            ? row.payableAmount * 60 / row.payableMinutes
            : rule.hourlyWage;
        final amount = payable == row.payableMinutes
            ? row.payableAmount
            : _calculatePayableAmount(payable, wage);
        await (_db.update(_db.attendanceRecords)
              ..where(
                  (t) => t.id.equals(row.id) & t.accountKey.equals(accountKey)))
            .write(AttendanceRecordsCompanion(
          workedMinutes: Value(worked),
          payableMinutes: Value(payable),
          payableAmount: Value(amount),
        ));
        refreshed.add(row.copyWith(
          workedMinutes: worked,
          payableMinutes: payable,
          payableAmount: amount,
        ));
      }
    });
    return refreshed;
  }

  int _calculateWorkedMinutes(DateTime? checkIn, DateTime? checkOut,
      {required bool isHoliday,
      required int restMinutes,
      required String restStartTime,
      required String workStartTime}) {
    if (checkIn == null || checkOut == null || checkOut.isBefore(checkIn)) {
      return 0;
    }
    final workStartMinutes =
        _parseWorkTimeMinutes(workStartTime, 'workStartTime');
    final ruleStart = DateTime(checkIn.year, checkIn.month, checkIn.day,
        workStartMinutes ~/ 60, workStartMinutes % 60);
    // 原始打卡时间保持不变，只排除首日设定上班时间之前的工时。
    // 下班时间不截断实际签退时间，保留现有加班计薪规则。
    final effectiveStart = checkIn.isBefore(ruleStart) ? ruleStart : checkIn;
    if (!checkOut.isAfter(effectiveStart)) return 0;
    final elapsed = checkOut.difference(effectiveStart).inMinutes;
    if (isHoliday || restMinutes == 0) return elapsed;
    final startMinutes = _parseRestStartMinutes(restStartTime);
    var overlap = Duration.zero;
    // 从前一天开始，兼容旧设置中最长24小时、可能跨夜的休息时段。
    // 按日历日构造边界，避免跨夜班误扣没有经历的午休。
    var day = DateTime(
        effectiveStart.year, effectiveStart.month, effectiveStart.day - 1);
    while (!day.isAfter(checkOut)) {
      final restStart = DateTime(
          day.year, day.month, day.day, startMinutes ~/ 60, startMinutes % 60);
      final restEnd = restStart.add(Duration(minutes: restMinutes));
      final from =
          effectiveStart.isAfter(restStart) ? effectiveStart : restStart;
      final to = checkOut.isBefore(restEnd) ? checkOut : restEnd;
      if (to.isAfter(from)) overlap += to.difference(from);
      day = DateTime(day.year, day.month, day.day + 1);
    }
    final worked = checkOut.difference(effectiveStart) - overlap;
    return worked.inMinutes < 0 ? 0 : worked.inMinutes;
  }

  /// 校验上下班规则的24小时制时间，返回当天起算的分钟数。
  static int _parseWorkTimeMinutes(String time, String field) {
    if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      final label = field == 'workStartTime' ? '上班时间' : '下班时间';
      throw ArgumentError.value(time, field, '$label须为HH:mm');
    }
    final parts = time.split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  int _parseRestStartMinutes(String time) {
    if (!RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      throw ArgumentError.value(time, 'restStartTime', '午休开始时间须为HH:mm');
    }
    final parts = time.split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  void _validateRestMinutes(int minutes) {
    if (minutes < 0 || minutes > Duration.minutesPerDay) {
      throw ArgumentError.value(minutes, 'restMinutes', '休息时间须为0到1440分钟');
    }
  }

  int _calculatePayableMinutes(int workedMinutes) {
    if (workedMinutes <= 0) return 0;
    return workedMinutes - workedMinutes % _payrollBlockMinutes;
  }

  double _calculatePayableAmount(int payableMinutes, double hourlyWage) {
    if (payableMinutes <= 0 || !hourlyWage.isFinite || hourlyWage < 0) {
      return 0;
    }
    return payableMinutes / 60 * hourlyWage;
  }
}

class MonthAttendanceStats {
  const MonthAttendanceStats({
    required this.presentDays,
    required this.lateCount,
    required this.absentDays,
    required this.leaveDays,
    required this.pendingPatchCount,
    required this.patchedCount,
    required this.overtimeHours,
    required this.leaveMinutes,
    required this.fullAttendance,
    required this.hasRecords,
    required this.workdayCount,
    required this.workedMinutes,
    required this.payableMinutes,
    required this.payableAmount,
    required this.payableRecordCount,
  });

  final int presentDays;
  final int lateCount;
  final int absentDays;
  final int leaveDays;
  final int pendingPatchCount;
  final int patchedCount;
  final double overtimeHours;
  final int leaveMinutes;
  final bool fullAttendance;
  final bool hasRecords;
  final int workdayCount;
  final int workedMinutes;
  final int payableMinutes;
  final double payableAmount;
  final int payableRecordCount;
}

class GeofenceDecision {
  const GeofenceDecision({
    required this.triggered,
    required this.reason,
    this.popupText,
  });

  final bool triggered;
  final String reason;
  final String? popupText;
}

class AttendanceBackupSnapshot {
  const AttendanceBackupSnapshot({
    required this.fileName,
    required this.filePath,
    required this.createdAt,
    required this.sizeBytes,
  });

  final String fileName;
  final String filePath;
  final DateTime createdAt;
  final int sizeBytes;

  String get displayName => fileName.startsWith('打卡记录-')
      ? fileName.replaceFirst('.attendance.json', '')
      : attendanceBackupName(createdAt.toLocal());
}
