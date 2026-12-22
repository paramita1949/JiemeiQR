// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_speed_test.dart' show RoutedClient;
import 'windows_update_test.dart' show zip;

Map<String, Object?> release(String version) => {
      'tag_name': 'windows-v$version',
      'body': '改善更新体验',
      'assets': [
        {
          'name': 'Jiemei-Windows-v$version-x64.zip',
          'size': 123,
          'browser_download_url':
              'https://github.com/Booyong/JIEMEI/releases/download/windows-v$version/package.zip'
        }
      ]
    };

class ControlledUpdate extends WindowsUpdateService {
  ControlledUpdate()
      : super(
            currentVersion: '4.7.1',
            lineStore: MemoryDesktopStore(),
            releaseLoader: () async => [release('4.7.99')]);
  Completer<void>? pending;
  int starts = 0, cancels = 0;
  @override
  Future<void> upgrade(WindowsRelease release, ValueChanged<double> progress,
      {VoidCallback? onInstalling}) async {
    starts++;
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

class DelayedLines extends MemoryDesktopStore {
  final entered = Completer<void>();
  final result = Completer<String?>();
  @override
  Future<String?> read(String name) {
    if (!entered.isCompleted) entered.complete();
    return result.future;
  }
}

class RecordingClient extends RoutedClient {
  RecordingClient(super.port, this.calls);
  final List<Uri> calls;
  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    calls.add(url);
    return super.getUrl(url.replace(
        queryParameters: {...url.queryParameters, '_source': url.host}));
  }
}

WindowsRelease package(List<int> bytes, {String? digest, int? size}) =>
    WindowsRelease(
        version: '4.7.99',
        notes: '改善更新体验',
        page: Uri.parse('https://github.com/Booyong/JIEMEI'),
        url: Uri.parse(
            'https://github.com/Booyong/JIEMEI/releases/download/windows-v4.7.99/package.zip'),
        name: 'package.zip',
        size: size ?? bytes.length,
        digest: digest ?? 'sha256:${sha256.convert(bytes)}');

class InstallGate extends WindowsUpdateService {
  InstallGate(Completer<void> gate, VoidCallback started, VoidCallback quit)
      : super(
            currentVersion: '4.7.1',
            lineStore: MemoryDesktopStore(),
            releaseLoader: () async => [release('4.7.99')],
            installPackage: (file, version, digest) {
              started();
              return gate.future;
            },
            quitApplication: quit);
  @override
  Future<File> download(
          WindowsRelease release, ValueChanged<double> progress) async =>
      File('injected-verified-package.zip');
}

void main() {
  test(
      'injected metadata confirms first-source failure and current Windows channel',
      () async {
    final calls = <Uri>[];
    final service = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        jsonLoader: (uri) async {
          calls.add(uri);
          throw const SocketException('first source offline');
        });
    await expectLater(service.check(), throwsA(isA<SocketException>()));
    expect(calls, hasLength(1));
    expect(calls.single.host, 'githubproxy.cc');
    expect(calls.single.path,
        contains('/Booyong/JIEMEI/main/windows-update.json'));
    expect(selectWindowsRelease([release('4.7.99')]), isNotNull);
    print(
        'CHANNEL_CURRENT Windows=Booyong/JIEMEI injectedFirstSourceCalls=1 thisTaskChangedChannel=false');
  });
  test('cancel while loading source preferences stops before HTTP and retries',
      () async {
    final store = DelayedLines();
    final dir = await Directory.systemTemp.createTemp('unified-update-load-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bytes = zip();
    final calls = <Uri>[];
    server.listen((r) async {
      r.response.add(bytes);
      await r.response.close();
    });
    final service = WindowsUpdateService(
        lineStore: store,
        clientFactory: () => RecordingClient(server.port, calls),
        downloadDirectory: () async => dir);
    try {
      final task = service.download(package(bytes), (_) {});
      final assertion =
          expectLater(task, throwsA(isA<WindowsUpdateCancelled>()));
      await store.entered.future;
      service.cancelDownload();
      store.result.complete(null);
      await assertion;
      expect(calls, isEmpty);
      expect(service.activeDownloadRoute, isNull);
      final file = await service.download(package(bytes), (_) {});
      expect(await file.readAsBytes(), bytes);
      expect(calls, hasLength(1));
      print(
          'CANCEL_SOURCE_LOAD cancelled=true httpBeforeRetry=0 retry=verifiedZIP');
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });

  test(
      'real HTTP metadata and downloads never fall back; manual switch retries',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = await Directory.systemTemp.createTemp('unified-update-route-');
    final calls = <Uri>[];
    final bytes = zip();
    server.listen((r) async {
      if (r.uri.queryParameters['_source'] == 'first.example') {
        r.response.statusCode = 503;
      } else if (r.uri.path.contains('api.github.com')) {
        r.response.write(jsonEncode([release('4.7.99')]));
      } else {
        r.response.add(bytes);
      }
      await r.response.close();
    });
    final service = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        clientFactory: () => RecordingClient(server.port, calls),
        downloadDirectory: () async => dir);
    await service.setLines(const [
      WindowsUpdateLine(
          id: 'first', name: '第一', prefix: 'https://first.example/'),
      WindowsUpdateLine(
          id: 'second', name: '第二', prefix: 'https://second.example/'),
      WindowsUpdateLine(id: 'official', name: '直连', prefix: '')
    ]);
    try {
      await expectLater(service.check(), throwsA(isA<HttpException>()));
      await expectLater(service.download(package(bytes), (_) {}),
          throwsA(isA<HttpException>()));
      expect(calls.map((u) => u.host), ['first.example', 'first.example']);
      expect(service.lastCheckRoute, isNull);
      expect(service.lastDownloadRoute, isNull);
      expect(dir.listSync(), isEmpty);
      await service.setLine('https://second.example/');
      expect((await service.check())!.version, '4.7.99');
      expect(
          await (await service.download(package(bytes), (_) {})).readAsBytes(),
          bytes);
      expect(calls.map((u) => u.host), [
        'first.example',
        'first.example',
        'second.example',
        'second.example'
      ]);
      expect(service.selectedPrefix, 'https://second.example/');
      print(
          'HTTP_FIRST_SOURCE checks=2 downloads=2 autoFallback=0 manualSwitch=true');
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });

  test('manual switch cancels real old HTTP body before downloading new source',
      () async {
    final entered = Completer<void>();
    final calls = <Uri>[];
    final bytes = zip();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = await Directory.systemTemp.createTemp('unified-update-switch-');
    final clients = <RecordingClient>[];
    server.listen((r) async {
      if (r.uri.queryParameters['_source'] == 'first.example') {
        r.response.contentLength = bytes.length;
        r.response.add(bytes.take(3).toList());
        await r.response.flush();
        entered.complete();
      } else {
        r.response.add(bytes);
        await r.response.close();
      }
    });
    final service = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        clientFactory: () {
          final c = RecordingClient(server.port, calls);
          clients.add(c);
          return c;
        },
        downloadDirectory: () async => dir);
    await service.setLine('https://first.example/');
    try {
      final old = service.download(package(bytes), (_) {});
      final assertion =
          expectLater(old, throwsA(isA<WindowsUpdateCancelled>()));
      await entered.future;
      service.cancelDownload();
      await assertion;
      expect(clients.first.closed, true);
      expect(dir.listSync(), isEmpty);
      await service.setLine('https://second.example/');
      final file = await service.download(package(bytes), (_) {});
      expect(await file.readAsBytes(), bytes);
      expect(calls.map((u) => u.host), ['first.example', 'second.example']);
      print(
          'HTTP_SWITCH oldCancelled=true oldClientClosed=true partialRemoved=true newZIPVerified=true');
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });

  test(
      'HTTP safety rejects size digest unsafe ZIP and preserves existing files',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dir = await Directory.systemTemp.createTemp('unified-update-safety-');
    var bytes = zip();
    final calls = <Uri>[];
    server.listen((r) async {
      r.response.add(bytes);
      await r.response.close();
    });
    final keep = File('${dir.path}/package.zip');
    await keep.writeAsString('PRISTINE');
    final service = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        clientFactory: () => RecordingClient(server.port, calls),
        downloadDirectory: () async => dir);
    try {
      for (final info in [
        package(bytes, size: bytes.length + 1),
        package(bytes, size: bytes.length - 1),
        package(bytes, digest: 'sha256:${'0' * 64}')
      ]) {
        await expectLater(
            service.download(info, (_) {}), throwsFormatException);
      }
      for (final path in ['../escape.exe', 'jiemei.sqlite', 'data/a:stream']) {
        bytes = zip(bad: path);
        await expectLater(
            service.download(package(bytes), (_) {}), throwsFormatException);
      }
      bytes = zip();
      await expectLater(service.download(package(bytes), (_) {}),
          throwsA(isA<FileSystemException>()));
      expect(await keep.readAsString(), 'PRISTINE');
      expect(dir.listSync().whereType<Directory>(), isEmpty);
      var installed = false;
      final protected = WindowsUpdateService(
          currentVersion: '4.7.1',
          lineStore: MemoryDesktopStore(),
          installPackage: (file, version, digest) async {
            installed = true;
          });
      await expectLater(
          protected.upgrade(
              WindowsRelease(
                  version: '4.7.99',
                  notes: '',
                  page: package(bytes).page,
                  url: package(bytes).url,
                  name: 'x.zip',
                  size: bytes.length),
              (_) {}),
          throwsFormatException);
      expect(installed, false);
      print(
          'HTTP_SAFETY incomplete=true oversized=true SHA=true unsafeZIP=3 collisionPreserved=true missingDigestNoInstall=true');
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });

