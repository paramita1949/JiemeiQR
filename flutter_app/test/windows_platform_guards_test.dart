import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/attendance/attendance_checkout_reminder_service.dart';
import 'package:qrscan_flutter/features/attendance/attendance_geofence_bridge.dart';
import 'package:qrscan_flutter/features/attendance/attendance_geofence_reminder_service.dart';
import 'package:qrscan_flutter/features/transfer/backup_import_intent_service.dart';
import 'package:qrscan_flutter/features/update/app_update_service.dart';
import 'package:qrscan_flutter/shared/camera/ai_document_image_picker.dart';
import 'package:qrscan_flutter/shared/platform/file_export.dart';
import 'package:qrscan_flutter/shared/platform/platform_capabilities.dart';

class _Picker extends ImagePicker {
  ImageSource? selectedSource;
  @override
  Future<XFile?> pickImage(
      {required ImageSource source,
      double? maxWidth,
      double? maxHeight,
      int? imageQuality,
      CameraDevice preferredCameraDevice = CameraDevice.rear,
      bool requestFullMetadata = true}) async {
    selectedSource = source;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channels = [
    MethodChannel('com.jiemei.hualushui/geofence'),
    MethodChannel('com.jiemei.hualushui/backup_import'),
    MethodChannel('com.jiemei.hualushui/app_update'),
    MethodChannel('dexterous.com/flutter/local_notifications'),
    MethodChannel('flutter.baseflow.com/geolocator'),
  ];
  late List<MethodCall> calls;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    calls = [];
    for (final channel in channels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        throw PlatformException(code: 'unsupported');
      });
    }
  });
  tearDown(() {
    for (final channel in channels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('Windows notification/location/import boundaries make no Android calls',
      () async {
    await AttendanceCheckoutReminderService.initializeNotifications();
    expect(
        await AttendanceCheckoutReminderService.requestNotificationPermission(),
        isFalse);
    await AttendanceGeofenceReminderService.showAutoCheckinNotification();
    await AttendanceGeofenceReminderService.showDebugNotification();
    await AttendanceGeofenceReminderService.showCheckinReminderNotification();
    final state =
        await AttendanceGeofenceReminderService.ensureSystemPermissions();
    expect(state.ready, isFalse);
    expect(state.notificationGranted, isFalse);
    await AttendanceGeofenceBridge.syncGeofence(
        enabled: true, lat: 1, lng: 1, radius: 500);
    expect(
        await AttendanceGeofenceBridge.providerSummary(), contains('Windows'));
    expect(await AttendanceGeofenceBridge.nativeLogs(), isEmpty);
    expect(await AttendanceGeofenceBridge.amapCurrentLocation(), isNull);
    expect(await const BackupImportIntentService().consumePendingImportPath(),
        isNull);
    expect(calls, isEmpty);
  });

  test(
      'Windows checkout service skips scheduling and native response processing',
      () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final service = AttendanceCheckoutReminderService(db);
    try {
      service.start();
      await service.refresh();
      expect((await service.captureSystemState('test'))['supported'], isFalse);
      await AttendanceCheckoutReminderService.processResponse(
          const NotificationResponse(
              notificationResponseType:
                  NotificationResponseType.selectedNotification),
          database: db);
      expect(
          await AttendanceGeofenceReminderService.checkAndMaybeNotify(
              database: db),
          isNull);
      expect(calls, isEmpty);
    } finally {
      await service.dispose();
      await db.close();
    }
  });

  test('Android platform override retains native-channel capability', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(isWindowsDesktop, isFalse);
    expect(supportsAndroidChannels, isTrue);
  });

  test(
      'Windows camera request falls back to gallery and cancellation stays null',
      () async {
    final picker = _Picker();
    expect(await pickAiDocumentImage(ImageSource.camera, imagePicker: picker),
        isNull);
    expect(picker.selectedSource, ImageSource.gallery);
  });

  test(
      'Windows export cancellation leaves source intact; chosen file gets a copy',
      () async {
    final root = Directory.systemTemp.createTempSync('jiemei-export-test-');
    try {
      final source = File('${root.path}/source.jiemei')
        ..writeAsStringSync('backup');
      final target = File('${root.path}/saved.jiemei');
      expect(
          await exportAppFile(source.path, savePathPicker: (_) async => null),
          isFalse);
      expect(target.existsSync(), isFalse);
      expect(
          await exportAppFile(source.path,
              savePathPicker: (_) async => target.path),
          isTrue);
      expect(target.readAsStringSync(), 'backup');
      expect(source.readAsStringSync(), 'backup');
      expect(calls, isEmpty);
    } finally {
      root.deleteSync(recursive: true);
    }
  });

  test('Windows APK download/install rejected before IO or native calls',
      () async {
    const info = AppUpdateInfo(
        currentVersion: '1',
        latestVersion: '2',
        releaseName: '',
        releaseNotes: '',
        apkUrl: 'https://example.invalid/update.apk',
        apkName: 'update.apk',
        hasUpdate: true);
    const updater = AppUpdateService();
    await expectLater(
        updater.downloadApk(info), throwsA(isA<AppUpdateException>()));
    await expectLater(updater.installApk(File('absent.apk')),
        throwsA(isA<AppUpdateException>()));
    expect(updater.releasePageUri.toString(),
        'https://github.com/Booyong/JIEMEI/releases');
    expect(calls, isEmpty);
  });
}
