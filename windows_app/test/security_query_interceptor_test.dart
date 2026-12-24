import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/security_query_interceptor.dart';
import 'package:drift/drift.dart';

import 'security_gate_test.dart' show GateSession;

class _CountingSession extends GateSession {
  int validations = 0;
  bool expired = false;

  @override
  void requireUnlocked() {
    if (!isUnlocked) throw StateError('资料已锁定');
    validations++;
    if (expired) throw const LicenseException('expired');
  }
}

void main() {
  test(
      'an open database validates once per read and rejects stale or expired access',
      () async {
    final session = _CountingSession()..isUnlocked = true;
    final db = AppDatabase.forTesting(
      NativeDatabase.memory().interceptWith(SecurityQueryInterceptor(session)),
    );
    addTearDown(session.events.close);
    addTearDown(db.close);

    Future<int> read() async =>
        (await db.customSelect('SELECT 1 AS value').getSingle())
            .read<int>('value');
    expect(await read(), 1);
    final before = session.validations;
    for (var i = 0; i < 20; i++) {
      expect(await read(), 1);
    }
    // Authorization file IO and its fsync are performed once, not again when
    // Drift opens an already open executor for the same statement.
    expect(session.validations - before, 20);

    session.expired = true;
    await expectLater(read(), throwsA(isA<LicenseException>()));
    session.expired = false;
    await session.lock();
    await session.unlock('correct-password');
    await expectLater(read(), throwsStateError);
  });
}
