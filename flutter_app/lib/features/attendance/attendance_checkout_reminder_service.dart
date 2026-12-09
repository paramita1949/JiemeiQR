import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/attendance_dao.dart';
import 'package:qrscan_flutter/features/attendance/attendance_account_resolver.dart';
import 'package:qrscan_flutter/shared/utils/attendance_notification_log.dart';
import 'package:qrscan_flutter/shared/utils/debug_event_log.dart';
import 'package:timezone/timezone.dart' as tz;

const checkoutNotificationId = 20261120;
const checkoutActionId = 'attendance_checkout_now';
const checkoutNotificationDetails = NotificationDetails(
  android: AndroidNotificationDetails(
    'attendance_checkout_channel',
    '下班签到提醒',
    channelDescription: '到下班时间提醒，可在通知栏直接下班签到',
    importance: Importance.max,
    priority: Priority.high,
    category: AndroidNotificationCategory.reminder,
    actions: [
      AndroidNotificationAction(checkoutActionId, '下班签到',
          titleColor: Color(0xFF1976D2),
          showsUserInterface: false,
          cancelNotification: false)
    ],
  ),
);

bool _isCheckoutRequest(NotificationResponse response) {
  if (response.notificationResponseType ==
      NotificationResponseType.selectedNotification) {
    return response.actionId == null;
  }
  return response.notificationResponseType ==
          NotificationResponseType.selectedNotificationAction &&
      response.actionId == checkoutActionId;
}

class CheckoutReminderPayload {
  const CheckoutReminderPayload(
      {required this.accountKey,
      required this.recordId,
      required this.checkInAt,
      required this.reminderAt});

  final String accountKey;
  final int recordId;
  final DateTime checkInAt;
  final DateTime reminderAt;

  String encode() => jsonEncode({
        'type': 'attendance_checkout',
        'account': accountKey,
        'record': recordId,
        'checkIn': checkInAt.millisecondsSinceEpoch,
        'due': reminderAt.millisecondsSinceEpoch,
      });

  static CheckoutReminderPayload? decode(String? text) {
    try {
      final data = jsonDecode(text ?? '') as Map<String, dynamic>;
      if (data['type'] != 'attendance_checkout' ||
          data['account'] is! String ||
          data['record'] is! int ||
          data['checkIn'] is! int ||
          data['due'] is! int) {
        return null;
      }
      return CheckoutReminderPayload(
        accountKey:
            AttendanceAccountResolver.normalize(data['account'] as String),
        recordId: data['record'] as int,
        checkInAt: DateTime.fromMillisecondsSinceEpoch(data['checkIn'] as int),
        reminderAt: DateTime.fromMillisecondsSinceEpoch(data['due'] as int),
      );
    } catch (_) {
      return null;
    }
  }
}

/// A checkout action or reminder tap uses the same account/record/time guards.
Future<bool> handleCheckoutNotificationAction(
  NotificationResponse response, {
  required AppDatabase database,
  required String activeAccount,
  DateTime? now,
}) async {
  if (!_isCheckoutRequest(response)) {
    await AttendanceNotificationLog.write('action_ignored',
        {'reason': 'not_checkout_action_or_notification_tap'});
    return false;
  }
  final payload = CheckoutReminderPayload.decode(response.payload);
  if (payload == null ||
      payload.accountKey !=
          AttendanceAccountResolver.normalize(activeAccount)) {
    await AttendanceNotificationLog.write('action_rejected',
        {'reason': payload == null ? 'invalid_payload' : 'account_changed'});
    return false;
  }
  return AttendanceDao(database, accountKey: payload.accountKey)
      .checkoutFromReminder(
    recordId: payload.recordId,
    expectedCheckInAt: payload.checkInAt,
    reminderAt: payload.reminderAt,
    now: now,
  );
}

@pragma('vm:entry-point')
void checkoutNotificationBackground(NotificationResponse response) {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  unawaited(AttendanceCheckoutReminderService.processResponse(response));
}

class AttendanceCheckoutReminderService {
  AttendanceCheckoutReminderService(
    this.database, {
    Future<String> Function()? resolveAccount,
    FlutterLocalNotificationsPlugin? notifications,
    DateTime Function()? clock,
  })  : _resolveAccount =
            resolveAccount ?? const AttendanceAccountResolver().resolve,
        _notifications = notifications ?? notificationClient,
        _clock = clock ?? DateTime.now;

