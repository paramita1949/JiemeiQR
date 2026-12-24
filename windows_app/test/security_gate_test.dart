import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'package:qrscan_windows/features/security/security_gate.dart';
import 'package:qrscan_windows/features/desktop/desktop_window_lifecycle.dart';

// UI fixtures only: no native crypto, real database, or customer data.
class GateSession implements VaultSession {
  final events = StreamController<void>.broadcast(sync: true);
  @override
  bool configured = true;
  @override
  bool isUnlocked = false;
  @override
  int generation = 0;
  @override
  String subjectId = 'warehouse_01';
  @override
  String? error;
  @override
  String? recoveryCodeOnSetup;
  @override
  String? backupCodeOnSetup;
  @override
  Stream<void> get changes => events.stream;
  @override
  String get backupCode => 'BACKUP-RECOVERY-FIXTURE';
  int setupCalls = 0, unlockCalls = 0, lockCalls = 0;
  bool dbOpen = false, rejectSetup = false, rejectLock = false;
  bool metadataOnFailure = false;
  LicenseException? rejectLicense;
  int recoverCalls = 0;
  Completer<void>? closing;
  String? recoveredWith;

  void changed() => events.add(null);
  @override
  Future<void> setup(
      {required String subject, required String password}) async {
    setupCalls++;
    if (rejectLicense != null) throw rejectLicense!;
    if (rejectSetup) {
      if (metadataOnFailure) {
        configured = true;
        recoveryCodeOnSetup = 'UNACKNOWLEDGED-LOCAL-FIXTURE';
        backupCodeOnSetup = backupCode;
      }
      error = '授权配置未完成，请联系发行方。';
      throw StateError('fixture_rejected');
    }
    configured = true;
    subjectId = subject;
    recoveryCodeOnSetup = 'LOCAL-RECOVERY-FIXTURE';
    backupCodeOnSetup = backupCode;
    await unlock(password);
  }

  @override
  Future<void> unlock(String password) async {
    unlockCalls++;
    if (rejectLicense != null) throw rejectLicense!;
    if (password != 'correct-password') {
      throw StateError('fixture_wrong_password');
    }
    error = null;
    isUnlocked = dbOpen = true;
    generation++;
    changed();
  }

  @override
  Future<void> recover(String code, String newPassword) async {
    recoverCalls++;
    if (rejectLicense != null) throw rejectLicense!;
    recoveredWith = code;
    recoveryCodeOnSetup = 'ROTATED-LOCAL-FIXTURE';
    await unlock(newPassword);
  }

  @override
  Future<void> lock() async {
    lockCalls++;
    if (rejectLock) throw StateError('fixture_close_failed');
    isUnlocked = false;
    generation++;
    changed();
    await closing?.future;
    dbOpen = false;
    changed();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('fixture API');
}

Finder field(String label) => find.ancestor(
    of: find.byWidgetPredicate((widget) =>
        widget is InputDecorator && widget.decoration.labelText == label),
    matching: find.byType(TextFormField));

Future<void> mountGate(WidgetTester tester, GateSession session,
    {bool windows = true,
    double scale = 1,
    String? deviceHash,
    Future<void> Function(String)? authorize,
    String? Function()? authorizationBlock,
    VoidCallback? built,
    ValueListenable<String?>? lifecycleWarning}) async {
  await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: SecurityGate(
        session: session,
        windows: windows,
        deviceHash: deviceHash,
        acquireLicense: authorize,
        authorizationBlock: authorizationBlock,
        lifecycleWarning: lifecycleWarning,
        builder: (_) {
          built?.call();
          return const Text('BUSINESS-FIXTURE');
        }),
  )));
  await tester.pump();
}

