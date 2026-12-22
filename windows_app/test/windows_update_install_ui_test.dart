import 'dart:io';
import 'package:flutter/material.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';

void main() {
  testWidgets('update dialog remains bounded at desktop sizes and text scales',
      (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final c = WindowsUpdateController(WindowsUpdateService(
        currentVersion: '4.7.42',
        releaseLoader: () async => [
              {
                'tag_name': 'windows-v4.7.43',
                'body': '自动升级并保留订单库存和布局',
                'assets': [
                  {
                    'name': 'Jiemei-Windows-v4.7.43-x64.zip',
                    'size': 123,
                    'browser_download_url':
                        'https://github.com/paramita1949/JiemeiQR/releases/download/windows-v4.7.43/package.zip'
                  }
                ]
              }
            ]));
    await c.check();
    for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
      for (final height in [600.0, 768.0]) {
        for (final scale in [1.0, 1.25, 1.5]) {
          t.view.physicalSize = Size(width, height);
          await t.pumpWidget(MaterialApp(
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!),
              home: Scaffold(body: WindowsUpdateDialog(controller: c))));
          await t.pump();
          final field =
              t.getSize(find.byKey(const ValueKey('windows-update-line')));
          expect(field.width, lessThanOrEqualTo(480));
          expect(t.takeException(), isNull);
          // ignore: avoid_print
          print(
              'UPDATE_LAYOUT window=$width x $height scale=$scale fieldWidth=${field.width}');
        }
      }
    }
    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
  testWidgets('preferred route is not mislabeled as actual successful route',
      (t) async {
    var offline = false;
    final s = WindowsUpdateService(
        lineStore: MemoryDesktopStore(),
        jsonLoader: (uri) async {
          if (offline || uri.host == 'cdn.akaere.online') {
            throw const SocketException('offline');
          }
          return [
            {
              'tag_name': 'windows-v4.7.42',
              'assets': [
                {
                  'name': 'Jiemei-Windows-v4.7.42-x64.zip',
                  'size': 123,
                  'browser_download_url':
                      'https://github.com/paramita1949/JiemeiQR/releases/download/windows-v4.7.42/package.zip',
                }
              ]
            }
          ];
        });
    await s.setLines([
      const WindowsUpdateLine(
          id: 'first',
          name: 'cdn.akaere.online',
          prefix: 'https://cdn.akaere.online/'),
      const WindowsUpdateLine(
          id: 'second',
          name: 'v4.gh-proxy.org',
          prefix: 'https://v4.gh-proxy.org/'),
    ]);
    final c = WindowsUpdateController(s);
    await c.check();
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: WindowsUpdateDialog(controller: c))));
    // ignore: avoid_print
    print('PREFERRED=${s.selectedPrefix};ACTUAL=${s.lastRoute}');
    expect(find.text('更新源'), findsOneWidget);
    expect(s.lastCheckRoute, isNull);
    await s.setLine('https://v4.gh-proxy.org/');
    await c.check();
    await t.pump();
    expect(find.text('检查源：v4.gh-proxy.org'), findsOneWidget);
    offline = true;
    await c.check();
    await t.pump();
    expect(find.text('检查源：v4.gh-proxy.org'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
  testWidgets('download action must install and restart, not open ZIP folder',
      (t) async {
    final c = WindowsUpdateController(WindowsUpdateService(
      currentVersion: '4.7.42',
      releaseLoader: () async => [
        {
          'tag_name': 'windows-v4.7.43',
          'body': '升级',
          'assets': [
            {
              'name': 'Jiemei-Windows-v4.7.43-x64.zip',
              'size': 123,
              'browser_download_url':
                  'https://github.com/paramita1949/JiemeiQR/releases/download/windows-v4.7.43/package.zip',
            }
          ],
        }
      ],
    ));
    await c.check();
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: WindowsUpdateDialog(controller: c))));
    final action = find.text('更新').evaluate().isNotEmpty
        ? 'install-and-restart'
        : 'download-only';
    // ignore: avoid_print
    print('UPDATE_ACTION=$action');
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('打开下载目录'), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
}
