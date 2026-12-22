// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_test.dart' show release;

class RoutedClient implements HttpClient {
  RoutedClient(this.port);
  final int port;
  final delegate = HttpOverrides.runWithHttpOverrides(
      () => HttpClient(), _NativeOverrides());
  bool closed = false;
  @override
  set connectionTimeout(Duration? value) => delegate.connectionTimeout = value;
  @override
  Future<HttpClientRequest> getUrl(Uri url) => delegate
      .getUrl(Uri.http('127.0.0.1:$port', url.path, url.queryParameters));
  @override
  void close({bool force = false}) {
    closed = true;
    delegate.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NativeOverrides extends HttpOverrides {}

void main() {
  test('metadata uses first selected accelerator with small first page',
      () async {
    final calls = <Uri>[];
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        jsonLoader: (uri) async {
          calls.add(uri);
          return [release('4.7.47')];
        });
    final watch = Stopwatch()..start();
    expect((await s.check())!.version, '4.7.47');
    watch.stop();
    print(
        'CHECK_FAST elapsedMs=${watch.elapsedMilliseconds} calls=${calls.map((u) => u.host).join(",")}');
    expect(calls.single.host, 'githubproxy.cc');
    expect(calls.single.path, contains('windows-update.json'));
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 200)));
    expect(s.lastCheckRoute, 'githubproxy.cc');
    expect(s.routes(Uri.parse('https://github.com/a.zip')).first.host,
        'githubproxy.cc');
  });

  test(
      'metadata stops after valid first page instead of fetching older 200 rows',
      () async {
    final pages = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      pages.add(request.uri.queryParameters['page']);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode([
        release('4.7.47'),
        for (var i = 0; i < 99; i++)
          {'tag_name': 'auto-v4.7.29-r$i', 'assets': []}
      ]));
      await request.response.close();
    });
    final clients = <RoutedClient>[];
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        clientFactory: () {
          final c = RoutedClient(server.port);
          clients.add(c);
          return c;
        });
    try {
      expect((await s.check())!.version, '4.7.47');
      print(
          'CHECK_PAGES count=${pages.length} closed=${clients.every((c) => c.closed)}');
      expect(pages.length, 1);
      expect(clients.every((c) => c.closed), true);
    } finally {
      await server.close(force: true);
    }
  });

  test('Android page requires next page not false Windows latest', () async {
    final pages = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      pages.add(request.uri.queryParameters['page']);
      request.response.write(jsonEncode(pages.length == 1
          ? [
              for (var i = 0; i < 20; i++)
                {'tag_name': 'auto-v99.0.0-r$i', 'assets': []}
            ]
          : [release('4.7.47')]));
      await request.response.close();
    });
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        clientFactory: () => RoutedClient(server.port));
    await s.setLine('https://api-proxy.example/');
    try {
      expect((await s.check())!.version, '4.7.47');
      expect(pages, [null, '2']);
    } finally {
      await server.close(force: true);
    }
  });

  test('selected failure does not switch sources or probe direct', () async {
    final calls = <String>[];
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        jsonLoader: (uri) async {
          calls.add(uri.host);
          if (uri.host != 'second.example') {
            throw const SocketException('unavailable');
          }
          return [release('4.7.47')];
        });
    await s.setLines(const [
      WindowsUpdateLine(
          id: 'first', name: '第一', prefix: 'https://first.example/'),
      WindowsUpdateLine(
          id: 'second', name: '第二', prefix: 'https://second.example/')
    ]);
    await expectLater(s.check(), throwsA(isA<Exception>()));
    expect(calls, ['first.example']);
    expect(s.lines.map((l) => l.id), ['first', 'second']);
    expect(s.lastCheckRoute, isNull);
  });
}
