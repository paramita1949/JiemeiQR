// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_supplement_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_supplement_layout.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  late Uint8List font;
  setUpAll(() async {
    await loadCaptureFonts();
    font = await loadDesktopLabelFont();
  });
  Future<void> open(WidgetTester t, MemoryDesktopStore store,
      {DesktopLabelPrint? print}) async {
    await t.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => showDesktopSupplementLabels(c,
                        productCode: '72067',
                        actualBatch: 'FCHBLEZ',
                        dateBatch: '2029.9.7',
                        services: DesktopLabelServices(
                            layoutStore: store,
                            fontLoader: () async => font,
                            listPrinters: () async => [
                                  const Printer(
                                      url: 'test',
                                      name: '标签打印机',
                                      isDefault: true)
                                ],
                            printPdf: print ?? (_, __, ___) async => true)),
                    child: const Text('打开')))))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
  }

  DesktopSupplementLayout current(WidgetTester t) => t
      .widget<DesktopSupplementLabelPreview>(
          find.byType(DesktopSupplementLabelPreview).first)
      .layout!;

  testWidgets('supplement paired preview and layout editing are available',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => showDesktopSupplementLabels(c,
                        productCode: '72067',
                        actualBatch: 'FCHBLEZ',
                        dateBatch: '2029.9.7',
                        services: DesktopLabelServices(
                            layoutStore: MemoryDesktopStore(),
                            listPrinters: () async => [])),
                    child: const Text('打开'))))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
    print('PAIRED_QR_COUNT=${find.byType(QrImageView).evaluate().length}');
    expect(find.byType(QrImageView), findsNWidgets(2));
    expect(find.byTooltip('标签属性'), findsOneWidget);
    expect(find.byTooltip('编辑标签'), findsOneWidget);
    print('PAIRED_PREVIEW_PROPERTIES_EDIT=true');
  });

  test(
      'layout is parseable; move resize keep QR square and bound; invalid data rejected',
      () {
    final layout = DesktopSupplementLayout();
    layout.validate();
    expect(layout.format.width, closeTo(80 * PdfPageFormat.mm, .001));
    final moved = layout
        .move('qr', const Offset(1, 1))
        .resize('qr', const Offset(-2, -2));
    expect(moved.elements['qr'], const Rect.fromLTWH(10, 1, 20, 20));
    expect(
        DesktopSupplementLayout.fromJson(jsonDecode(jsonEncode(moved.toJson())))
            .elements,
        moved.elements);
    expect(
        () => layout.copyWith(elements: {
              ...layout.elements,
              'qr': const Rect.fromLTWH(9, 0, 5, 5)
            }).validate(),
        throwsFormatException);
    expect(() => layout.copyWith(fonts: {'serial': 25}).validate(),
        throwsFormatException);
    final raw = layout.toJson();
    raw['elements'] = {
      'qr': [1, 2]
    };
    expect(() => DesktopSupplementLayout.fromJson(raw), throwsFormatException);
  });

  testWidgets('paired offsets save while paper dimensions remain internal',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store, print: (_, bytes, page) async {
      expect(bytes, isNotEmpty);
      expect(page.width, closeTo(80 * PdfPageFormat.mm, .01));
      expect(page.height, closeTo(30 * PdfPageFormat.mm, .01));
      return true;
    });
    await t.tap(find.byTooltip('标签属性'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('supplement-page-widthMm')), findsNothing);
    expect(
        find.byKey(const ValueKey('supplement-page-heightMm')), findsNothing);
    expect(find.byKey(const ValueKey('supplement-page-columnGapMm')),
        findsNothing);
    for (final e in {
      'leftHorizontalMm': '1',
      'leftVerticalMm': '1',
      'rightHorizontalMm': '-1',
      'rightVerticalMm': '2'
    }.entries) {
      final field = find.byKey(ValueKey('supplement-page-${e.key}'));
      await t.ensureVisible(field);
      await t.enterText(field, e.value);
      await t.pumpAndSettle();
    }
    await captureDesktopUi(t, 'supplement-properties');
    await t.tap(find.byKey(const ValueKey('supplement-page-save')));
    await t.pumpAndSettle();
    final layout = current(t);
    expect(layout.page.widthMm, 40);
    expect(layout.page.heightMm, 30);
    expect(layout.page.columnGapMm, 0);
    expect(layout.page.leftHorizontalMm, greaterThanOrEqualTo(-100));
    expect(layout.page.rightVerticalMm, greaterThanOrEqualTo(-100));
    final qr =
        t.getRect(find.byKey(const ValueKey('supplement-label-qr')).first);
    final right =
        t.getRect(find.byKey(const ValueKey('supplement-label-qr-1')).first);
    expect(right.top, greaterThanOrEqualTo(qr.top));
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await open(t, store);
    expect(current(t).page.widthMm, 40);
    expect(current(t).page.columnGapMm, 0);
    expect(store.documents['order_label_layout'], isNull);
    print('PAIRED_DEFAULT_PAPER=80x30mm; FOUR_OFFSETS; SETTINGS_REOPENED=true');
  });

  testWidgets('properties cancel and invalid input do not change active layout',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await t.tap(find.byTooltip('标签属性'));
    await t.pumpAndSettle();
    final horizontal =
        find.byKey(const ValueKey('supplement-page-leftHorizontalMm'));
    await t.enterText(horizontal, 'not-a-number');
    await t.pumpAndSettle();
    expect(
        t
            .widget<FilledButton>(
                find.byKey(const ValueKey('supplement-page-save')))
            .onPressed,
        isNull);
    expect(find.textContaining('请输入有效数字'), findsOneWidget);
    await t.enterText(horizontal, '0');
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(current(t).page.leftHorizontalMm, 0);
    expect(store.documents[DesktopSupplementLayout.storeKey], isNull);
  });

  testWidgets('printer offsets beyond paper save reopen and generate PDF',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await t.tap(find.byTooltip('标签属性'));
    await t.pumpAndSettle();
    for (final entry in {
      'leftHorizontalMm': '-5',
      'leftVerticalMm': '-3',
      'rightHorizontalMm': '5',
      'rightVerticalMm': '2',
    }.entries) {
      await t.enterText(
          find.byKey(ValueKey('supplement-page-${entry.key}')), entry.value);
      await t.pumpAndSettle();
    }
    expect(find.textContaining('标签偏移使内容超出页面'), findsNothing);
    await t.tap(find.byKey(const ValueKey('supplement-page-save')));
    await t.pumpAndSettle();
    final shifted = current(t);
    expect(shifted.page.leftHorizontalMm, -5);
    expect(shifted.page.leftVerticalMm, -3);
    expect(shifted.page.rightHorizontalMm, 5);
    expect(shifted.page.rightVerticalMm, 2);
    expect(shifted.rect('qr', 0).top, -3);
    expect(
        shifted.rect('batch', 1).right, greaterThan(shifted.page.sheetWidth));
    final bytes = await buildDesktopSupplementLabelPdf(
        DesktopSupplementLabel(
            productCode: '72067',
            actualBatch: 'FCHBLEZ',
            dateBatch: '2029.9.7',
            serial: '0090468812'),
        layout: shifted,
        fontBytes: font);
    expect(bytes.length, greaterThan(1000));
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await open(t, store);
    expect(current(t).toJson(), shifted.toJson());
    expect(t.takeException(), isNull);
    print(
        'OUTSIDE_PAPER_OFFSETS_SAVED_REOPENED=true; PDF_BYTES=${bytes.length}');
  });

  testWidgets(
      'single editor resizes drags and changes text font; paired preview reflects all',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await t.tap(find.byTooltip('编辑标签'));
    await t.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    final widthField =
        find.byKey(const ValueKey('supplement-element-qr-width'));
    await t.ensureVisible(widthField);
    await t.enterText(widthField, '20');
    await t.pumpAndSettle();
    expect(current(t).elements['qr']!.size, const Size(20, 20));
    final qr = find.byKey(const ValueKey('supplement-label-qr'));
    await t.ensureVisible(qr);
    final before = current(t).elements['qr']!;
    print(
        'DRAG_QR_RECT=${t.getRect(qr)}; HIT=${t.hitTestOnBinding(t.getCenter(qr)).path.map((e) => e.target.runtimeType)}');
    await captureDesktopUi(t, 'supplement-before-drag');
    final move =
        await t.startGesture(t.getCenter(qr), kind: PointerDeviceKind.mouse);
    await move.moveBy(const Offset(24, 0));
    await t.pump();
    await move.moveBy(const Offset(16, 0));
    await t.pump();
    // Use the desktop mouse and multiple events to exercise the actual drag callbacks.
    await move.moveBy(const Offset(16, 0));
    await t.pump();
    await move.up();
    await t.pumpAndSettle();
    expect(current(t).elements['qr']!.left, greaterThan(before.left));
    final handle = find.byKey(const ValueKey('supplement-resize-qr'));
    await t.ensureVisible(handle);
    final beforeResize = current(t).elements['qr']!.width;
    final resize = await t.startGesture(t.getCenter(handle),
        kind: PointerDeviceKind.mouse);
    await resize.moveBy(const Offset(-24, -24));
    await t.pump();
    await resize.moveBy(const Offset(-16, -16));
    await t.pump();
    await resize.moveBy(const Offset(-16, -16));
    await t.pump();
    await resize.up();
    await t.pumpAndSettle();
    print(
        'RESIZE_HANDLE=${t.getRect(handle)}; QR_BEFORE=$beforeResize; QR_AFTER=${current(t).elements['qr']}');
    expect(current(t).elements['qr']!.width, lessThan(beforeResize));
    expect(current(t).elements['qr']!.width, current(t).elements['qr']!.height);
    final serial = find.byKey(const ValueKey('supplement-label-serial'));
    await t.ensureVisible(serial);
    await t.tap(serial);
    await t.pumpAndSettle();
    final fontField =
        find.byKey(const ValueKey('supplement-element-serial-font'));
    await t.ensureVisible(fontField);
    await t.enterText(fontField, '6');
    await t.pumpAndSettle();
    expect(current(t).fontSize('serial'), 6);
    await captureDesktopUi(t, 'supplement-element-editor');
    await t.ensureVisible(find.byTooltip('锁定标签'));
    await t.tap(find.byTooltip('锁定标签'));
    await t.pumpAndSettle();
    expect(find.byType(QrImageView), findsNWidgets(2));
    expect(current(t).fontSize('serial'), 6);
    expect(
        t
            .widget<Text>(find.descendant(
                of: find.byKey(const ValueKey('supplement-label-serial')),
                matching: find.byType(Text)))
            .style!
            .fontSize,
        lessThan(15));
    await captureDesktopUi(t, 'supplement-paired-preview');
    expect(t.takeException(), isNull);
    print('ELEMENT_MOVE_RESIZE_FONT_PERSISTED=true');
  });

  testWidgets(
      'invalid stored template uses default and single-column mode is selectable',
      (t) async {
    final store = MemoryDesktopStore();
    store.documents[DesktopSupplementLayout.storeKey] = '{invalid';
    await open(t, store);
    expect(current(t).page.columns, 2);
    await t.tap(find.byTooltip('标签属性'));
    await t.pumpAndSettle();
    await t.tap(find.byType(DropdownButtonFormField<int>));
    await t.pumpAndSettle();
    await t.tap(find.text('单列').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('supplement-page-save')));
    await t.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(current(t).page.columns, 1);
  });

  test('PDF refuses text clipping instead of weakening content', () async {
    final label = DesktopSupplementLabel(
        productCode: '72067',
        actualBatch: 'FCHBLEZ',
        dateBatch: '2029.9.7',
        serial: '0090468812');
    final layout = DesktopSupplementLayout(fonts: {'serial': 24});
    expect(
        () => buildDesktopSupplementLabelPdf(label,
            fontBytes: font, layout: layout),
        throwsFormatException);
  });
}
