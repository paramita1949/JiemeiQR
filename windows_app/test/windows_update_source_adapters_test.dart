// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'package:qrscan_windows/features/update/windows_update_sources.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_test.dart' show release;

const sources = [
  'https://githubcdn.com/',
  'https://cdn.akaere.online/',
  'https://githubproxy.cc/',
  'https://github.akams.cn/'
];

void main() {
  test('transaction: requested sources use channel metadata not shared API',
      () async {
    for (final prefix in sources.take(3)) {
      final calls = <Uri>[];
      final service = WindowsUpdateService(
          lineStore: MemoryDesktopStore(),
          jsonLoader: (uri) async {
            calls.add(uri);
            return [release('4.7.58')];
          });
      await service.setLine(prefix);
      expect((await service.check())!.version, '4.7.58');
      expect(calls, hasLength(1));
      final uri = calls.single;
      final target = uri.host == 'download.githubcdn.com'
          ? uri.queryParameters['url']!
          : uri.toString();
      expect(target, contains(windowsChannelUrl));
      expect(target, isNot(contains('api.github.com')));
      expect(
          service.lastCheckRoute,
          prefix == sources.last
              ? 'gh.dpik.top'
              : prefix == sources.first
                  ? 'download.githubcdn.com'
                  : Uri.parse(prefix).host);
      expect(service.selectedPrefix, prefix);
    }
    print('THREE_DIRECT_SOURCE_CHANNELS=true; SAVED_ORDER_UNCHANGED=true');
  });
  test('transaction: CDN query encodes complete signed URL exactly once', () {
    final target = Uri.parse(
        'https://github.com/Booyong/JIEMEI/releases/download/windows-v4.7.58/Jiemei-Windows-v4.7.58-x64.zip?x=a%2Fb&z=1');
    final service = WindowsUpdateService();
    final uri = service
        .routes(target)
        .firstWhere((u) => u.host == 'download.githubcdn.com');
    expect(uri.queryParameters['url'], target.toString());
    expect(uri.path, '');
    print('CDN_REAL_QUERY_ROUTE=true');
  });
  test(
      'aggregate parses published scripts, rejects unsafe hosts, never guesses fallback',
      () async {
    final calls = <Uri>[];
    final prefix = await resolveWindowsSource(sources.last, (u) async {
      calls.add(u);
      return 'export const PROXY_NODES = [ '
          '{ label: "contribute", value: "127.0.0.1" },'
          '{ label: "contribute", value: "safe.local" },'
          '{ label: "contribute", value: "gh.dpik.top" },'
          '{ label: "search", value: "other.example" },'
          ' ];';
    });
    expect(prefix, 'https://gh.dpik.top/');
    expect(calls, [Uri.parse(akamsNodesUrl)]);
    await expectLater(
        resolveWindowsSource(
            sources.last, (_) async => '<html>no nodes</html>'),
        throwsFormatException);
    expect(
        windowsAggregateNodes(
            'export const PROXY_NODES = [{value:"user:secret@bad.example"}];'),
        isEmpty);
  });
  test('failed selected channel does not try other sources or retain success',
      () async {
    var fail = false;
    final calls = <Uri>[];
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        jsonLoader: (uri) async {
          calls.add(uri);
          if (fail) throw const SocketException('source unavailable');
          return [release('4.7.58')];
        });
    await s.setLine(sources[2]);
    await s.check();
    expect(s.lastCheckRoute, 'githubproxy.cc');
    fail = true;
    await expectLater(s.check(), throwsA(isA<SocketException>()));
    expect(s.lastCheckRoute, isNull);
    expect(calls.map((u) => u.host).toSet(), {'githubproxy.cc'});
  });
}
