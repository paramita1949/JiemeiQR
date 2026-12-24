// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_scanner_manager.dart';
import 'desktop_ui_capture.dart';

Finder key(String value) => find.byKey(ValueKey(value));
Finder panel() => find.byKey(const ValueKey('desktop-scanner-panel'));

Future<void> mount(WidgetTester t, AppDatabase db, double scale,
    {String selected = '1号', ValueChanged<String>? onChanged}) async {
  await t.pumpWidget(captureUi(MaterialApp(
      theme: desktopCaptureTheme,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: Scaffold(
          body: Align(
              alignment: Alignment.topLeft,
              child: DesktopScannerDropdown(
                  database: db,
                  selected: selected,
                  onChanged: onChanged ?? (_) {}))))));
  await t.pumpAndSettle();
  await t.tap(key('desktop-scanner-menu'));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('scanner compact contract: sizes icons resize and draft',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    t.view.devicePixelRatio = 1;
    final dao = OrderDao(db);
    for (final value in ['1号', '3号', '4号']) {
      await dao.addScannerGunOption(value);
    }
    for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
      for (final height in [600.0, 768.0]) {
        for (final scale in [1.0, 1.25, 1.5]) {
          t.view.physicalSize = Size(width, height);
          await mount(t, db, scale);
          final rect = t.getRect(panel());
          print(
              'SCANNER window=$width x $height scale=$scale selection=${rect.width} rect=$rect');
          if (width == 800 && height == 600 && scale == 1) {
            await captureDesktopUi(t, 'scanner-selection');
          }
          expect(rect.width, inInclusiveRange(96, 152));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(width));
          expect(rect.bottom, lessThanOrEqualTo(height));
          expect(find.text('清除选择'), findsNothing);
          expect(find.text('管理扫码枪'), findsNothing);
          final clear = find.byTooltip('清除选择');
          final manage = find.byTooltip('管理扫码枪');
          expect(
              t.widget<IconButton>(find.byWidgetPredicate(
                  (w) => w is IconButton && w.tooltip == '清除选择')),
              isA<IconButton>());
          expect(
              t.widget<IconButton>(find.byWidgetPredicate(
                  (w) => w is IconButton && w.tooltip == '管理扫码枪')),
              isA<IconButton>());
          expect(t.getRect(clear).left, lessThan(t.getRect(manage).left));
          await t.tap(manage);
          await t.pumpAndSettle();
          final manageWidth = (rect.width + 80).clamp(176.0, double.infinity);
          expect(t.getSize(panel()).width, manageWidth);
          await t.tap(find.byTooltip('新增扫码枪'));
          await t.pumpAndSettle();
          await t.enterText(key('desktop-scanner-label'), '保留的草稿');
          t.view.physicalSize = Size(width == 800 ? 1920 : 800, height);
          await t.pumpAndSettle();
          // MenuAnchor closes on viewport changes; the dropdown keeps its draft.
          if (panel().evaluate().isEmpty) {
            await t.tap(key('desktop-scanner-menu'));
            await t.pumpAndSettle();
          }
          expect(
              t
                      .widget<TextFormField>(key('desktop-scanner-label'))
                      .controller
                      ?.text ??
                  t
                      .widget<EditableText>(find.descendant(
                          of: key('desktop-scanner-label'),
                          matching: find.byType(EditableText)))
                      .controller
                      .text,
              '保留的草稿');
          expect(t.getSize(panel()).width,
              (rect.width + 80).clamp(248.0, double.infinity));
          expect(t.takeException(), isNull);
          print('SCANNER manage=$manageWidth edit>=248 resizeDraft=preserved noOverflow=true');
          await t.tap(find.byTooltip('完成管理'));
          await t.pumpAndSettle();
          expect(t.getSize(panel()).width, inInclusiveRange(96, 152));
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(panel(), findsNothing);
          await t.pumpWidget(const SizedBox());
          await t.pumpAndSettle();
        }
      }
    }
  });
  testWidgets('scanner compact contract: long list full name and clear',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(800, 600);
    final dao = OrderDao(db);
    const name = '仓库东区出库复核专用扫码枪很长的完整中文名称';
    await dao.addScannerGunOption(name);
    for (var i = 0; i < 40; i++) {
      await dao.addScannerGunOption('扫码枪$i');
    }
    var selected = name;
    await mount(t, db, 1.5, selected: selected, onChanged: (v) => selected = v);
    expect(find.byTooltip(name), findsOneWidget);
    expect(
        t
            .widget<Text>(
                find.descendant(of: panel(), matching: find.text(name)))
            .overflow,
        TextOverflow.ellipsis);
    final scroll = t.state<ScrollableState>(
        find.descendant(of: panel(), matching: find.byType(Scrollable)));
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    await t.drag(
        find.descendant(
            of: panel(), matching: find.byType(SingleChildScrollView)),
        const Offset(0, -180));
    await t.pumpAndSettle();
    expect(scroll.position.pixels, greaterThan(0));
    expect(t.getRect(find.byTooltip('清除选择')).bottom, lessThanOrEqualTo(600));
    await t.tap(find.byTooltip('清除选择'));
    await t.pumpAndSettle();
    expect(selected, '');
    expect(panel(), findsNothing);
    expect(t.takeException(), isNull);
    print(
        'SCANNER longList=scrollable fullName=tooltip clear=empty menu=closed');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
