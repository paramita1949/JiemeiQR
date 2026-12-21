// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'package:qrscan_windows/features/update/windows_update_installer.dart';
import 'windows_update_test.dart' show zip;

void main() {
  test('native hidden updater handshake releases EXE and starts staged version',
      () async {
    final dir = await Directory.systemTemp.createTemp('qrscan-native-install-');
    Process? old;
    try {
      final program = Directory('${dir.path}/program');
      await Directory('${program.path}/data').create(recursive: true);
      final executable = File('${program.path}/洁美管家.exe');
      final source = File('${dir.path}/fixture.cs');
      await source.writeAsString(r'''
using System; using System.IO; using System.Threading;
class Fixture { static void Main() {
 var root=AppDomain.CurrentDomain.BaseDirectory;
 var v=File.ReadAllText(Path.Combine(root,"data","app.so"));
 File.AppendAllText(Path.Combine(root,"fixture.log"),v+"\n");
 Thread.Sleep(v=="NEW"?6000:60000);
} }
''');
      final compiled = await Process.run(
          r'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe',
          ['/nologo', '/target:winexe', r'/out:program\洁美管家.exe', 'fixture.cs'],
          workingDirectory: dir.path);
      expect(compiled.exitCode, 0,
          reason: '${compiled.stdout}${compiled.stderr}');
      await File('${program.path}/data/app.so').writeAsString('OLD');
      final payload = Archive();
      for (final entry in <String, List<int>>{
        '洁美管家.exe': await executable.readAsBytes(),
        'flutter_windows.dll': [1, 2, 3],
        'data/app.so': utf8.encode('NEW'),
      }.entries) {
        payload
            .addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
      }
      final bytes = ZipEncoder().encode(payload);
      final package = File('${dir.path}/package.zip');
      await package.writeAsBytes(bytes);
      old = await Process.start(executable.path, []);
      final log = File('${program.path}/fixture.log');
      final wait = Stopwatch()..start();
      while (!await log.exists()) {
        expect(wait.elapsed.inSeconds, lessThan(10));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final job = await WindowsUpdateInstaller().prepare(
          package, '4.7.43', 'sha256:${sha256.convert(bytes)}',
          executable: executable.path, parentPid: old.pid);
      // Windows accepts this spelling of the same file. CI TEMP also uses
      // an 8.3 name (RUNNER~1), which PowerShell expands before comparison.
      final manifest = jsonDecode(await job.manifest.readAsString()) as Map;
      manifest['executable'] =
          (manifest['executable'] as String).replaceAll('\\', '/');
      await job.manifest.writeAsString(jsonEncode(manifest));
      await job.start(timeout: const Duration(seconds: 20));
      expect(await File('${program.path}/data/app.so').readAsString(), 'OLD');
      old.kill();
      await old.exitCode;
      final success = File('${job.root.path}/success');
      wait.reset();
      while (!await success.exists()) {
        final failure = File('${job.root.path}/failure.txt');
        if (await failure.exists()) fail(await failure.readAsString());
        expect(wait.elapsed.inSeconds, lessThan(15));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(await log.readAsLines(), ['OLD', 'NEW']);
      expect(await File('${program.path}/data/app.so').readAsString(), 'NEW');
      print(
          'NATIVE_JOB hiddenHandshake=true oldUntouchedUntilExit=true restart=NEW');
      await Future<void>.delayed(const Duration(seconds: 4));
    } finally {
      if (old != null) {
        old.kill();
        await old.exitCode;
      }
      try {
        await dir.delete(recursive: true);
      } on FileSystemException catch (error) {
        // Keep the original assertion/installer failure visible on CI.
        print('NATIVE_FIXTURE_CLEANUP=$error');
      }
    }
  }, skip: !Platform.isWindows, timeout: const Timeout(Duration(seconds: 60)));
  test('archive excludes databases, ambiguous paths and duplicate destinations',
      () {
    for (final bad in [
      'jiemei.sqlite',
      'data/../jiemei.sqlite',
      'data/a.',
      'data/CON.txt',
      'data/a:stream',
      r'data\..\escape.exe',
      'FLUTTER_WINDOWS.DLL'
    ]) {
      expect(() => validateWindowsArchive(zip(bad: bad)), throwsFormatException,
          reason: bad);
    }
    final directoryOnly = Archive()
      ..addFile(ArchiveFile.directory('洁美管家.exe'))
      ..addFile(ArchiveFile.directory('flutter_windows.dll'))
      ..addFile(ArchiveFile.directory('data/app.so'));
    expect(() => validateWindowsArchive(ZipEncoder().encode(directoryOnly)),
        throwsFormatException);
  });

  test('preparation stages verified files and never touches installed bytes',
      () async {
    final dir = await Directory.systemTemp.createTemp('qrscan-stage-');
    try {
      final package = File('${dir.path}/package.zip');
      final bytes = zip();
      await package.writeAsBytes(bytes);
      final executable = File('${dir.path}/program/洁美管家.exe');
      await executable.parent.create();
      await executable.writeAsString('pristine');
      final installer = WindowsUpdateInstaller();
      await expectLater(
          installer.prepare(package, '4.7.43', 'sha256:${'0' * 64}',
              executable: executable.path, parentPid: pid),
          throwsFormatException);
      final job = await installer.prepare(
          package, '4.7.43', 'sha256:${sha256.convert(bytes)}',
          executable: executable.path, parentPid: pid);
      final manifest = jsonDecode(await job.manifest.readAsString()) as Map;
      expect(manifest['parentPid'], pid);
      expect(manifest['version'], '4.7.43');
      expect((manifest['files'] as List).length, 3);
      expect(await executable.readAsString(), 'pristine');
      expect(await File('${job.root.path}/stage/data/app.so').readAsBytes(),
          [1, 2, 3]);
      expect((await job.script.readAsBytes()).take(3), [239, 187, 191]);
      expect(await job.script.readAsString(), startsWith('param'));
      print('INSTALL_PREPARED verified=true targetUntouched=true files=3');
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('real download reaches ready installer before quit; failure never quits',
      () async {
    final dir = await Directory.systemTemp.createTemp('qrscan-upgrade-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bytes = zip();
    server.listen((r) async {
      r.response.add(bytes);
      await r.response.close();
    });
    final events = <String>[];
    var fail = false;
    final service = WindowsUpdateService(
      currentVersion: '4.7.42',
      downloadDirectory: () async => dir,
      installPackage: (file, version, digest) async {
        expect(await file.readAsBytes(), bytes);
        expect(version, '4.7.43');
        expect(digest, 'sha256:${sha256.convert(bytes)}');
        events.add('installer-ready');
        if (fail) throw const FileSystemException('not ready');
      },
      quitApplication: () => events.add('quit'),
    );
    WindowsRelease release({String? digest, String version = '4.7.43'}) =>
        WindowsRelease(
            version: version,
            notes: '',
            page: Uri.parse('https://github.com'),
            url: Uri.parse('http://127.0.0.1:${server.port}/package.zip'),
            name: 'package.zip',
            size: bytes.length,
            digest: digest);
    try {
      await expectLater(
          service.upgrade(release(), (_) {}), throwsFormatException);
      expect(events, isEmpty);
      await service.upgrade(
          release(digest: 'sha256:${sha256.convert(bytes)}'), (_) {});
      expect(events, ['installer-ready', 'quit']);
      events.clear();
      fail = true;
      await expectLater(
          service.upgrade(
              release(digest: 'sha256:${sha256.convert(bytes)}'), (_) {}),
          throwsA(isA<FileSystemException>()));
      expect(events, ['installer-ready']);
      await expectLater(
          service.upgrade(
              release(
                  version: '4.7.42', digest: 'sha256:${sha256.convert(bytes)}'),
              (_) {}),
          throwsFormatException);
      print(
          'UPGRADE_SEQUENCE downloadVerified -> installerReady -> quit; failure=noQuit');
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });
}
