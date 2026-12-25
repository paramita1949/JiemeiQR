// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';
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
  Future<void> open(WidgetTester t, MemoryDesktopStore store) async {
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
                            printPdf: (_, __, ___) async => true)),
                    child: const Text('打开')))))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> name(WidgetTester t, String value) async {
    await t.enterText(
        find.byKey(const ValueKey('supplement-scheme-name')), value);
    await tap(t, find.byKey(const ValueKey('supplement-scheme-name-save')));
  }

  Future<void> choose(WidgetTester t, String value) async {
    await tap(
        t,
        find.descendant(
            of: find.byKey(const ValueKey('supplement-schemes')),
            matching: find.byType(DropdownButtonFormField<String>)));
    await tap(t, find.text(value).last);
  }

  Future<void> pageOffset(WidgetTester t, String value) async {
    await tap(t, find.byTooltip('标签属性'));
    await t.enterText(
        find.byKey(const ValueKey('supplement-page-rightHorizontalMm')), value);
    await t.pumpAndSettle();
    await tap(t, find.byKey(const ValueKey('supplement-page-save')));
  }

  Map<String, dynamic> stored(MemoryDesktopStore store) =>
      jsonDecode(store.documents[DesktopSupplementLayout.storeKey]!);
  DesktopSupplementLayout current(WidgetTester t) => t
      .widget<DesktopSupplementLabelPreview>(
          find.byType(DesktopSupplementLabelPreview).first)
      .layout!;
  testWidgets('supplement named layout schemes can be saved and switched',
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
    final schemes = find.byKey(const ValueKey('supplement-schemes'));
    print('NAMED_SCHEME_SELECTOR_COUNT=${schemes.evaluate().length}');
    expect(schemes, findsOneWidget);
    expect(find.text('另存方案'), findsOneWidget);
    expect(find.text('保存方案'), findsOneWidget);
    print('NAMED_SCHEME_SAVE_AND_SWITCH=true');
  });

  testWidgets('named schemes save full layout switch overwrite and reopen',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await tap(t, find.text('另存方案'));
    await name(t, '双列标准');
    expect(find.text('方案已保存：双列标准'), findsOneWidget);
    await pageOffset(t, '-1');
    // Auto-persist current layout must not overwrite the named saved template.
    expect((stored(store)['schemes']['双列标准']['page']['rightHorizontalMm']), 0);
    await tap(t, find.text('另存方案'));
    await name(t, '双列偏移');
    await choose(t, '双列标准');
    expect(current(t).page.rightHorizontalMm, 0);
    await choose(t, '双列偏移');
    expect(current(t).page.rightHorizontalMm, -1);
    await pageOffset(t, '-2');
    await tap(t, find.text('保存方案'));
    expect(stored(store)['schemes']['双列偏移']['page']['rightHorizontalMm'], -2);
    expect((stored(store)['schemes'] as Map).length, 2);
    await captureDesktopUi(t, 'supplement-schemes');
    await tap(t, find.text('关闭'));
    await open(t, store);
    expect(current(t).page.rightHorizontalMm, -2);
    expect(stored(store)['activeScheme'], '双列偏移');
    await choose(t, '双列标准');
    expect(current(t).page.rightHorizontalMm, 0);
    expect(
        store.documents.keys.where((k) => k.startsWith('order_label_layout')),
        isEmpty);
    print(
        'SCHEMES_SAVE_SWITCH_OVERWRITE_REOPEN=true; ORDER_LAYOUT_UNCHANGED=true');
  });

  testWidgets(
      'rename duplicate validation and deletion confirmation preserve input',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await tap(t, find.text('另存方案'));
    await name(t, '标准');
    await tap(t, find.text('另存方案'));
    await name(t, '标准');
    expect(find.text('方案名称须为1至40字，且不能重复'), findsOneWidget);
    await name(t, '加宽');
    await tap(t, find.byTooltip('方案管理'));
    await tap(t, find.text('重命名方案'));
    await name(t, '新名称');
    expect((stored(store)['schemes'] as Map).keys, containsAll(['标准', '新名称']));
    expect((stored(store)['schemes'] as Map).containsKey('加宽'), isFalse);
    await tap(t, find.byTooltip('方案管理'));
    await tap(t, find.text('删除排版方案'));
    await tap(t, find.text('取消'));
    expect((stored(store)['schemes'] as Map).containsKey('新名称'), isTrue);
    await tap(t, find.byTooltip('方案管理'));
    await tap(t, find.text('删除排版方案'));
    await tap(t, find.text('删除方案'));
    expect((stored(store)['schemes'] as Map).containsKey('新名称'), isFalse);
    expect(find.byType(DesktopSupplementLabelPreview), findsOneWidget);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('supplement-serial')))
            .controller!
            .text,
        '0090468812');
    print('SCHEME_RENAME_DELETE_CONFIRM_INPUT_PRESERVED=true');
  });

  testWidgets(
      'scheme save failure never reports success or loses original template',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await tap(t, find.text('另存方案'));
    await name(t, '标准');
    await pageOffset(t, '-1');
    final before = store.documents[DesktopSupplementLayout.storeKey];
    store.failWrite = true;
    await tap(t, find.text('保存方案'));
    expect(find.textContaining('方案保存失败'), findsOneWidget);
    expect(store.documents[DesktopSupplementLayout.storeKey], before);
    expect(current(t).page.rightHorizontalMm, -1);
    store.failWrite = false;
    await tap(t, find.text('保存方案'));
    expect(stored(store)['schemes']['标准']['page']['rightHorizontalMm'], -1);
    await tap(t, find.text('关闭'));
    await open(t, store);
    expect(current(t).page.rightHorizontalMm, -1);
    print('SCHEME_FAILED_WRITE_PRESERVED_RETRY=true');
  });

  testWidgets('first save requests name and name cancellation makes no write',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await tap(t, find.text('保存方案'));
    await tap(t, find.text('取消'));
    expect(store.documents[DesktopSupplementLayout.storeKey], isNull);
    await tap(t, find.text('保存方案'));
    await name(t, '第一次保存');
    expect((stored(store)['schemes'] as Map).length, 1);
  });

  testWidgets('saved scheme includes element geometry and font not QR content',
      (t) async {
    final store = MemoryDesktopStore();
    await open(t, store);
    await tap(t, find.byTooltip('编辑标签'));
    final qrWidth = find.byKey(const ValueKey('supplement-element-qr-width'));
    await t.ensureVisible(qrWidth);
    await t.enterText(qrWidth, '20');
    await t.pumpAndSettle();
    await tap(t, find.byKey(const ValueKey('supplement-label-serial')));
    final fontField =
        find.byKey(const ValueKey('supplement-element-serial-font'));
    await t.ensureVisible(fontField);
    await t.enterText(fontField, '6');
    await t.pumpAndSettle();
    await tap(t, find.text('另存方案'));
    await name(t, '紧凑标签');
    await tap(t, find.byTooltip('锁定标签'));
    await choose(t, '默认方案');
    expect(current(t).elements['qr']!.width, 22);
    await choose(t, '紧凑标签');
    expect(current(t).elements['qr']!.width, 20);
    expect(current(t).fontSize('serial'), 6);
    expect(store.documents[DesktopSupplementLayout.storeKey],
        isNot(contains('0090468812')));
    print('SAVED_SCHEME_GEOMETRY_FONT_NOT_BUSINESS_DATA=true');
  });
}
