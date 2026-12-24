import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_flutter/features/transfer/cloud_backup_service.dart';

class _Cloud implements CloudBackupApi {
  int count = 0;

  @override
  Future<List<int>> downloadPackage({
    required CloudBackupSession session,
    String? objectPath,
  }) async =>
      [++count];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('same-second cloud downloads retain independent bytes', () async {
    final root = await Directory.systemTemp.createTemp('cloud-isolation-test-');
    addTearDown(() => root.delete(recursive: true));
    final service = CloudBackupService(
      api: _Cloud(),
      documentsDirectoryProvider: () async => root,
      nowProvider: () => DateTime(2026, 12, 24, 16),
    );
    const session = CloudBackupSession(
      email: 'test@example.test',
      role: CloudBackupRole.admin,
      accessToken: 'fixture',
    );
    final first = await service.downloadPackage(session: session);
    final second = await service.downloadPackage(session: session);
    expect(await first.readAsBytes(), [1],
        reason: 'first download overwritten');
    expect(await second.readAsBytes(), [2]);
    expect(first.path, isNot(second.path));
  });
}
