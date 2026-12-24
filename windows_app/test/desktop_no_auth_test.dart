// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Existing transitive interface, only used to isolate test storage.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qrscan_windows/main.dart' as app;
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw const SocketException('offline startup regression');
}

void main() {
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('direct desktop no account width=$width scale=$scale',
          (t) async {
        final temporary = Directory.systemTemp.createTempSync('jiemei-noauth-');
        final paths = PathProviderPlatform.instance;
        final http = HttpOverrides.current;
        PathProviderPlatform.instance = _Paths(temporary.path);
        HttpOverrides.global = _Offline();
        t.view.physicalSize = Size(width, 768);
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() async {
          PathProviderPlatform.instance = paths;
          HttpOverrides.global = http;
          t.view.resetPhysicalSize();
          t.view.resetDevicePixelRatio();
          t.platformDispatcher.clearTextScaleFactorTestValue();
          await t.runAsync(() => temporary.delete(recursive: true));
        });
        await t.runAsync(() => FileDesktopPreferenceStore()
            .write('appearance', '{"theme":"dark","density":"compact"}'));
        await t.pumpWidget(const app.QrScanApp());
        for (var i = 0; i < 60; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)));
          await t.pump(const Duration(milliseconds: 25));
          if (find.byType(DesktopShell).evaluate().isNotEmpty &&
              t.widget<MaterialApp>(find.byType(MaterialApp)).themeMode ==
                  ThemeMode.dark) {
            break;
          }
        }
        expect(find.byType(DesktopShell), findsOneWidget);
        expect(t.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
            ThemeMode.dark);
        expect(find.byType(TextFormField), findsNothing);
        expect(t.takeException(), isNull);
        final directory = await t.runAsync(appDocumentsDirectory);
        if (Platform.environment['JIEMEI_DATA_DIR'] == null) {
          expect(directory!.path, startsWith(temporary.path));
          expect(directory.path, endsWith('JiemeiQR-NoAuth'));
        }
        print('NOAUTH width=$width scale=$scale desktop=1 login_fields=0');
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(milliseconds: 200));
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
      });
    }
  }
  test('startup login and license modules are removed, not disabled', () {
    final security = Directory('lib/features/security');
    expect(
        security.existsSync()
            ? security.listSync().whereType<File>()
            : <File>[],
        isEmpty);
    expect(
        File('lib/data/security_query_interceptor.dart').existsSync(), isFalse);
    final main = File('lib/main.dart').readAsStringSync();
    for (final symbol in [
      'SecurityGate',
      'LicenseController',
      'VaultSession',
      'acquireLicense'
    ]) {
      expect(main, isNot(contains(symbol)));
    }
  });
}
