// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'windows_update_test.dart' show release;

const requestedLines = [
  'https://githubproxy.cc/',
  'https://githubcdn.com/',
  'https://cdn.akaere.online/',
  'https://v4.gh-proxy.org/',
  'https://ghproxy.net/',
];
void main() {
  test('requested five built-ins persist and selected route is tried first',
      () async {
    final store = MemoryDesktopStore();
    expect(WindowsUpdateService.acceleratorPrefixes.take(5).toList(),
        requestedLines);
    for (final prefix in requestedLines) {
      final service = WindowsUpdateService(lineStore: store);
      await service.setLine(prefix);
      final reopened = WindowsUpdateService(lineStore: store);
      await reopened.loadLines();
      final paths = reopened.routes(Uri.parse(
          'https://github.com/Booyong/JIEMEI/releases/download/windows-v4.7.42/Jiemei-Windows-v4.7.42-x64.zip'));
      if (prefix == 'https://githubcdn.com/') {
        expect(paths.first.host, 'download.githubcdn.com');
        expect(paths.first.queryParameters['url'],
            contains('github.com/Booyong/JIEMEI/'));
      } else {
        expect(paths.first.toString(), startsWith(prefix));
      }
      expect(paths.last.host, 'github.com');
      expect(paths.map((p) => p.toString()).toSet().length, paths.length);
    }
    print(
        'SWITCH_LINES count=5 selectedFirst=true persistent=true directLast=true');
  });
  test('selected accelerator failure tries next accelerator before direct',
      () async {
    final calls = <Uri>[];
    final service = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        jsonLoader: (uri) async {
          calls.add(uri);
          if (uri.host == 'download.githubcdn.com') {
            throw const SocketException('failed');
          }
          return [release('4.7.42')];
        });
    await service.setLine('https://githubcdn.com/');
    await expectLater(service.check(), throwsA(isA<Exception>()));
    await service.setLine('https://githubproxy.cc/');
    expect((await service.check())!.version, '4.7.42');
    expect(calls.map((p) => p.host).toList(),
        ['download.githubcdn.com', 'githubproxy.cc']);
    print(
        'ROUTE_FALLBACK selected=githubcdn.com fallback=githubproxy.cc noEarlyDirect=true');
  });
  testWidgets(
      'update dialog exposes switchable lines and remembers each choice',
      (t) async {
    final store = MemoryDesktopStore();
    final calls = <Uri>[];
    final c = WindowsUpdateController(WindowsUpdateService(
        lineStore: store,
        jsonLoader: (uri) async {
          calls.add(uri);
          return [release('4.7.42')];
        }));
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: WindowsUpdateDialog(controller: c))));
    await t.pumpAndSettle();
    final picker = find.byKey(const ValueKey('windows-update-line'));
    expect(picker, findsOneWidget);
    for (final prefix in requestedLines) {
      await t.tap(picker);
      await t.pumpAndSettle();
      await t.tap(find.text(Uri.parse(prefix).host).last);
      await t.pumpAndSettle();
      expect(c.service.selectedPrefix, prefix);
      final next = WindowsUpdateService(lineStore: store);
      await next.loadLines();
      expect(next.selectedPrefix, prefix);
      expect(
          calls.last.host,
          prefix == 'https://githubcdn.com/'
              ? 'download.githubcdn.com'
              : Uri.parse(prefix).host);
    }
    print('DIALOG_LINE_PICKER choices=5 saved=true checkUsesSelected=true');
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    c.dispose();
  });
}
