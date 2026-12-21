// ignore_for_file: avoid_print, prefer_interpolation_to_compose_strings
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';

class LiveStore implements DesktopPreferenceStore {
  @override
  Future<String?> read(String name) async => null;
  @override
  Future<void> write(String name, String json) async {}
}

void main() {
  test('real application accelerated metadata and SHA verified download',
      () async {
    final service = WindowsUpdateService(
        lineStore: LiveStore(),
        downloadDirectory: () async => Directory(
            'D:/img/QRSCAN/artifacts/windows-separation-20261219/DESKTOP_ALL_UPDATE_DOWNLOAD'));
    final release = await service.check();
    expect(release, isNotNull);
    print('LIVE_UPDATE version=' +
        release!.version +
        ' route=' +
        service.lastRoute.toString() +
        ' bytes=' +
        release.size.toString() +
        ' digest=' +
        release.digest.toString());
    final file = await service.download(release, (_) {});
    expect(await file.length(), release.size);
    print('LIVE_DOWNLOAD path=' +
        file.path +
        ' route=' +
        service.lastRoute.toString() +
        ' sizeShaZipPassed=true');
  },
      skip: Platform.environment['QRSCAN_LIVE_UPDATE'] != '1',
      timeout: const Timeout(Duration(minutes: 5)));
}
