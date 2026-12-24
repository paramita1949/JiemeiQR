import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'package:qrscan_windows/features/security/security_gate.dart';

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
    Future<void> Function(String)? authorize,
    Future<String?> Function()? loadSavedPassword,
    Future<void> Function(String?)? saveSavedPassword,
    Future<void> Function(String)? saveLocalRecoveryCode,
    String? Function()? authorizationBlock,
    VoidCallback? built,
    ValueListenable<String?>? lifecycleWarning}) async {
  await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: SecurityGate(
        session: session,
        windows: windows,
        acquireLicense: authorize ?? (windows ? (_) async {} : null),
        authorizationBlock: authorizationBlock,
        lifecycleWarning: lifecycleWarning,
        loadSavedPassword: loadSavedPassword,
        saveSavedPassword: saveSavedPassword,
        saveLocalRecoveryCode: saveLocalRecoveryCode ?? ((_) async {}),
        builder: (_) {
          built?.call();
          return const Text('BUSINESS-FIXTURE');
        }),
  )));
  await tester.pump();
}

void main() {
  testWidgets('authorization failure keeps a compact login form',
      (tester) async {
    final session = GateSession()..subjectId = 'jm';
    addTearDown(session.events.close);
    await mountGate(tester, session, authorizationBlock: () => 'expired');
    expect(find.text('登录'), findsWidgets);
    expect(field('账号'), findsOneWidget);
    expect(field('密码'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(find.text('联网获取授权'), findsNothing);
    expect(find.text('重新获取授权'), findsNothing);
    expect(find.textContaining('资料已锁定'), findsNothing);
  });

  testWidgets('login card stays bounded across window widths and text scales',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [320.0, 375.0, 480.0, 800.0, 1024.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        tester.view.physicalSize = Size(width, 600);
        await mountGate(tester, session, scale: scale);
        final card = tester.getSize(find.byType(Card));
        expect(card.width, closeTo(width - 32 < 480 ? width - 32 : 480, 0.01));
        expect(field('账号'), findsOneWidget);
        expect(field('密码'), findsOneWidget);
        await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
        expect(tester.takeException(), isNull);
      }
    }
  });
  testWidgets('disabled account cannot be replaced in the login form',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..subjectId = 'jm';
    addTearDown(session.events.close);
    var attempts = 0;
    await mountGate(tester, session,
        authorizationBlock: () => 'account_disabled',
        authorize: (_) async => attempts++);
    expect(
        tester
            .widget<TextField>(find.descendant(
                of: field('账号'), matching: find.byType(TextField)))
            .readOnly,
        isTrue);
    await tester.tap(find.widgetWithText(FilledButton, '设置密码'));
    await tester.pumpAndSettle();
    expect(attempts, 0);
    expect(session.setupCalls, 0);
  });

  testWidgets('locking during first authorization cancels setup',
      (tester) async {
    final session = GateSession()..configured = false;
    addTearDown(session.events.close);
    final response = Completer<void>();
    await mountGate(tester, session, authorize: (_) => response.future);
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.widgetWithText(FilledButton, '设置密码'));
    await tester.pump();
    await session.lock();
    response.complete();
    await tester.pumpAndSettle();
    expect(session.setupCalls, 0);
    expect(session.isUnlocked, isFalse);
  });

  testWidgets('recovery codes copy together and a failed TXT write is visible',
      (tester) async {
    final session = GateSession()..configured = false;
    addTearDown(session.events.close);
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
    await mountGate(tester, session, saveLocalRecoveryCode: (_) async {
      throw StateError('fixture disk write failure');
    });
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.widgetWithText(FilledButton, '设置密码'));
    await tester.pumpAndSettle();
    expect(find.text('恢复码文件保存失败，请先复制并保存恢复码。'), findsOneWidget);
    await tester.tap(find.text('一键复制恢复码'));
    await tester.pumpAndSettle();
    expect(copied, contains('LOCAL-RECOVERY-FIXTURE'));
    expect(copied, isNot(contains('BACKUP-RECOVERY-FIXTURE')));
    await tester.tap(find.text('进入软件'));
    await tester.pumpAndSettle();
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
  });

  testWidgets('manual lock cancels an outstanding saved-password load',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    final pending = Completer<String?>();
    await mountGate(tester, session, loadSavedPassword: () => pending.future);
    await session.lock();
    pending.complete('correct-password');
    await tester.pumpAndSettle();
    expect(session.unlockCalls, 0);
    expect(session.isUnlocked, isFalse);
  });

  testWidgets('saved password is restored and submitted locally',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    final writes = <String?>[];
    await mountGate(tester, session,
        loadSavedPassword: () async => 'correct-password',
        saveSavedPassword: (value) async => writes.add(value));
    await tester.pumpAndSettle();
    expect(session.unlockCalls, 1);
    expect(session.isUnlocked, isTrue);
    expect(writes, isEmpty,
        reason: 'Auto-login must not rewrite the saved password');
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
  });

  testWidgets(
      'late saved password never replaces manual entry or unlocks after recovery starts',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    final pending = Completer<String?>();
    await mountGate(tester, session, loadSavedPassword: () => pending.future);
    await tester.tap(find.text('忘记密码？'));
    await tester.pumpAndSettle();
    pending.complete('correct-password');
    await tester.pumpAndSettle();
    expect(session.unlockCalls, 0);
    expect(session.recoverCalls, 0);
    expect(
        tester.widget<TextFormField>(field('新密码')).controller!.text, isEmpty);
  });

  testWidgets('authorization errors retain the normal local login fields',
      (tester) async {
    final session = GateSession()..error = '授权未通过，请检查账号或稍后重试。';
    addTearDown(session.events.close);
    await mountGate(tester, session);
    expect(find.text('授权未通过，请检查账号或稍后重试。'), findsOneWidget);
    expect(field('账号'), findsOneWidget);
    expect(field('密码'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets(
      'stale submit callback cannot cross a changed authorization state',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    String? reason;
    await mountGate(tester, session, authorizationBlock: () => reason);
    await tester.enterText(field('密码'), 'correct-password');
    final oldAction = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '登录'))
        .onPressed!;
    reason = 'expired';
    await mountGate(tester, session, authorizationBlock: () => reason);
    oldAction();
    await tester.pumpAndSettle();
    expect(session.unlockCalls, 0);
  });
  testWidgets(
      'lifecycle warning is visible and updates without authorization changes',
      (tester) async {
    final session = GateSession();
    final warning = ValueNotifier<String?>('托盘不可用，无法从图标菜单锁定。');
    addTearDown(session.events.close);
    addTearDown(warning.dispose);
    await mountGate(tester, session, lifecycleWarning: warning);
    expect(find.text('托盘不可用，无法从图标菜单锁定。'), findsOneWidget);
    warning.value = null;
    await tester.pump();
    expect(find.textContaining('Ctrl+Alt+L'), findsNothing);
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
    await tester.enterText(field('密码'), 'correct-password');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
    expect(session.dbOpen, isTrue);
    session.closing = Completer<void>();
    expect(find.text('锁定资料'), findsNothing);
    final locking = session.lock();
    await tester.pump();
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
    expect(session.lockCalls, 1);
    session.closing!.complete();
    await locking;
    await tester.pumpAndSettle();
    expect(session.dbOpen, isFalse);
  });

  testWidgets(
      'setup requires matching passwords and writes only the local password recovery code before entry',
      (tester) async {
    final session = GateSession()..configured = false;
    addTearDown(session.events.close);
    await mountGate(tester, session);
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'different');
    await tester.tap(find.widgetWithText(FilledButton, '设置密码'));
    await tester.pumpAndSettle();
    expect(session.setupCalls, 0);
    expect(find.text('两次密码不一致。'), findsOneWidget);
    await tester.enterText(field('确认密码'), 'correct-password');
    String? savedLocal;
    await tester.pumpWidget(const SizedBox.shrink());
    await mountGate(tester, session, saveLocalRecoveryCode: (local) async {
      savedLocal = local;
    });
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.widgetWithText(FilledButton, '设置密码'));
    await tester.pumpAndSettle();
    expect(find.text('LOCAL-RECOVERY-FIXTURE'), findsOneWidget);
    expect(find.text('BACKUP-RECOVERY-FIXTURE'), findsNothing);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
    await tester.tap(find.text('进入软件'));
    await tester.pumpAndSettle();
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
    expect(session.recoveryCodeOnSetup, isNull);
    expect(savedLocal, 'LOCAL-RECOVERY-FIXTURE');
  });

  testWidgets(
      'password recovery displays only the rotated local password recovery code',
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
    expect(find.text('BACKUP-RECOVERY-FIXTURE'), findsNothing);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
  });

  testWidgets('first login automatically acquires account authorization',
      (tester) async {
    final session = GateSession()
      ..configured = false
      ..subjectId = '';
    addTearDown(session.events.close);
    String? account;
    await mountGate(tester, session,
        authorize: (value) async => account = value);
    expect(tester.widget<TextFormField>(field('账号')).controller!.text, '');
    expect(find.text('记住密码'), findsOneWidget);
    await tester.enterText(field('账号'), 'jm');
    await tester.enterText(field('新密码'), 'correct-password');
    await tester.enterText(field('确认密码'), 'correct-password');
    await tester.tap(find.widgetWithText(FilledButton, '设置密码'));
    await tester.pumpAndSettle();
    expect(account, 'jm');
    expect(session.setupCalls, 1);
    expect(session.unlockCalls, 1);
    expect(find.text('保存恢复码'), findsOneWidget);
    expect(find.text('BUSINESS-FIXTURE'), findsNothing);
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
    await tester.tap(find.widgetWithText(FilledButton, '设置密码'));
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
    await tester.enterText(field('密码'), 'draft-password');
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
        expect(tester.widget<TextFormField>(field('密码')).controller!.text,
            'draft-password');
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    }
  });
}
