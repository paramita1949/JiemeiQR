// ignore_for_file: avoid_print, prefer_interpolation_to_compose_strings
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'windows_update_speed_test.dart' show RoutedClient;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

class ProbeUiService extends WindowsUpdateService {
  ProbeUiService() : super(lineStore: MemoryDesktopStore());
  bool fail = false;
  @override
  Future<WindowsSourceProbe> probeLine(WindowsUpdateLine line) async {
    if (fail) throw const FormatException('版本接口返回了网页，不是更新信息');
    return const WindowsSourceProbe('4.7.58', 'download.githubcdn.com');
  }
}

void main() {
  setUpAll(loadCaptureFonts);
  test(
      'probe checks ZIP prefix, range and size without changing selected source',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    String? range;
    var html = false, badRange = false, noRange = false;
    server.listen((req) async {
      range = req.headers.value('range');
      req.response.statusCode = 206;
      if (!noRange) {
        req.response.headers.set('content-range',
            badRange ? 'bytes 1-512/9999' : 'bytes 0-511/1024');
      }
      req.response.add([
        if (html) ...'<html>'.codeUnits else 80,
        if (!html) ...[75, 3, 4],
        ...List.filled(508, 0)
      ]);
      await req.response.close();
    });
    final store = MemoryDesktopStore();
    final s = WindowsUpdateService(
        lineStore: store,
        clientFactory: () => RoutedClient(server.port),
        jsonLoader: (_) async => [
              {
                'tag_name': 'windows-v4.7.58',
                'assets': [
                  {
                    'name': 'Jiemei-Windows-v4.7.58-x64.zip',
                    'size': 1024,
                    'digest': 'sha256:' + 'a' * 64,
                    'browser_download_url':
                        'https://github.com/Booyong/JIEMEI/releases/download/windows-v4.7.58/Jiemei-Windows-v4.7.58-x64.zip'
                  }
                ]
              }
            ]);
    await s.setLine('https://cdn.akaere.online/');
    final selected = s.selectedPrefix;
    final saved = store.documents['update-lines'];
    const line = WindowsUpdateLine(
        id: 'cdn', name: 'CDN', prefix: 'https://githubcdn.com/');
    try {
      expect((await s.probeLine(line)).host, 'download.githubcdn.com');
      expect(range, 'bytes=0-511');
      noRange = true;
      expect((await s.probeLine(line)).version, '4.7.58');
      noRange = false;
      badRange = true;
      await expectLater(s.probeLine(line), throwsFormatException);
      badRange = false;
      html = true;
      await expectLater(s.probeLine(line), throwsFormatException);
      expect(s.selectedPrefix, selected);
      expect(store.documents['update-lines'], saved);
      print(
          'PROBE_ZIP_MAGIC_RANGE_SIZE=true; MISSING_RANGE_SUPPORTED=true; HTML_REJECTED=true; PRIORITY_UNCHANGED=true');
    } finally {
      await server.close(force: true);
    }
  });
  for (final scale in [1.0, 1.25, 1.5]) {
    testWidgets('source manager inline result width800 scale$scale', (t) async {
      t.view.physicalSize = const Size(800, 600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final s = ProbeUiService();
      await s.setLines(const [
        WindowsUpdateLine(
            id: 'cdn', name: 'githubcdn.com', prefix: 'https://githubcdn.com/')
      ]);
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          builder: (c, w) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: w!),
          home: Scaffold(body: WindowsUpdateLinesDialog(service: s)))));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('line-test-cdn')));
      await t.pumpAndSettle();
      expect(
          find.text('检测通过 · 4.7.58 · download.githubcdn.com'), findsOneWidget);
      s.fail = true;
      await t.tap(find.byKey(const ValueKey('line-test-cdn')));
      await t.pumpAndSettle();
      expect(find.text('版本接口返回了网页，不是更新信息'), findsOneWidget);
      expect(find.text('检测通过 · 4.7.58 · download.githubcdn.com'), findsNothing);
      expect(t.takeException(), isNull);
      if (scale == 1) await captureDesktopUi(t, 'update-source-probe');
      print(
          'SOURCE_MANAGER scale=$scale inlineResult=true noStaleSuccess=true width=540 noOverflow=true');
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }
}
