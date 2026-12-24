import 'dart:async';
import 'package:flutter/material.dart';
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
  int keyUnlockCalls = 0;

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
  Future<void> unlockWithMasterKey(Uint8List key) async {
    keyUnlockCalls++;
    expect(key, orderedEquals(List<int>.filled(32, 17)));
    key.fillRange(0, key.length, 0);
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
    Future<Uint8List?> Function()? loadVaultKey,
    Future<void> Function(VaultSession?, bool)? saveVaultKey,
    Future<void> Function(String)? saveLocalRecoveryCode,
    VoidCallback? built}) async {
  await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: SecurityGate(
        session: session,
        windows: windows,
        acquireLicense: authorize ?? (windows ? (_) async {} : null),
        loadSavedPassword: loadSavedPassword,
        saveSavedPassword: saveSavedPassword,
        loadVaultKey: loadVaultKey,
        saveVaultKey: saveVaultKey ?? ((_, __) async {}),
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
    await mountGate(tester, session);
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

  testWidgets('saved password is restored but requires a manual login click',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    final writes = <String?>[];
    var authorizations = 0;
    await mountGate(tester, session,
        loadSavedPassword: () async => 'correct-password',
        saveSavedPassword: (value) async => writes.add(value),
        authorize: (_) async => authorizations++);
    await tester.pumpAndSettle();
    expect(session.unlockCalls, 0);
    expect(session.isUnlocked, isFalse);
    expect(authorizations, 0);
    expect(tester.widget<TextFormField>(field('密码')).controller!.text,
        'correct-password');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();
    expect(session.unlockCalls, 1);
    expect(session.isUnlocked, isTrue);
    expect(writes, ['correct-password']);
    expect(authorizations, 1);
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
  });

  testWidgets('saved DPAPI master key is used only after a manual login click',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    var authorizations = 0;
    bool? persisted;
    await mountGate(tester, session,
        loadSavedPassword: () async => 'correct-password',
        loadVaultKey: () async => Uint8List.fromList(List<int>.filled(32, 17)),
        saveSavedPassword: (_) async {},
        saveVaultKey: (_, remember) async => persisted = remember,
        authorize: (_) async => authorizations++);
    await tester.pumpAndSettle();
    expect(authorizations, 0);
    expect(session.keyUnlockCalls, 0);
    expect(session.isUnlocked, isFalse);
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();
    expect(authorizations, 1);
    expect(session.keyUnlockCalls, 1);
    expect(session.unlockCalls, 0);
    expect(session.isUnlocked, isTrue);
    expect(persisted, isTrue);
    expect(find.text('BUSINESS-FIXTURE'), findsOneWidget);
  });

  testWidgets('local license validation overlaps saved vault-key read',
      (tester) async {
    final session = GateSession();
    addTearDown(session.events.close);
    final authorization = Completer<void>();
    final keyRead = Completer<Uint8List?>();
    var keyReadStarted = false;
    await mountGate(tester, session,
        loadSavedPassword: () async => 'correct-password',
        loadVaultKey: () {
          keyReadStarted = true;
          return keyRead.future;
        },
        authorize: (_) => authorization.future);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pump();
    expect(keyReadStarted, isTrue);
    expect(session.keyUnlockCalls, 0);
    keyRead.complete(Uint8List.fromList(List<int>.filled(32, 17)));
    await tester.pump();
    expect(session.keyUnlockCalls, 0);
    authorization.complete();
    await tester.pumpAndSettle();
    expect(session.keyUnlockCalls, 1);
    expect(session.isUnlocked, isTrue);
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
      'successful login displays business immediately with no lock screen',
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
    expect(session.lockCalls, 0);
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
