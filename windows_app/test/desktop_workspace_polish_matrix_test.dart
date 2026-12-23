import 'package:flutter/services.dart';
// ignore_for_file: avoid_print
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_scanner_manager.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_detail.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'desktop_ui_refinement_test.dart' as fixture;
import 'desktop_order_labels_test.dart' as labels;
import 'desktop_label_studio_test.dart' as studio;
import 'desktop_ui_capture.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('label drag, selected font wheel and workspace scroll coexist',
      (t) async {
    await studio.mountStudio(t, width: 1366, height: 600);
    final scrolling = t.state<ScrollableState>(find
        .descendant(
            of: find.byKey(const ValueKey('label-studio-scroll')),
            matching: find.byType(Scrollable))
        .first);
    expect(scrolling.position.maxScrollExtent, greaterThan(0));
    await t.tap(find.byKey(const ValueKey('label-edit')));
    await t.pumpAndSettle();
    final element = find.byKey(const ValueKey('label-element-0-merchant'));
    final before = t.getRect(element);
    await t.drag(element, const Offset(0, 25));
    await t.pumpAndSettle();
    expect(t.getRect(element).top, greaterThan(before.top));
    final preview = find.byType(DesktopLabelPreview);
    final fontBefore = t
        .widget<DesktopLabelPreview>(preview)
        .batch
        .layout
        .fontSize('merchant');
    final scrollBefore = scrolling.position.pixels;
    await t.sendEventToBinding(PointerScrollEvent(
        position: t.getCenter(element), scrollDelta: const Offset(0, 40)));
    await t.pumpAndSettle();
    expect(
        t
            .widget<DesktopLabelPreview>(preview)
            .batch
            .layout
            .fontSize('merchant'),
        fontBefore - 1);
    expect(scrolling.position.pixels, scrollBefore);
    // The workspace padding is outside the selected text's wheel handler.
    final workspace = find.byKey(const ValueKey('label-studio-scroll'));
    await t.sendEventToBinding(PointerScrollEvent(
        position: t.getTopLeft(workspace) + const Offset(4, 4),
        scrollDelta: const Offset(0, 40)));
    await t.pumpAndSettle();
    expect(scrolling.position.pixels, greaterThan(scrollBefore));
    expect(
        t
            .widget<DesktopLabelPreview>(preview)
            .batch
            .layout
            .fontSize('merchant'),
        fontBefore - 1);
    expect(t.takeException(), isNull);
    print('LABEL_OVERFLOW_DRAG=true; SELECTED_WHEEL_FONT=true; '
        'PADDING_WHEEL_SCROLL=true; NO_DOUBLE_HANDLING=true');
    await fixture.close(t);
  });
  for (final scale in [1.0, 1.25, 1.5]) {
    testWidgets('scanner inline editor at short window scale $scale',
        (t) async {
      fixture.viewport(t, 800, height: 600);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final dao = OrderDao(db);
      await dao.addScannerGunOption('仓库一号扫码枪');
      await t.pumpWidget(captureUi(MaterialApp(
          theme: desktopCaptureTheme,
          builder: (c, w) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: w!),
          home: Scaffold(
              body: DesktopScannerDropdown(
                  database: db, selected: '', onChanged: (_) {})))));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('desktop-scanner-menu')));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('管理扫码枪'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('新增扫码枪'));
      await t.pumpAndSettle();
      final input = find.byKey(const ValueKey('desktop-scanner-label'));
      await t.enterText(input, '仓库一号扫码枪');
      await t.ensureVisible(find.text('保存名称'));
      await t.tap(find.text('保存名称'));
      await t.pumpAndSettle();
      expect(find.text('名称为空、重复或不可使用'), findsOneWidget);
      expect(
          t
              .widget<EditableText>(find.descendant(
                  of: input, matching: find.byType(EditableText)))
              .controller
              .text,
          '仓库一号扫码枪');
      expect(find.byType(Dialog), findsNothing);
      expect(t.takeException(), isNull);
      if (scale == 1) await captureDesktopUi(t, 'polish-scanner-inline');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(input, findsNothing);
      print(
          'SCANNER_MATRIX scale=$scale inline=true duplicateBlocked=true close=true noOverflow=true');
      await fixture.close(t);
    });
  }
  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('workspace polish $width scale $scale', (t) async {
        fixture.viewport(t, width, height: 600);
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final (o, _) = await fixture.seed(db);
        final task = DesktopTaskContext();
        Widget app(Widget child) => captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, w) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: w!),
            home: Scaffold(body: child)));
        await t.pumpWidget(app(DesktopOrderDetail(
            database: db, orderId: o, task: task, onFinished: (_) {})));
        await t.pumpAndSettle();
        final edit = find.byTooltip('编辑订单');
        await t.ensureVisible(edit);
        await t.tap(edit);
        await t.pumpAndSettle();
        final layer = find.byKey(const ValueKey('desktop-order-editor-layer'));
        expect(t.getSize(layer).width, lessThanOrEqualTo(560));
        final field = find.byKey(const ValueKey('desktop-header-merchant'));
        await t.ensureVisible(field);
        await t.enterText(field, '保留草稿');
        t.view.physicalSize = Size(width + 40, 600);
        await t.pumpAndSettle();
        expect(t.widget<TextField>(field).controller!.text, '保留草稿');
        await t.ensureVisible(find.widgetWithText(TextButton, '取消'));
        await t.tap(find.widgetWithText(TextButton, '取消'));
        await t.pumpAndSettle();
        expect(layer, findsNothing);
        expect(t.takeException(), isNull);
        await t.pumpWidget(app(DesktopOrderLabelsDialog(
            detail: labels.fixture(5),
            services: DesktopLabelServices(
                layoutStore: MemoryDesktopStore(),
                listPrinters: () async => [],
                readResume: (_) async => null,
                fontLoader: () async => Uint8List(0)))));
        await t.pumpAndSettle();
        expect(t.getRect(find.byKey(const ValueKey('label-send'))).bottom,
            lessThanOrEqualTo(600));
        expect(find.text('预览 PDF'), findsNothing);
        expect(find.byTooltip('关闭'), findsOneWidget);
        expect(t.takeException(), isNull);
        print(
            'POLISH_MATRIX width=$width scale=$scale editorBounded560=true cancel=true draft=true labelFooter=true noOverflow=true');
        await fixture.close(t);
      });
    }
  }
}
