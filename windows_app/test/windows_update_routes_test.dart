import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_test.dart' show release;

void main() {
  test('accelerated metadata routes fall back and remember custom line',
      () async {
    final store = MemoryDesktopStore();
    final calls = <Uri>[];
    final service = WindowsUpdateService(
        lineStore: store,
        jsonLoader: (uri) async {
          calls.add(uri);
          if (uri.host == 'githubproxy.cc') {
            throw const SocketException('unavailable');
          }
          return [release('4.7.41')];
        });
    await expectLater(service.check(), throwsA(isA<Exception>()));
    expect(calls.map((u) => u.host), ['githubproxy.cc']);
    await service.setLine('https://githubcdn.com/');
    final result = await service.check();
    expect(result!.version, '4.7.41');
    expect(calls.first.host, 'githubproxy.cc');
    expect(calls.last.host, 'download.githubcdn.com');
    await service.setLine('https://my-proxy.example/');
    final next = WindowsUpdateService(lineStore: store);
    await next.loadLines();
    expect(next.routes(Uri.parse('https://github.com/a.zip')).first.toString(),
        'https://my-proxy.example/https://github.com/a.zip');
    expect(() => service.setLine('http://insecure'), throwsFormatException);
    expect(() => service.setLine('https://user:secret@bad.example/'),
        throwsFormatException);
  });
  test('continuously slow download is bounded and partial directory is removed',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final folder = Directory.systemTemp.createTempSync('update-deadline-');
    server.listen((request) async {
      request.response.headers.contentLength = 10000;
      try {
        for (var i = 0; i < 100; i++) {
          request.response.add(List.filled(100, 0));
          await request.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      } catch (_) {
      } finally {
        await request.response.close().catchError((_) {});
      }
    });
    final service = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        downloadTimeout: const Duration(milliseconds: 100),
        downloadDirectory: () async => folder);
    final release = WindowsRelease(
        version: '4.7.41',
        notes: '',
        page: Uri.parse('https://github.com/Booyong/JIEMEI'),
        url: Uri.parse('http://127.0.0.1:${server.port}/slow'),
        name: 'test.zip',
        size: 10000);
    final watch = Stopwatch()..start();
    await expectLater(
        service.download(release, (_) {}), throwsA(isA<Exception>()));
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(folder.listSync(), isEmpty);
    await server.close(force: true);
    folder.deleteSync();
  });
}
