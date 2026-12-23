// ignore_for_file: avoid_print
import 'dart:typed_data';
import 'dart:async';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_monthly_report.dart';
import 'desktop_order_labels_test.dart' as labels;
import 'desktop_monthly_report_test.dart' as monthly;
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

Finder key(String value) => find.byKey(ValueKey(value));

Future<void> mountStudio(WidgetTester t,
    {double width = 1366,
    double height = 768,
    double scale = 1,
    bool dark = false}) async {
  t.view.physicalSize = Size(width, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final theme = dark
      ? ThemeData.dark(useMaterial3: true).copyWith(
          textTheme: desktopCaptureTheme.textTheme
              .apply(bodyColor: Colors.white, displayColor: Colors.white))
      : desktopCaptureTheme;
  await t.pumpWidget(captureUi(MaterialApp(
      theme: theme,
      builder: (c, w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: w!),
      home: Scaffold(
          body: DesktopOrderLabelsDialog(
              detail: labels.fixture(2000),
              services: DesktopLabelServices(
                  layoutStore: MemoryDesktopStore(),
                  listPrinters: () async => [
                        const Printer(
                            url: 'test://only',
                            name: '测试打印机',
                            isAvailable: true)
                      ],
                  fontLoader: () async => Uint8List(0),
                  readResume: (_) async => null,
                  saveResume: (_, __) async {}))))));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'transaction: locked pair, single template edit syncs both after relock',
      (t) async {
    await mountStudio(t);
    final left = key('label-element-0-merchant'),
        right = key('label-element-1-merchant');
    final beforeLeft = t.getRect(left), beforeRight = t.getRect(right);
    expect(t.widget<GestureDetector>(left).onPanUpdate, isNull);
    expect(key('label-edit'), findsOneWidget);
    await t.tap(key('label-edit'));
    await t.pumpAndSettle();
    expect(right, findsNothing);
    final editingBefore = t.getRect(left);
    await t.drag(left, const Offset(0, 25));
    await t.pumpAndSettle();
    expect(t.getRect(left).top, greaterThan(editingBefore.top));
    await t.tap(key('label-lock'));
    await t.pumpAndSettle();
    final dy = t.getRect(left).top - beforeLeft.top;
    expect(dy, greaterThan(0));
    expect(t.getRect(right).top - beforeRight.top, closeTo(dy, .1));
    expect(t.widget<GestureDetector>(right).onPanUpdate, isNull);
    expect(t.widget<GestureDetector>(left).onPanUpdate, isNull);
    expect(key('label-guide-x'), findsNothing);
    expect(key('label-guide-y'), findsNothing);
    print(
        'LOCKED_DEFAULT=true; LEFT_EDIT=true; RIGHT_SYNC=true; RIGHT_READONLY=true; RELOCKED=true');
  });
  testWidgets(
      'transaction: center snap shows crosshair and releases away from magnet',
      (t) async {
    await mountStudio(t);
    expect(key('label-edit'), findsOneWidget);
    await t.tap(key('label-edit'));
    await t.pumpAndSettle();
    final element = key('label-element-0-number');
    final paper = key('label-paper-0');
    final rect = t.getRect(paper);
    final g = await t.startGesture(t.getCenter(element));
    await g.moveBy(const Offset(0, -22));
    await t.pump();
    await g.moveTo(rect.center + const Offset(2, 2));
    await t.pump();
    expect(key('label-guide-x'), findsOneWidget);
    expect(key('label-guide-y'), findsOneWidget);
    expect(t.getCenter(element).dx, closeTo(rect.center.dx, 1));
    expect(t.getCenter(element).dy, closeTo(rect.center.dy, 1));
    await captureDesktopUi(t, 'label-studio-crosshair');
    await g.moveBy(const Offset(22, -19));
    await t.pump();
    expect(t.getCenter(element).dx, greaterThan(rect.center.dx + 10));
    await g.up();
    await t.pumpAndSettle();
    expect(key('label-guide-x'), findsNothing);
    expect(key('label-guide-y'), findsNothing);
    print('CENTER_SNAP=true; CROSSHAIR=true; MAGNET_RELEASE=true');
  });
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('studio width $width scale $scale layout and fixed footer',
          (t) async {
        await mountStudio(t,
            width: width, scale: scale, height: width == 800 ? 600 : 768);
        expect(key('label-studio-preview'), findsOneWidget);
        expect(key('label-studio-settings'), findsOneWidget);
        final panel = t.getRect(key('order-label-panel'));
        final preview = t.getRect(key('label-studio-preview'));
        final settings = t.getRect(key('label-studio-settings'));
        expect(panel.width, lessThanOrEqualTo(1120));
        final wide = panel.width - 40 >= 900 * scale;
        if (wide) {
          expect(settings.left, greaterThanOrEqualTo(preview.right));
          expect(settings.width, lessThanOrEqualTo(400));
        } else {
          expect(settings.top, greaterThanOrEqualTo(preview.bottom));
        }
        expect(t.getRect(key('label-send')).bottom,
            lessThanOrEqualTo(t.view.physicalSize.height));
        expect(t.takeException(), isNull);
        print(
            'LAYOUT width=$width scale=$scale panel=${panel.size} preview=${preview.size} settings=${settings.size} sideBySide=$wide footerVisible=true');
        if (scale == 1 && [800.0, 1366.0].contains(width)) {
          await captureDesktopUi(t, 'label-studio-${width.toInt()}');
        }
      });
    }
  }
  testWidgets('dark studio remains paper white and state survives resize',
      (t) async {
    await mountStudio(t, width: 1920, dark: true);
    expect(key('label-studio-preview'), findsOneWidget);
    await t.enterText(key('label-groups'), '500');
    await t.tap(key('label-edit'));
    await t.pumpAndSettle();
    await captureDesktopUi(t, 'label-studio-1920-dark');
    for (final width in [880.0, 980.0, 800.0, 1440.0]) {
      t.view.physicalSize = Size(width, 768);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(key('label-groups')).controller!.text, '500');
      expect(
          t
              .widget<GestureDetector>(key('label-element-0-merchant'))
              .onPanUpdate,
          isNotNull);
      expect(t.takeException(), isNull);
    }
  });
  testWidgets(
      'transaction: month switch retains table and total during waiting',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final (batch, _) = await monthly.seed(db);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopMonthlyReport(
                database: db,
                initialMonth: DateTime(2026, 7),
                onOpenOrder: (_) {}))));
    await t.pumpAndSettle();
    final identity = key('monthly-identity-$batch');
    final before = t.getRect(identity);
    final originalTotal = t.widget<Text>(key('monthly-total')).data;
    final entered = Completer<void>(), release = Completer<void>();
    final blocker = db.transaction(() async {
      await db.customSelect('SELECT 1').get();
      entered.complete();
      await release.future;
    });
    await t.runAsync(() => entered.future);
    await t.tap(key('monthly-next'));
    await t.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(identity, findsOneWidget);
    expect(t.getRect(identity), before);
    expect(t.widget<Text>(key('monthly-total')).data, originalTotal);
    release.complete();
    await t.runAsync(() => blocker);
    await t.pumpAndSettle();
    expect(find.text('2026年 8月'), findsOneWidget);
    expect(find.text('本月无出库记录'), findsOneWidget);
    expect(t.takeException(), isNull);
    print(
        'MONTH_WAIT_TABLE_RETAINED=true; TOTAL_RETAINED=true; AUGUST_EMPTY=true');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await db.close();
  });
}