  final AppDatabase database;
  final Future<String> Function() _resolveAccount;
  final FlutterLocalNotificationsPlugin _notifications;
  final DateTime Function() _clock;
  static final notificationClient = FlutterLocalNotificationsPlugin();
  static Future<void>? _initialization;
  StreamSubscription? _updates;
  Future<void> _pending = Future.value();
  bool _disposed = false;
  bool _loaded = false;
  String? _scheduled;
  String? _lastDecision;

  Future<void> _decision(String reason, Map<String, Object?> data) async {
    final signature = jsonEncode({'reason': reason, ...data});
    if (signature == _lastDecision) return;
    _lastDecision = signature;
    await AttendanceNotificationLog.write(
        'schedule_decision', {'reason': reason, ...data});
  }

  /// 采集实际系统权限、渠道及通知队列，不把API调用成功当作弹窗已展示。
  Future<Map<String, Object?>> captureSystemState(String stage) async {
    final result = <String, Object?>{
      'stage': stage,
      'os': Platform.operatingSystemVersion,
      'offsetMinutes': DateTime.now().timeZoneOffset.inMinutes
    };
    Future<void> query(String key, Future<Object?> Function() read) async {
      try {
        result[key] = await read();
      } catch (error) {
        result[key] =
            'query_failed: ${AttendanceNotificationLog.briefError('$error')}';
      }
    }

    final android = _notifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      await query('permission', android.areNotificationsEnabled);
      await query('exactAlarmAllowed', android.canScheduleExactNotifications);
      await query(
          'channels',
          () async => (await android.getNotificationChannels())
              ?.where((c) => c.id == 'attendance_checkout_channel')
              .map((c) => {
                    'id': c.id,
                    'importance': c.importance.value,
                    'sound': c.playSound,
                    'vibration': c.enableVibration
                  })
              .toList());
    }
    await query(
        'pending',
        () async => (await _notifications.pendingNotificationRequests())
            .map((n) => {
                  'id': n.id,
                  'due': CheckoutReminderPayload.decode(n.payload)
                      ?.reminderAt
                      .toIso8601String()
                })
            .toList());
    await query(
        'active',
        () async => (await _notifications.getActiveNotifications())
            .map((n) => {'id': n.id, 'channel': n.channelId})
            .toList());
    await query('appVersion', () async {
      final info = await PackageInfo.fromPlatform();
      return '${info.version}+${info.buildNumber}';
    });
    await AttendanceNotificationLog.write('system_state', result);
    return result;
  }

  /// 抓取当前排期及到点状态，不发送测试通知，也不写签到记录。
  Future<String> captureLog() async {
    await refresh();
    final state = await captureSystemState('manual_capture');
    await captureDueState(state: state);
    return AttendanceNotificationLog.readReport();
  }

  /// 到点后观察系统队列；观测时间不等同于通知/横幅的实际弹出时间。
  Future<void> captureDueState({Map<String, Object?>? state}) async {
    if (_disposed || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      var encoded = _scheduled;
      if (encoded == null) {
        final file = await _stateFile();
        if (await file.exists()) encoded = await file.readAsString();
      }
      final payload = CheckoutReminderPayload.decode(encoded);
      final now = _clock();
      if (payload == null || now.isBefore(payload.reminderAt)) return;
      final snapshot = state ?? await captureSystemState('due_observation');
      final active = snapshot['active'];
      final pending = snapshot['pending'];
      bool contains(Object? list) =>
          list is List &&
          list.any(
              (item) => item is Map && item['id'] == checkoutNotificationId);
      final status = contains(active)
          ? 'active'
          : active is! List
              ? 'query_failed'
              : contains(pending)
                  ? 'pending'
                  : pending is! List
                      ? 'query_failed'
                      : 'not_visible';
      await AttendanceNotificationLog.write('due_check', {
        'due': payload.reminderAt.toIso8601String(),
        'observedAt': now.toIso8601String(),
        'status': status
      });
    } catch (error) {
      await AttendanceNotificationLog.write(
          'schedule_failed', {'error': '$error'});
    }
  }

  Future<File> _stateFile() async => File(
      '${(await getApplicationDocumentsDirectory()).path}/attendance_checkout_schedule.json');

  static Future<void> initializeNotifications() =>
      _initialization ??= _initialize();

  static Future<void> _initialize() async {
    try {
      await AttendanceNotificationLog.write('initialize_begin');
      final initialized = await notificationClient.initialize(
        const InitializationSettings(
            android: AndroidInitializationSettings('@mipmap/ic_launcher')),
        onDidReceiveNotificationResponse: (response) =>
            unawaited(processResponse(response)),
        onDidReceiveBackgroundNotificationResponse:
            checkoutNotificationBackground,
      );
      await AttendanceNotificationLog.write(
          'initialize_returned', {'initialized': initialized});
      try {
        final launch =
            await notificationClient.getNotificationAppLaunchDetails();
        final response = launch?.notificationResponse;
        if (launch?.didNotificationLaunchApp == true && response != null) {
          // Do not await: the success receipt also awaits this initialization.
          unawaited(processResponse(response));
        }
      } catch (error) {
        // A failed launch-detail query must not prevent normal scheduling.
        await AttendanceNotificationLog.write(
            'action_failed', {'stage': 'cold_launch', 'error': '$error'});
      }
    } catch (error) {
      await AttendanceNotificationLog.write(
          'initialize_failed', {'error': '$error'});
      _initialization = null;
      rethrow;
    }
  }

  static Future<bool> requestNotificationPermission() async {
    await initializeNotifications();
    final android = notificationClient.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return true;
    return await android.areNotificationsEnabled() == true ||
        await android.requestNotificationsPermission() == true;
  }

  static Future<void> processResponse(
    NotificationResponse response, {
    AppDatabase? database,
    Future<String> Function()? resolveAccount,
    DateTime? now,
  }) async {
    await AttendanceNotificationLog.write('response_received', {
      'id': response.id,
      'action': response.actionId,
      'responseType': response.notificationResponseType.name
    });
    if (!_isCheckoutRequest(response) ||
        CheckoutReminderPayload.decode(response.payload) == null) {
      await AttendanceNotificationLog.write(
          'response_ignored', {'reason': 'invalid_action_or_payload'});
      return;
    }
    AppDatabase? db;
    try {
      final account =
          await (resolveAccount ?? const AttendanceAccountResolver().resolve)();
      db = database ?? AppDatabase.forNotificationAction();
      final changed = await handleCheckoutNotificationAction(response,
          database: db, activeAccount: account, now: now);
      await AttendanceNotificationLog.write(
          'checkout_result', {'changed': changed});
      if (!changed) return;
      await initializeNotifications();
      // A separate confirmation ID cannot be erased by the record-change cancellation.
      await notificationClient.cancel(checkoutNotificationId);
      await notificationClient.show(
          checkoutNotificationId + 1,
          '已下班签到',
          '已按点击时间记录下班签到，可打开APP查看工时。',
          const NotificationDetails(
              android: AndroidNotificationDetails(
            'attendance_checkout_channel',
            '下班签到提醒',
            importance: Importance.max,
            priority: Priority.high,
          )));
    } catch (error) {
      await AttendanceNotificationLog.write(
          'action_failed', {'error': '$error'});
      DebugEventLog.add('CHECKOUT_ACTION',
          'failed: ${AttendanceNotificationLog.briefError('$error')}');
      // Do not remove the action notification when a database write fails.
    } finally {
      if (database == null) await db?.close();
    }
  }

  void start() {
    if (_disposed || _updates != null) return;
    _updates = database
        .tableUpdates(TableUpdateQuery.onAllTables([
          database.attendanceRules,
          database.attendanceRecords,
        ]))
        .listen((_) => unawaited(refresh()));
    unawaited(refresh());
  }

  Future<void> refresh() {
    _pending = _pending.then((_) async {
      if (_disposed || defaultTargetPlatform != TargetPlatform.android) return;
      try {
        // Cached/past-due schedules still need the cold-launch tap callback.
        await initializeNotifications();
        if (!_loaded) {
          final file = await _stateFile();
          if (await file.exists()) _scheduled = await file.readAsString();
          _loaded = true;
        }
        final account =
            AttendanceAccountResolver.normalize(await _resolveAccount());
        final rule =
            await AttendanceDao(database, accountKey: account).getRule();
        final now = _clock();
        final rows = await (database.select(database.attendanceRecords)
              ..where((t) =>
                  t.accountKey.equals(account) &
                  t.checkInAt.isNotNull() &
                  t.checkOutAt.isNull())
              ..orderBy([(t) => OrderingTerm.desc(t.day)]))
            .get();
        final context = <String, Object?>{
          'accountId': AttendanceNotificationLog.accountId(account),
          'enabled': rule.checkoutReminderEnabled,
          'workStart': rule.workStartTime,
          'workEnd': rule.workEndTime,
          'openRecordCount': rows.length
        };
        CheckoutReminderPayload? next;
        if (rule.checkoutReminderEnabled) {
          for (final row in rows) {
            final due = AttendanceDao.checkoutReminderTime(row.day, rule);
            // No repeated/retroactive reminder after the configured time has passed.
            if (due.isAfter(now) &&
                !due.isAfter(now.add(const Duration(days: 1))) &&
                !row.checkInAt!.isAfter(due)) {
              next = CheckoutReminderPayload(
                  accountKey: account,
                  recordId: row.id,
                  checkInAt: row.checkInAt!,
                  reminderAt: due);
              break;
            }
          }
        }
        if (_disposed) return;
        final encoded = next?.encode();
        if (encoded != null && encoded == _scheduled) {
          try {
            final pending = await _notifications.pendingNotificationRequests();
            if (pending.any((request) =>
                request.id == checkoutNotificationId &&
                request.payload == encoded)) {
              await _decision('cached_schedule_unchanged',
                  {...context, 'due': next!.reminderAt.toIso8601String()});
              return;
            }
          } catch (error) {
            // Unknown is not missing: preserve the schedule instead of replaying.
            await AttendanceNotificationLog.write('schedule_failed',
                {'stage': 'cached_schedule_query', 'error': '$error'});
            return;
          }
          await _decision('cached_schedule_missing',
              {...context, 'due': next!.reminderAt.toIso8601String()});
        }
        // Leave an already-delivered reminder actionable until checkout or expiry.
        final old = CheckoutReminderPayload.decode(_scheduled);
        if (next == null &&
            old != null &&
            old.accountKey == account &&
            rule.checkoutReminderEnabled &&
            rows.any((row) =>
                row.id == old.recordId &&
                row.checkInAt == old.checkInAt &&
                AttendanceDao.checkoutReminderTime(row.day, rule) ==
                    old.reminderAt) &&
            now.isBefore(old.reminderAt.add(const Duration(hours: 12)))) {
          await _decision('keep_delivered_reminder', context);
          await captureDueState();
          return;
        }
        await _decision(
            next == null
                ? (!rule.checkoutReminderEnabled
                    ? 'reminder_disabled'
                    : rows.isEmpty
                        ? 'no_open_record'
                        : 'outside_future_window_or_past_due')
                : 'schedule_required',
            context);
        await AttendanceNotificationLog.write('schedule_input', {
          'now': now.toIso8601String(),
          'due': next?.reminderAt.toIso8601String(),
          'recordId': next?.recordId
        });
        await captureSystemState('schedule_before');
        await _notifications.cancel(checkoutNotificationId);
        await AttendanceNotificationLog.write(
            'cancel_returned', {'notificationId': checkoutNotificationId});
        _scheduled = null;
        final file = await _stateFile();
        if (await file.exists()) await file.delete();
        if (next == null || _disposed) return;
        final android = _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        final exact = await android?.canScheduleExactNotifications() == true;
        await AttendanceNotificationLog.write('schedule_begin', {
          'notificationId': checkoutNotificationId,
          'due': next.reminderAt.toIso8601String(),
          'epoch': next.reminderAt.millisecondsSinceEpoch,
          'mode': exact ? 'exactAllowWhileIdle' : 'inexactAllowWhileIdle'
        });
        await _notifications.zonedSchedule(
            checkoutNotificationId,
            '下班签到',
            '点击通知即可签到',
            tz.TZDateTime.from(next.reminderAt, tz.UTC),
            checkoutNotificationDetails,
            androidScheduleMode: exact
                ? AndroidScheduleMode.exactAllowWhileIdle
                : AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation:
                UILocalNotificationDateInterpretation.absoluteTime,
            payload: encoded);
        await AttendanceNotificationLog.write(
            'schedule_returned', {'notificationId': checkoutNotificationId});
        _scheduled = encoded;
        await file.writeAsString(encoded!, flush: true);
        await captureSystemState('schedule_after');
      } catch (error) {
        await AttendanceNotificationLog.write(
            'schedule_failed', {'error': '$error'});
        DebugEventLog.add('CHECKOUT_REMINDER',
            'refresh failed: ${AttendanceNotificationLog.briefError('$error')}');
      }
    });
    return _pending;
  }

  Future<void> dispose() async {
    _disposed = true;
    await _updates?.cancel();
    await _pending;
    // Keep the system schedule when the app closes.
  }
}
