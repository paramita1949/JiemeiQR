import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';

final desktopCaptureKey = GlobalKey();
ThemeData get desktopCaptureTheme => DesktopPreferences().theme;
Widget captureUi(Widget child) =>
    RepaintBoundary(key: desktopCaptureKey, child: child);

Future<void> loadCaptureFonts() async {
  if (Platform.environment['QRSCAN_UI_CAPTURE_DIR'] == null) return;
  for (final entry in [
    ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
    ('Microsoft YaHei', 'C:/Windows/Fonts/msyh.ttc'),
    ('SimSun', 'C:/Windows/Fonts/simsun.ttc'),
    ('Calibri', 'C:/Windows/Fonts/calibri.ttf'),
    ('Consolas', 'C:/Windows/Fonts/consola.ttf'),
    (
      'MaterialIcons',
      'C:/tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'
    )
  ]) {
    await (FontLoader(entry.$1)
          ..addFont(File(entry.$2).readAsBytes().then(ByteData.sublistView)))
        .load();
  }
}

Future<void> captureDesktopUi(WidgetTester t, String name) async {
  final directory = Platform.environment['QRSCAN_UI_CAPTURE_DIR'];
  if (directory == null) return;
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final boundary = desktopCaptureKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('$directory/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
