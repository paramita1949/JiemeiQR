// ignore_for_file: avoid_print, prefer_interpolation_to_compose_strings
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_source_adapters_test.dart' show sources;
import 'windows_update_test.dart' show NativeHttpOverrides;

void main() {
  test(
      'live: four selected sources check and download verified Windows package',
      () async {
    HttpOverrides.global = NativeHttpOverrides();
    final dir = await Directory.systemTemp.createTemp('qrscan-live-source-');
    try {
      for (final prefix in sources) {
        final folder =
            await Directory('${dir.path}/${Uri.parse(prefix).host}').create();
        final service = WindowsUpdateService(
            lineStore: MemoryDesktopStore(),
            clientFactory: () => NativeHttpOverrides().createHttpClient(null),
            downloadDirectory: () async => folder);
        await service.setLine(prefix);
        print('LIVE_START=' + prefix);
        final probe = await service.probeLine(service.lines.first);
        print('LIVE_PROBE=' + prefix + ' ' + probe.version + ' ' + probe.host);
        final release = (await service.check())!;
        final file = await service.download(release, (_) {});
        final bytes = await file.readAsBytes();
        expect(bytes.length, release.size);
        expect('sha256:' + sha256.convert(bytes).toString(), release.digest);
        validateWindowsArchive(bytes);
        expect(service.selectedPrefix, prefix);
        print(
            'LIVE_SOURCE selected=$prefix metadata=${service.lastCheckRoute} download=${service.lastDownloadRoute} version=${release.version} bytes=${bytes.length} SHA256=${sha256.convert(bytes)} ZIP_VALID=true');
      }
    } finally {
      await dir.delete(recursive: true);
    }
  },
      skip: Platform.environment['QRSCAN_LIVE_SOURCES'] != '1',
      timeout: const Timeout(Duration(minutes: 8)));
}