void main() {
  testWidgets(
      'persisted Windows denial shows contact image and no password/reset/setup',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final code in [
      'account_disabled',
      'expired',
      'subject_not_approved',
      'license_online_required'
    ]) {
      final session = GateSession()..subjectId = 'jm';
      addTearDown(session.events.close);
      var builds = 0;
      await mountGate(tester, session,
          authorizationBlock: () => code, built: () => builds++);
      await tester.pumpAndSettle();
      expect(find.text('请授权，联系商家'), findsOneWidget);
      expect(find.byKey(const ValueKey('security-authorization-contact-image')),
          findsOneWidget);
      expect(
          (tester.widget<Image>(find.byType(Image)).image as AssetImage)
              .assetName,
          'WECHAT.png');
      expect(find.text('联系图片加载失败。'), findsNothing);
      expect(field('本地密码'), findsNothing);
      expect(field('新密码'), findsNothing);
      expect(field('本机密码恢复码'), findsNothing);
      expect(find.text('忘记密码？'), findsNothing);
      expect(find.text('重新获取授权'), findsOneWidget);
      expect(builds, 0);
      expect(
          session.unlockCalls + session.setupCalls + session.recoverCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
      'contact card measures <=480 and image220; retry reachable at height600 and text1.5',
      (tester) async {
    final session = GateSession()..subjectId = 'jm';
    addTearDown(session.events.close);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [320.0, 375.0, 480.0, 800.0, 1024.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        tester.view.physicalSize = Size(width, 600);
        await mountGate(tester, session,
            scale: scale, authorizationBlock: () => 'expired');
        await tester.pumpAndSettle();
        final card = tester.getSize(find.byType(Card));
        expect(card.width, closeTo(width - 32 < 480 ? width - 32 : 480, 0.01));
        final image = tester.getSize(
            find.byKey(const ValueKey('security-authorization-contact-image')));
        expect(image, const Size(220, 220));
        expect(image.width, inInclusiveRange(180, 220));
        await tester.ensureVisible(find.text('重新获取授权'));
        await tester.pump();
        final retry =
            tester.getRect(find.widgetWithText(FilledButton, '重新获取授权'));
        expect(retry.bottom, lessThanOrEqualTo(600.01));
        expect(retry.left, greaterThanOrEqualTo(0));
        expect(retry.right, lessThanOrEqualTo(width));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets(
      'typed LicenseException with null session.error contacts; signed retry preserves drafts',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..subjectId = ''
      ..rejectLicense = const LicenseException('account_disabled');
    addTearDown(session.events.close);
    var authorizations = 0;
    await mountGate(tester, session, authorize: (account) async {
      expect(account, 'jm');
      authorizations++;
      session.rejectLicense = null;
      session.error = null;
    });
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.text('设置密码'));
    await tester.pumpAndSettle();
    expect(session.error, isNull);
    expect(find.text('请授权，联系商家'), findsOneWidget);
    expect(session.setupCalls, 1);
    expect(session.unlockCalls, 0);
    await tester.tap(find.text('重新获取授权'));
    await tester.pumpAndSettle();
    expect(authorizations, 1);
    expect(find.text('请授权，联系商家'), findsNothing);
    expect(tester.widget<TextFormField>(field('新密码')).controller!.text,
        'correct-password');
    expect(tester.widget<TextFormField>(field('确认密码')).controller!.text,
        'correct-password');
    expect(session.setupCalls,
        1); // Reauthorization does not perform local setup/unlock.
    expect(session.isUnlocked, isFalse);
  });

  testWidgets(
      'known disabled subject cannot become another account through stale controller',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..subjectId = 'jm'
      ..error = '请授权，联系商家';
    addTearDown(session.events.close);
    String? attempted;
    await mountGate(tester, session,
        authorizationBlock: () => 'account_disabled',
        authorize: (account) async => attempted = account);
    final account = tester.widget<TextFormField>(field('账号'));
    expect(
        tester
            .widget<TextField>(find.descendant(
                of: field('账号'), matching: find.byType(TextField)))
            .readOnly,
        isTrue);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('使用已签发账号'), findsNothing);
    account.controller!.text = 'jm02';
    await tester.tap(find.text('重新获取授权'));
    await tester.pumpAndSettle();
    expect(attempted, 'jm');
    expect(find.text('请授权，联系商家'), findsOneWidget);
    expect(session.setupCalls + session.unlockCalls + session.recoverCalls, 0);
  });

  testWidgets(
      'first online activation can enter account without exposing password bypass',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..subjectId = '';
    addTearDown(session.events.close);
    String? attempted;
    await mountGate(tester, session,
        authorizationBlock: () => 'license_online_required',
        authorize: (account) async => attempted = account);
    await tester.tap(find.text('使用已签发账号'));
    await tester.pump();
    expect(
        tester
            .widget<TextField>(find.descendant(
                of: field('账号'), matching: find.byType(TextField)))
            .readOnly,
        isFalse);
    await tester.enterText(field('账号'), 'issued-device-account');
    await tester.tap(find.text('重新获取授权'));
    await tester.pumpAndSettle();
    expect(attempted, 'issued-device-account');
    expect(field('新密码'), findsNothing);
    expect(session.setupCalls + session.unlockCalls + session.recoverCalls, 0);
  });

  testWidgets(
      'persisted session.error contact needs no callback or local password',
      (tester) async {
    final session = GateSession()..error = '请授权，联系商家';
    addTearDown(session.events.close);
    await mountGate(tester, session);
    expect(find.text('请授权，联系商家'), findsOneWidget);
    expect(field('本地密码'), findsNothing);
    expect(session.unlockCalls, 0);
  });

  testWidgets(
      'stale setup/unlock/recovery callbacks cannot bypass a new rejection',
      (tester) async {
    for (final mode in ['setup', 'unlock', 'recover']) {
      final session = GateSession()
        ..configured = mode != 'setup'
        ..subjectId = 'jm';
      addTearDown(session.events.close);
      String? reason;
      await mountGate(tester, session, authorizationBlock: () => reason);
      if (mode == 'recover') {
        await tester.tap(find.text('忘记密码？'));
        await tester.pump();
      }
      if (mode == 'recover') {
        await tester.enterText(field('本机密码恢复码'), 'RECOVERY-FIXTURE');
      }
      await tester.enterText(
          field(mode == 'unlock' ? '本地密码' : '新密码'), 'correct-password');
      if (mode != 'unlock') {
        await tester.enterText(field('确认密码'), 'correct-password');
      }
      final oldAction =
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed!;
      reason = 'expired';
      session.error = '请授权，联系商家';
      await mountGate(tester, session, authorizationBlock: () => reason);
      oldAction();
      await tester.pumpAndSettle();
      expect(
          session.setupCalls + session.unlockCalls + session.recoverCalls, 0);
      expect(find.text('请授权，联系商家'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
      'Windows default accounts need no device request code and retain signed-account input',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..subjectId = '';
    addTearDown(session.events.close);
    await mountGate(tester, session);
    expect(
        tester
            .widget<DropdownButtonFormField<String>>(
                find.byType(DropdownButtonFormField<String>))
            .initialValue,
        'jm');
    expect(find.text('默认账号为账号级授权，不限制设备数量。'), findsOneWidget);
    expect(find.text('设备授权配置暂不可用，请联系负责人。'), findsNothing);
    expect(session.unlockCalls, 0);
    await tester.tap(find.text('使用已签发账号'));
    await tester.pump();
    expect(field('账号'), findsOneWidget);
  });

  testWidgets('native lock reply waits for session cleanup; show never unlocks',
      (tester) async {
    final session = GateSession()
      ..isUnlocked = true
      ..dbOpen = true;
    addTearDown(session.events.close);
    const channel = MethodChannel('jiemei/security_window');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'initialize') {
        return {
          'tray': true,
          'hotkey': true,
          'sessionNotifications': true,
          'idleTimer': true
        };
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    final lifecycle = DesktopWindowLifecycle(session);
    addTearDown(lifecycle.dispose);
    await lifecycle.initialize();
    session.closing = Completer<void>();
    ByteData? reply;
    unawaited(tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('lock', {'reason': 'fixture'})),
        (value) => reply = value));
    await tester.pump();
    expect(session.lockCalls, 1);
    expect(reply, isNull);
    session.closing!.complete();
    await tester.pump();
    await tester.pump();
    expect(const StandardMethodCodec().decodeEnvelope(reply!), isTrue);
    expect(session.dbOpen, isFalse);
    await lifecycle.show();
    expect(session.unlockCalls, 0);
  });

  testWidgets(
      'unlock after failed setup still requires unacknowledged recovery card',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..rejectSetup = true
      ..metadataOnFailure = true;
    addTearDown(session.events.close);
    await mountGate(tester, session);
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.text('设置密码'));
    await tester.pumpAndSettle();
    expect(session.configured, isTrue);
    await tester.enterText(field('本地密码'), 'correct-password');
    await tester.tap(find.text('解锁'));
    await tester.pumpAndSettle();
    expect(find.text('UNACKNOWLEDGED-LOCAL-FIXTURE'), findsOneWidget);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
  });

  testWidgets(
      'lifecycle warning is visible and updates without authorization changes',
      (tester) async {
    final session = GateSession();
    final warning = ValueNotifier<String?>('托盘不可用，窗口不会隐藏。');
    addTearDown(session.events.close);
    addTearDown(warning.dispose);
    await mountGate(tester, session, lifecycleWarning: warning);
    expect(find.text('托盘不可用，窗口不会隐藏。'), findsOneWidget);
    warning.value = 'Ctrl+Alt+L 注册失败，请使用托盘锁定。';
    await tester.pump();
    expect(find.text('Ctrl+Alt+L 注册失败，请使用托盘锁定。'), findsOneWidget);
    expect(session.unlockCalls, 0);
  });

  testWidgets(
      'locked vault does not construct business; visible lock closes session',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    var builds = 0;
    await mountGate(tester, session, built: () => builds++);
    expect(builds, 0);
    await tester.enterText(field('本地密码'), 'correct-password');
    await tester.tap(find.text('解锁'));
    await tester.pumpAndSettle();
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
    expect(session.dbOpen, isTrue);
    session.closing = Completer<void>();
    await tester.tap(find.text('锁定资料'));
    await tester.pump();
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
    expect(session.lockCalls, 1);
    session.closing!.complete();
    await tester.pumpAndSettle();
    expect(session.dbOpen, isFalse);
  });

  testWidgets(
      'setup requires matching passwords and both recovery codes acknowledged',
      (tester) async {
    final session = GateSession()..configured = false;
    addTearDown(session.events.close);
    await mountGate(tester, session);
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'different');
    await tester.tap(find.text('设置密码'));
    await tester.pumpAndSettle();
    expect(session.setupCalls, 0);
    expect(find.text('两次密码不一致。'), findsOneWidget);
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.text('设置密码'));
    await tester.pumpAndSettle();
    expect(find.text('LOCAL-RECOVERY-FIXTURE'), findsOneWidget);
    expect(find.text('BACKUP-RECOVERY-FIXTURE'), findsOneWidget);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '已保存，进入软件'))
            .onPressed,
        isNull);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.text('已保存，进入软件'));
    await tester.pumpAndSettle();
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
    expect(session.recoveryCodeOnSetup, isNull);
  });

  testWidgets(
      'password recovery displays rotated local code and existing backup code',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    await mountGate(tester, session);
    await tester.tap(find.text('忘记密码？'));
    await tester.pump();
    await tester.enterText(field('本机密码恢复码'), 'LOCAL-CODE');
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.text('重设密码并解锁'));
    await tester.pumpAndSettle();
    expect(session.recoveredWith, 'LOCAL-CODE');
    expect(find.text('ROTATED-LOCAL-FIXTURE'), findsOneWidget);
    expect(find.text('BACKUP-RECOVERY-FIXTURE'), findsOneWidget);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
  });

  testWidgets('online authorization passes account only and never unlocks',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    String? account;
    String? copied;
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await mountGate(tester, session,
        deviceHash: 'PUBLIC-HASH-FIXTURE',
        authorize: (value) async => account = value);
    await tester.tap(find.byTooltip('复制设备申请码'));
    await tester.pumpAndSettle();
    expect(copied, 'PUBLIC-HASH-FIXTURE');
    await tester.tap(find.text('联网获取授权'));
    await tester.pumpAndSettle();
    expect(account, 'warehouse_01');
    expect(session.unlockCalls, 0);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
    expect(find.textContaining('离线导入许可'), findsNothing);
  });

  testWidgets(
      'missing license config surfaces friendly session error and remains closed',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..rejectSetup = true;
    addTearDown(session.events.close);
    await mountGate(tester, session);
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.text('设置密码'));
    await tester.pumpAndSettle();
    expect(find.text('授权配置未完成，请联系发行方。'), findsOneWidget);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
  });

  testWidgets('Android background locks and resume does not unlock',
      (tester) async {
    final session = GateSession()
      ..isUnlocked = true
      ..dbOpen = true;
    addTearDown(session.events.close);
    await mountGate(tester, session, windows: false);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(session.lockCalls, 1);
    expect(session.dbOpen, isFalse);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
  });

  testWidgets('resize/text scale keeps card bounded and password draft intact',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await mountGate(tester, session);
    await tester.enterText(field('本地密码'), 'draft-password');
    for (final width in [
      375.0,
      420.0,
      480.0,
      800.0,
      1024.0,
      1366.0,
      1440.0,
      1920.0
    ]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        tester.view.physicalSize = Size(width, 600);
        await mountGate(tester, session, scale: scale);
        expect(tester.getSize(find.byType(Card)).width, lessThanOrEqualTo(480));
        expect(tester.getSize(find.byType(Card)).width,
            lessThanOrEqualTo(width - 32));
        expect(tester.widget<TextFormField>(field('本地密码')).controller!.text,
            'draft-password');
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('解锁'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
  });
}
