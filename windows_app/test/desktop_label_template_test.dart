import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'desktop_order_labels_test.dart' show fixture;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('transaction: single template editor and paired print preview',
      (t) async {
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(5),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    fontLoader: () async => Uint8List(0),
                    readResume: (_) async => null,
                    saveResume: (_, __) async {}))))));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('label-paper-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('label-paper-1')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('label-edit')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('label-paper-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('label-paper-1')), findsNothing);
    await captureDesktopUi(t, 'label-single-template');
    await t.tap(find.byKey(const ValueKey('label-lock')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('label-paper-1')), findsOneWidget);
    await captureDesktopUi(t, 'label-paired-output');
  });
  testWidgets('transaction: label size is not asserted as driver paper size',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopOrderLabelsDialog(
                detail: fixture(5),
                services: DesktopLabelServices(
                    layoutStore: MemoryDesktopStore(),
                    listPrinters: () async => [],
                    readResume: (_) async => null,
                    saveResume: (_, __) async {})))));
    await t.pumpAndSettle();
    expect(find.textContaining('每张40 × 30mm'), findsNothing);
    expect(find.textContaining('40 × 30mm · 2列'), findsOneWidget);
  });
}
