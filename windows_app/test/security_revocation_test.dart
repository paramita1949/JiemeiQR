import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_window_lifecycle.dart';
import 'security_gate_test.dart' show GateSession;

void main() {
  test('revocation closes database before process exit', () async {
    final session = GateSession()
      ..isUnlocked = true
      ..dbOpen = true
      ..closing = Completer<void>();
    var exits = 0;
    final pending = closeRevokedDesktopSession(session, () async {
      expect(session.dbOpen, isFalse);
      exits++;
    });
    await Future<void>.delayed(Duration.zero);
    expect(exits, 0);
    session.closing!.complete();
    await pending;
    expect(exits, 1);
    expect(session.isUnlocked, isFalse);
    await session.events.close();
  });
  test('already locked configured session still exits on fresh signed denial',
      () async {
    final session = GateSession();
    var exits = 0;
    await closeRevokedDesktopSession(session, () async {
      exits++;
    });
    expect(exits, 1);
    await session.events.close();
  });
  test('failed cleanup still requests real process teardown', () async {
    final session = GateSession()..rejectLock = true;
    var exits = 0;
    await expectLater(
        closeRevokedDesktopSession(session, () async {
          exits++;
        }),
        throwsStateError);
    expect(exits, 1);
    await session.events.close();
  });
  test('never configured first-activation denial stays on contact screen',
      () async {
    final session = GateSession()..configured = false;
    var exits = 0;
    await closeRevokedDesktopSession(session, () async {
      exits++;
    });
    expect(exits, 0);
    expect(session.error, '请授权，联系商家');
    await session.events.close();
  });
}
