// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_speed_test.dart' show RoutedClient;
import 'windows_update_test.dart' show release, zip;

class ControlledUpdate extends WindowsUpdateService {
  ControlledUpdate()
      : super(
            currentVersion: '4.7.1',
            lineStore: MemoryDesktopStore(),
            releaseLoader: () async => [release('4.7.47')]);
  Completer<void>? pending;
  int starts = 0, cancels = 0;
  final prefixes = <String>[];
  @override
  Future<void> upgrade(WindowsRelease release, ValueChanged<double> progress,
      {VoidCallback? onInstalling}) async {
    starts++;
    prefixes.add(selectedPrefix);
    progress(.25);
    pending = Completer<void>();
    await pending!.future;
  }

  @override
  void cancelDownload() {
    if (pending != null && !pending!.isCompleted) {
      cancels++;
      pending!.completeError(const WindowsUpdateCancelled());
    }
  }
}

void main() {
  for (final body in [false, true]) {
    test(
        'cancel real HTTP ${body ? "body" : "headers"} keeps old files and cleans partial download',
        () async {
      final folder = await Directory.systemTemp.createTemp('qrscan-cancel-');
      final keep = File('${folder.path}/previous.zip');
      await keep.writeAsString('PRISTINE');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final entered = Completer<void>();
      server.listen((r) async {
        if (body) {
          r.response.headers.contentLength = 100000;
          r.response.add([1, 2, 3]);
          await r.response.flush();
        }
        if (!entered.isCompleted) entered.complete();
      });
      final service = WindowsUpdateService(
          lineStore: MemoryDesktopStore(),
          clientFactory: () => RoutedClient(server.port),
          downloadDirectory: () async => folder);
      final info = WindowsRelease(
          version: '4.7.47',
          notes: '',
          page: Uri.parse('https://github.com/paramita1949/JiemeiQR'),
          url: Uri.parse('http://127.0.0.1:${server.port}/update.zip'),
          name: 'new.zip',
          size: 100000);
      try {
        final result = service.download(info, (_) {});
        final assertion =
            expectLater(result, throwsA(isA<WindowsUpdateCancelled>()));
        await entered.future;
        final watch = Stopwatch()..start();
        service.cancelDownload();
        await assertion;
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
        expect(folder.listSync().whereType<Directory>(), isEmpty);
        expect(await keep.readAsString(), 'PRISTINE');
        expect(service.activeDownloadRoute, isNull);
        print(
            'CANCEL_HTTP body=$body immediate=true partialClean=true originalPreserved=true');
      } finally {
        await server.close(force: true);
        await folder.delete(recursive: true);
      }
    });
  }

  testWidgets(
      'update buttons cancel reset and manual source switch while downloading',
      (t) async {
    final s = ControlledUpdate();
    await s.setLines(const [
      WindowsUpdateLine(id: 'a', name: '源甲', prefix: 'https://a.example/'),
      WindowsUpdateLine(id: 'b', name: '源乙', prefix: 'https://b.example/')
    ]);
    final c = WindowsUpdateController(s);
    await c.check();
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: WindowsUpdateDialog(controller: c))));
    await t.tap(find.byKey(const ValueKey('windows-update-start')));
    await t.pumpAndSettle();
    expect(s.starts, 1);
    expect(find.text('取消下载'), findsOneWidget);
    expect(
        t
            .widget<DropdownButtonFormField<String>>(
                find.byKey(const ValueKey('windows-update-line')))
            .onChanged,
        isNotNull);
    await t.tap(find.byKey(const ValueKey('windows-update-line')));
    await t.pumpAndSettle();
    await t.tap(find.text('源乙').last);
    await t.pumpAndSettle();
    expect(s.starts, 2);
    expect(s.cancels, 1);
    expect(s.prefixes, ['https://a.example/', 'https://b.example/']);
    await t.tap(find.text('取消下载'));
    await t.pumpAndSettle();
    expect(s.cancels, 2);
    expect(find.text('已取消，可重新下载'), findsOneWidget);
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('发布页'), findsNothing);
    await t.tap(find.text('更新'));
    await t.pumpAndSettle();
    expect(s.starts, 3);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    expect(s.cancels, 3);
    c.dispose();
    print(
        'UPDATE_UI cancelReset=true manualSwitch=true restart=true disposeCancels=true simpleButtons=true');
  });

  test('selected download failure never probes next source', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    server.listen((r) async {
      requests++;
      r.response.statusCode = 503;
      await r.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('qrscan-single-source-');
    final bytes = zip();
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        clientFactory: () => RoutedClient(server.port),
        downloadDirectory: () async => dir);
    final info = WindowsRelease(
        version: '4.7.47',
        notes: '',
        page: Uri.parse('https://github.com/paramita1949/JiemeiQR'),
        url: Uri.parse(
            'https://github.com/paramita1949/JiemeiQR/releases/download/windows-v4.7.47/package.zip'),
        name: 'package.zip',
        size: bytes.length,
        digest: 'sha256:${sha256.convert(bytes)}');
    try {
      await expectLater(s.download(info, (_) {}), throwsA(isA<Exception>()));
      expect(requests, 1);
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });
}
