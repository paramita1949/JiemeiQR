// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/desktop/desktop_base_editor.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_supplement_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_workspaces.dart';
import 'package:qrscan_windows/services/qr_parser.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

DesktopSupplementLabel label(
        {String serial = '0090468812',
        String date = '2029.9.7',
        String product = '72067',
        String batch = 'FCHBLEZ'}) =>
    DesktopSupplementLabel(
        productCode: product,
        actualBatch: batch,
        dateBatch: date,
        serial: serial);

void main() {
  late Uint8List testFont;
  setUpAll(() async {
    await loadCaptureFonts();
    testFont = await loadDesktopLabelFont();
  });
  for (final entry in {
    '2029.9.20': '20290920',
    '2029.9.7': '20290907',
    '2029.09.07': '20290907',
    '2029-9-7': '20290907',
    '2029/9/7': '20290907',
    '2029年9月7日': '20290907',
    ' 2029。9。7 ': '20290907',
    '20290907': '20290907',
    '2028.2.29': '20280229',
  }.entries) {
    test('date ${entry.key} becomes ${entry.value}', () {
      expect(desktopSupplementDate(entry.key), entry.value);
    });
  }
  for (final invalid in [
    '',
    '261218',
    '2029.2.29',
    '2029.2.30',
    '2029.0.7',
    '2029.13.1',
    '2029.9.0',
    '2029.9.32',
    'abc2029.9.7',
    '2029.9.7abc',
    '0000.1.1'
  ]) {
    test('invalid date $invalid is not guessed', () {
      expect(() => desktopSupplementDate(invalid), throwsFormatException);
    });
  }
  test('single code equals existing rule and image; only serial changes', () {
    final value = label();
    expect(value.content, '00720670090468812FCHBLEZ31');
    expect(value.productText, '0072067');
    expect(value.dateText, '20290907');
    final parsed = QrParser.parse(value.content)!;
    expect(parsed.serial, '0090468812');
    expect(parsed.batch, 'FCHBLEZ');
    expect(parsed.suffix, '31');
    expect(label(serial: '0000000000').content, '00720670000000000FCHBLEZ31');
    expect(QrParser.parse(label(serial: '9999999999').content)!.serial,
        '9999999999');
    expect(label(date: '2029.9.20').content, value.content);
    expect(label(product: '0072067').content, value.content);
    for (final serial in [
      '123',
      '01234567890',
      '00904688A2',
      '+090468812',
      '-090468812'
    ]) {
      expect(() => label(serial: serial), throwsFormatException);
    }
    expect(() => label(batch: 'SHORT'), throwsFormatException);
    expect(() => label(product: ''), throwsFormatException);
    print(
        'QR_CONTENT=${value.content}; DATE=${value.dateText}; PRODUCT=${value.productText}');
  });

  test('PDF is one 40x30mm label with renderable QR and four text fields',
      () async {
    final pdf = await buildDesktopSupplementLabelPdf(label());
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
    expect(DesktopSupplementLabel.pageFormat.width,
        closeTo(40 * PdfPageFormat.mm, .001));
    final directory = Platform.environment['QRSCAN_UI_CAPTURE_DIR'];
    if (directory != null) {
      await File('$directory/supplement-label.pdf').writeAsBytes(pdf);
    }
    print('SUPPLEMENT_PDF_BYTES=${pdf.length}');
  });

  test('shared print transport supports injected PDF and native driver',
      () async {
    var calls = 0;
    final services = DesktopLabelServices(printPdf: (p, bytes, format) async {
      calls++;
      expect(p.url, 'test');
      expect(bytes, [1, 2, 3]);
      return true;
    });
    expect(
        await services.printDocument(
            const Printer(url: 'test'),
            (_) async => Uint8List.fromList([1, 2, 3]),
            DesktopSupplementLabel.pageFormat),
        isTrue);
    final native = DesktopLabelServices(nativePrint: (p, callback, hint) async {
      calls++;
      expect(await callback(hint), [4]);
      return false;
    });
    expect(
        await native.printDocument(
            const Printer(url: 'test'),
            (_) async => Uint8List.fromList([4]),
            DesktopSupplementLabel.pageFormat),
        isFalse);
    expect(calls, 2);
    expect(
        () => native.printDocument(
            const Printer(url: 'bad', isAvailable: false),
            (_) async => Uint8List(0),
            DesktopSupplementLabel.pageFormat),
        throwsStateError);
  });

  Future<void> open(WidgetTester t, DesktopLabelServices services,
      {String date = '2029.9.7',
      double scale = 1,
      Size size = const Size(1024, 768)}) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        builder: (c, child) => MediaQuery(
            data:
                MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!),
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => showDesktopSupplementLabels(c,
                        productCode: '72067',
                        actualBatch: 'FCHBLEZ',
                        dateBatch: date,
                        services: services),
                    child: const Text('打开')))))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
  }

  DesktopLabelServices services(
          {DesktopLabelPrint? print,
          MemoryDesktopStore? store,
          Future<List<Printer>> Function()? printers,
          Future<void> Function(Printer)? properties}) =>
      DesktopLabelServices(
          fontLoader: () async => testFont,
          layoutStore: store ?? MemoryDesktopStore(),
          listPrinters: printers ??
              () async =>
                  [const Printer(url: 'test', name: '标签打印机', isDefault: true)],
          printPdf: print ?? (_, __, ___) async => true,
          printerProperties: properties);

  testWidgets(
      'open and preview never print; failed job preserves code, retry and next label',
      (t) async {
    var calls = 0;
    await open(t, services(print: (_, bytes, format) async {
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      return ++calls > 1;
    }));
    expect(calls, 0);
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
    expect(calls, 0);
    expect(
        t
            .widget<DesktopSupplementLabelPreview>(
                find.byType(DesktopSupplementLabelPreview))
            .label
            .content,
        label().content);
    expect(find.text('20290907'), findsNWidgets(2));
    await t.tap(find.byKey(const ValueKey('supplement-print')));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.textContaining('打印未完成'), findsOneWidget);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('supplement-serial')))
            .controller!
            .text,
        '0090468812');
    await t.tap(find.byKey(const ValueKey('supplement-print')));
    await t.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('已提交打印：0090468812'), findsOneWidget);
    await t.tap(find.text('下一张'));
    await t.pumpAndSettle();
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('72067 · FCHBLEZ'), findsOneWidget);
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468813');
    await t.pumpAndSettle();
    expect(
        t
            .widget<DesktopSupplementLabelPreview>(
                find.byType(DesktopSupplementLabelPreview))
            .label
            .content,
        label(serial: '0090468813').content);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    expect(find.byType(DesktopSupplementLabelsDialog), findsNothing);
  });

  testWidgets(
      'errors preserve input; short serial and invalid dates cannot print',
      (t) async {
    var calls = 0;
    await open(t, services(print: (_, __, ___) async {
      calls++;
      throw StateError('offline');
    }), date: '2029.9.20');
    await t.enterText(find.byKey(const ValueKey('supplement-serial')), '123');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('流水号需为10位数字'), findsOneWidget);
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
    expect(find.text('20290920'), findsNWidgets(2));
    await t.tap(find.byKey(const ValueKey('supplement-print')));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.textContaining('打印失败'), findsOneWidget);
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('supplement-serial')))
            .controller!
            .text,
        '0090468812');
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await open(t, services(), date: '2029.2.30');
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
    expect(find.textContaining('日期批号无效'), findsOneWidget);
    expect(
        t
            .widget<FilledButton>(
                find.byKey(const ValueKey('supplement-print')))
            .onPressed,
        isNull);
  });

  testWidgets('missing printers, refresh, properties and saved selection',
      (t) async {
    final store = MemoryDesktopStore();
    var connected = false, properties = 0;
    await open(
        t,
        services(
            store: store,
            printers: () async => connected
                ? [const Printer(url: 'test', name: '标签打印机', isDefault: true)]
                : [],
            properties: (_) async {
              properties++;
            }));
    expect(find.textContaining('未找到打印机'), findsOneWidget);
    connected = true;
    await t.tap(find.byTooltip('刷新打印机'));
    await t.pumpAndSettle();
    await t.tap(find.text('打印机属性'));
    await t.pumpAndSettle();
    expect(properties, 1);
    await t.tap(find.byType(DropdownButtonFormField<Printer>));
    await t.pumpAndSettle();
    await t.tap(find.text('标签打印机').last);
    await t.pumpAndSettle();
    expect(store.documents['order_label_printer'], contains('test'));
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    store.documents['order_label_printer'] = '{"url":"old","name":"原打印机"}';
    await open(t, services(store: store));
    expect(find.textContaining('已保存的打印机不可用'), findsOneWidget);
    expect(find.text('原打印机（不可用）'), findsOneWidget);
  });

  testWidgets('busy job blocks duplicate submission and closing', (t) async {
    final pending = Completer<bool>();
    var calls = 0;
    await open(t, services(print: (_, __, ___) {
      calls++;
      return pending.future;
    }));
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('supplement-print')));
    // Resolve font I/O and PDF work without settling the pending print.
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    expect(
        t
            .widget<FilledButton>(
                find.byKey(const ValueKey('supplement-print')))
            .onPressed,
        isNull);
    expect(
        t.widget<TextButton>(find.widgetWithText(TextButton, '关闭')).onPressed,
        isNull);
    pending.complete(true);
    await t.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets(
      'editor uses current unsaved fields; zero stock prints without business writes',
      (t) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final productId = await db.into(db.products).insert(
        ProductsCompanion.insert(
            code: '72067',
            name: '六神花露水195ML',
            boxesPerBoard: 40,
            piecesPerBox: 30));
    await db.into(db.batches).insert(BatchesCompanion.insert(
        productId: productId,
        actualBatch: 'FCHBLEZ',
        dateBatch: '2029.9.7',
        initialBoxes: 0,
        boxesPerBoard: 40));
    final entry = BaseInfoEntry(
        product: (await db.select(db.products).get()).single,
        batch: (await db.select(db.batches).get()).single,
        currentBoxes: 0);
    final task = DesktopTaskContext();
    var saves = 0, prints = 0;
    await t.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 560,
                    child: DesktopBaseEditor(
                        database: db,
                        task: task,
                        entry: entry,
                        labelServices: services(print: (_, __, ___) async {
                          prints++;
                          return true;
                        }),
                        onSaved: (_, __) {
                          saves++;
                        },
                        onCancel: () {})))))));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('base-dateBatch')), '2029.9.20');
    await captureDesktopUi(t, 'supplement-editor');
    await t.tap(find.byTooltip('补码打印'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
    expect(find.text('20290920'), findsNWidgets(2));
    await t.tap(find.byKey(const ValueKey('supplement-print')));
    await t.pumpAndSettle();
    expect(prints, 1);
    expect(saves, 0);
    expect((await db.select(db.batches).get()).single.dateBatch, '2029.9.7');
    expect((await db.select(db.batches).get()).single.initialBoxes, 0);
    expect(await db.select(db.orders).get(), isEmpty);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('base-dateBatch')))
            .controller!
            .text,
        '2029.9.20');
    expect(task.dirty, isTrue);
    print(
        'BUSINESS_WRITES=0; STOCK=0; STORED_DATE=2029.9.7; DRAFT_DATE=2029.9.20');
    await t.pumpWidget(const SizedBox());
  });

  for (final width in [800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('bounded dialog $width x $height scale $scale', (t) async {
          await open(t, services(), scale: scale, size: Size(width, height));
          await t.enterText(
              find.byKey(const ValueKey('supplement-serial')), '0090468812');
          await t.pumpAndSettle();
          final dialog =
              t.getRect(find.byKey(const ValueKey('supplement-panel')));
          expect(dialog.left, greaterThanOrEqualTo(0));
          expect(dialog.right, lessThanOrEqualTo(width));
          expect(dialog.top, greaterThanOrEqualTo(0));
          expect(dialog.bottom, lessThanOrEqualTo(height));
          expect(dialog.width, lessThanOrEqualTo(1120));
          final qr =
              t.getRect(find.byKey(const ValueKey('supplement-label-qr')));
          final serial =
              t.getRect(find.byKey(const ValueKey('supplement-label-serial')));
          expect(qr.bottom, lessThan(serial.top));
          expect(qr.width, closeTo(qr.height, .01));
          expect(t.takeException(), isNull);
          await t.ensureVisible(find.byKey(const ValueKey('supplement-print')));
          if (width == 1024 && height == 768 && scale == 1) {
            await captureDesktopUi(t, 'supplement-dialog');
          }
          print(
              'DIALOG=${dialog.width}x${dialog.height}; WINDOW=${width}x$height; SCALE=$scale');
        });
      }
    }
  }
}
