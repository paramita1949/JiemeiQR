import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  for (final size in [
    const Size(1280, 800),
    const Size(1440, 900),
    const Size(1920, 1080),
    const Size(1440, 600)
  ]) {
    testWidgets('native canvas fills width ${size.width}x${size.height}',
        (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final layout = await DesktopWorkspace.load(store: MemoryDesktopStore());
      final original =
          jsonEncode(layout.widgets.map((e) => e.toJson()).toList());
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Row(children: [
        const SizedBox(width: 186),
        Expanded(
            child: DesktopCanvas(
                workspace: layout, componentBuilder: (c) => Text(c.type))),
      ]))));
      await t.pumpAndSettle();
      final expected = t.getSize(find.byType(DesktopCanvas)).width - 32;
      final board = find.byType(DragTarget<String>);
      final actual = t.getBottomRight(board).dx - t.getTopLeft(board).dx;
      final scaledText = find.byType(FittedBox).evaluate().length;
      final horizontal = find
          .byType(Scrollable)
          .evaluate()
          .where((e) =>
              (e.widget as Scrollable).axisDirection == AxisDirection.right)
          .length;
      // ignore: avoid_print
      print(
          'WIDTH_PROBE ${size.width}x${size.height} expected=$expected actual=$actual scaledText=$scaledText horizontal=$horizontal');
      expect(
          jsonEncode(layout.widgets.map((e) => e.toJson()).toList()), original);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      layout.dispose();
      expect(actual, closeTo(expected, .1));
      expect(scaledText, 0);
      expect(horizontal, 0);
    });
  }
}
