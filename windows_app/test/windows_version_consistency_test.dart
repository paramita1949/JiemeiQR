// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'package:qrscan_windows/features/update/windows_version.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';

void main() {
  test('runtime updater and backup versions match actual Windows package', () {
    final package = RegExp(r'^version:\s*([^+\s]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1)!;
    print('PACKAGE=$package; UPDATE=$windowsVersion; BACKUP=${BackupService.defaultAppVersion}');
    expect(windowsVersion, package);
    expect(WindowsUpdateService().currentVersion, package);
    expect(BackupService.defaultAppVersion, package);
  });
}