  for (final close in ['windows-update-close', 'windows-update-cancel']) {
    testWidgets('dialog cancellation switch close and reopen retry $close',
        (t) async {
      final service = ControlledUpdate();
      await service.setLines(const [
        WindowsUpdateLine(id: 'a', name: '源甲', prefix: 'https://a.example/'),
        WindowsUpdateLine(id: 'b', name: '源乙', prefix: 'https://b.example/')
      ]);
      final c = WindowsUpdateController(service);
      await c.check();
      await t.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => WindowsUpdateDialog(controller: c)),
                      child: const Text('打开'))))));
      await t.tap(find.text('打开'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('windows-update-start')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('windows-update-line')));
      await t.pumpAndSettle();
      await t.tap(find.text('源乙').last);
      await t.pumpAndSettle();
      expect(service.starts, 2);
      expect(service.cancels, 1);
      await t.tap(find.byKey(ValueKey(close)));
      await t.pumpAndSettle();
      if (close == 'windows-update-cancel') {
        expect(find.text('已取消，可重新下载'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('windows-update-close')));
        await t.pumpAndSettle();
      }
      expect(find.byType(WindowsUpdateDialog), findsNothing);
      await t.tap(find.text('打开'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('windows-update-start')));
      await t.pumpAndSettle();
      expect(service.starts, 3);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      c.dispose();
      expect(t.takeException(), isNull);
      print(
          'DIALOG_RETRY close=$close sourceSwitchCancelledOld=true reopened=true retryStarted=true');
    });
  }

  testWidgets(
      'installation disables close cancel source and preserves route until completion',
      (t) async {
    final gate = Completer<void>();
    var installs = 0, quits = 0;
    final service = InstallGate(gate, () => installs++, () => quits++);
    final c = WindowsUpdateController(service);
    await c.check();
    c.release = package(zip());
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => WindowsUpdateDialog(controller: c)),
                    child: const Text('打开'))))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('windows-update-start')));
    await t.pump();
    expect(installs, 1);
    expect(quits, 0);
    expect(
        t
            .widget<IconButton>(
                find.byKey(const ValueKey('windows-update-close')))
            .onPressed,
        isNull);
    expect(
        t
            .widget<TextButton>(
                find.byKey(const ValueKey('windows-update-cancel')))
            .onPressed,
        isNull);
    expect(
        t
            .widget<DropdownButtonFormField<String>>(
                find.byKey(const ValueKey('windows-update-line')))
            .onChanged,
        isNull);
    expect(t.widget<PopScope>(find.byType(PopScope).last).canPop, false);
    gate.complete();
    await t.pumpAndSettle();
    expect(quits, 1);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
    print(
        'INSTALL_GATE close=false cancel=false changeSource=false pop=false quitOnlyAfterInstall=true');
  });
}
