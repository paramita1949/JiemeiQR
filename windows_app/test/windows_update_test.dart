// ignore_for_file: avoid_print
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';

Map<String, Object?> release(String version, {bool prerelease = false}) => {
      'tag_name': 'windows-v$version',
      'body': '更新说明',
      'prerelease': prerelease,
      'assets': [
        {
          'name': '洁美管家-Windows-v$version-x64.zip',
          'size': 123,
          'browser_download_url':
              'https://github.com/paramita1949/JiemeiQR/releases/download/windows-v$version/package.zip'
        }
      ]
    };
List<int> zip({String? bad}) {
  final a = Archive();
  for (final name in [
    '洁美管家.exe',
    'flutter_windows.dll',
    'data/app.so',
    if (bad != null) bad
  ]) {
    a.addFile(ArchiveFile(name, 3, [1, 2, 3]));
  }
  return ZipEncoder().encode(a);
}

class NativeHttpOverrides extends HttpOverrides {}

void main() {
  test(
      'actual GitHub sanitized assets and canonical ASCII assets are recognized',
      () {
    for (final name in [
      '-Windows-v4.7.39-x64.zip',
      'Jiemei-Windows-v4.7.39-x64.zip'
    ]) {
      final liveShape = {
        'tag_name': 'windows-v4.7.39',
        'draft': false,
        'prerelease': false,
        'body': 'Windows更新',
        'assets': [
          {
            'name': name,
            'size': 19818878,
            'digest':
                'sha256:d24ed86f9568c4d8a22dd2aae8406ddc79bdfa496029bba750074c4c4e368f03',
            'browser_download_url':
                'https://github.com/paramita1949/JiemeiQR/releases/download/windows-v4.7.39/$name'
          }
        ]
      };
      final parsed = selectWindowsRelease([liveShape]);
      expect(parsed, isNotNull);
      expect(parsed!.name, name);
      expect(parsed.version, '4.7.39');
    }
    print('GITHUB_ACTUAL_ASSET sanitized=true canonicalAscii=true');
  });
  test('only stable independent Windows packages compare numerically', () {
    final latest = selectWindowsRelease([
      {'tag_name': 'auto-v99.0.0-r999', 'assets': []},
      release('4.7.9'),
      release('4.7.10'),
      release('9.0.0', prerelease: true),
      {...release('8.0.0'), 'draft': true},
      {
        ...release('7.0.0'),
        'assets': [
          {
            'name': '洁美管家-Windows-v7.0.0-x64.zip',
            'size': 1,
            'browser_download_url': 'https://evil.example/update.zip'
          }
        ]
      }
    ]);
    expect(latest!.version, '4.7.10');
    expect(compareWindowsVersions('4.7.10', '4.7.9'), greaterThan(0));
    expect(compareWindowsVersions('4.7.38', '4.7.38'), 0);
    expect(selectWindowsRelease([]), isNull);
    expect(() => validateWindowsArchive(zip(bad: '../escape.exe')),
        throwsFormatException);
    expect(() => validateWindowsArchive(zip()), returnsNormally);
    expect(() => validateWindowsArchive(ZipEncoder().encode(Archive())),
        throwsFormatException);
    print(
        'WINDOWS_CHANNEL stable=4.7.10 androidIgnored=true pathsChecked=true');
  });

  test(
      'new version reminder persists after network error and checks single-flight',
      () async {
    var calls = 0, fail = false;
    final service = WindowsUpdateService(
        currentVersion: '4.7.37',
        releaseLoader: () async {
          calls++;
          if (fail) throw const SocketException('offline');
          return [release('4.7.38')];
        });
    final c = WindowsUpdateController(service);
    await Future.wait([c.check(), c.check()]);
    expect(calls, 1);
    expect(c.hasUpdate, true);
    fail = true;
    await c.check();
    expect(c.hasUpdate, true);
    expect(c.error, isNotNull);
    print('UPDATE_REMINDER=true;NETWORK_ERROR_RETRY=true');
    c.dispose();
  });

  testWidgets(
      'real HTTP download validates size sha ZIP and cleans partial files',
      (t) async {
    await t.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('qrscan-update-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final bytes = zip();
      server.listen((request) async {
        request.response.add(bytes);
        await request.response.close();
      });
      final service = WindowsUpdateService(
          downloadDirectory: () async => dir,
          clientFactory: () => NativeHttpOverrides().createHttpClient(null));
      WindowsRelease info(int size, String digest) => WindowsRelease(
          version: '4.7.38',
          notes: '',
          page: Uri.parse(
              'https://github.com/paramita1949/JiemeiQR/releases/tag/windows-v4.7.38'),
          url: Uri.parse('http://127.0.0.1:${server.port}/update.zip'),
          name: 'update.zip',
          size: size,
          digest: digest);
      double progress = 0;
      try {
        final file = await service.download(
            info(bytes.length, 'sha256:${sha256.convert(bytes)}'),
            (v) => progress = v);
        expect(await file.readAsBytes(), bytes);
        expect(progress, 1);
        await expectLater(
            service.download(
                info(bytes.length + 1, 'sha256:${sha256.convert(bytes)}'),
                (_) {}),
            throwsFormatException);
        await expectLater(
            service.download(info(bytes.length, 'sha256:${'0' * 64}'), (_) {}),
            throwsFormatException);
        expect(dir.listSync().whereType<Directory>(), isEmpty);
        expect(await file.readAsBytes(), bytes);
        print(
            'DOWNLOAD size=${bytes.length};SHA_VERIFIED=true;PARTIAL_CLEANUP=true');
      } finally {
        await server.close(force: true);
        await dir.delete(recursive: true);
      }
    });
  });

  testWidgets('update dialog shows release and safe download actions',
      (t) async {
    final c = WindowsUpdateController(WindowsUpdateService(
        currentVersion: '4.7.37',
        releaseLoader: () async => [release('4.7.38')]));
    await c.check();
    await t.pumpWidget(
        MaterialApp(home: Scaffold(body: WindowsUpdateDialog(controller: c))));
    expect(find.text('发现新版本 4.7.38'), findsOneWidget);
    expect(find.text('下载并重启升级'), findsOneWidget);
    expect(find.text('更新说明'), findsOneWidget);
    expect(find.textContaining('自动关闭旧程序'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    c.dispose();
  });
}
