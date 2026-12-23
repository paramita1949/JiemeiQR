import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'desktop_preferences.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';

/// Entry point for the order worker. Opening it never sends a print job.
Future<void> showDesktopOrderLabels(BuildContext context, OrderDetail detail) =>
    showDialog<void>(
        context: context,
        builder: (_) => DesktopOrderLabelsDialog(detail: detail));

class DesktopLabelOrder {
  const DesktopLabelOrder(
      {required this.id,
      required this.merchant,
      required this.waybill,
      required this.boxes,
      this.productCode});
  factory DesktopLabelOrder.fromDetail(OrderDetail detail,
          {String? productCode}) =>
      DesktopLabelOrder(
          id: detail.order.id,
          merchant: detail.order.merchantName,
          waybill: detail.order.waybillNo,
          productCode: productCode,
          boxes: detail.lines
              .where((line) =>
                  productCode == null || line.product.code == productCode)
              .fold(0, (sum, line) => sum + line.item.boxes));
  final int id;
  final String merchant, waybill;
  final String? productCode;
  final int boxes;
  int get totalGroups => (boxes + 1) ~/ 2;
  String get fingerprint => sha256
      .convert(utf8.encode(jsonEncode([
        id,
        merchant,
        waybill,
        boxes,
        if (productCode != null) productCode
      ])))
      .toString();
}

/// Normalized physical label rectangles, shared by preview and PDF.
class DesktopLabelLayout {
  DesktopLabelLayout(
      {required this.name,
      required Map<String, Rect> elements,
      this.footerGrouped = false,
      this.columnGapMm = 0})
      : elements = Map.unmodifiable(elements);
  final String name;
  final bool footerGrouped;
  final double columnGapMm;
  final Map<String, Rect> elements;
  static DesktopLabelLayout get defaults =>
      DesktopLabelLayout(name: '默认方案', footerGrouped: true, elements: const {
        'warehouse': Rect.fromLTWH(.04, .14, .92, .17),
        'merchant': Rect.fromLTWH(.04, .31, .92, .32),
        'brand': Rect.fromLTWH(.04, .64, .92, .14),
        'waybill': Rect.fromLTWH(.04, .64, .92, .14),
        'product': Rect.fromLTWH(.02, .78, .30, .12),
        'number': Rect.fromLTWH(.34, .78, .32, .12),
      });
  DesktopLabelLayout move(String id, Offset delta) {
    final old = elements[id]!;
    final next = Rect.fromLTWH(
        (old.left + delta.dx).clamp(.01, .99 - old.width),
        (old.top + delta.dy).clamp(.01, .99 - old.height),
        old.width,
        old.height);
    return DesktopLabelLayout(
        name: name,
        footerGrouped: footerGrouped,
        columnGapMm: columnGapMm,
        elements: {
          ...elements,
          id: next,
          if (footerGrouped && id == 'brand') 'waybill': next
        });
  }

  Map<String, Object> toJson() => {
        'name': name,
        'footerGrouped': footerGrouped,
        'columnGapMm': columnGapMm,
        'elements': {
          for (final e in elements.entries)
            e.key: [e.value.left, e.value.top, e.value.width, e.value.height]
        }
      };
  factory DesktopLabelLayout.fromJson(Map<String, dynamic> data) {
    final gap = (data['columnGapMm'] as num?)?.toDouble() ?? 0;
    if (!gap.isFinite || gap < 0 || gap > 10) {
      throw const FormatException('标签列间距无效');
    }
    final elements = Map<String, Rect>.of(defaults.elements);
    for (final e in (data['elements'] as Map<String, dynamic>).entries) {
      if (!elements.containsKey(e.key)) continue;
      final v = (e.value as List).cast<num>();
      if (v.length != 4 ||
          v.any((n) => !n.isFinite) ||
          v[0] < 0 ||
          v[1] < 0 ||
          v[2] <= 0 ||
          v[3] <= 0 ||
          v[0] + v[2] > 1 ||
          v[1] + v[3] > 1) {
        throw const FormatException('方案位置无效');
      }
      elements[e.key] = Rect.fromLTWH(
          v[0].toDouble(), v[1].toDouble(), v[2].toDouble(), v[3].toDouble());
    }
    return DesktopLabelLayout(
        name: data['name'] as String,
        elements: elements,
        columnGapMm: gap,
        footerGrouped: data['footerGrouped'] == true);
  }
}

/// Positions are order-box ordinals even when printed numbering is hidden.
/// No list of labels/pages is allocated; a group is addressed on demand.
class DesktopLabelBatch {
  DesktopLabelBatch(
      {required this.order,
      this.groups = 1,
      this.startNumber = 1,
      this.continuousNumbering = true,
      this.showProductCode = false,
      DesktopLabelLayout? layout,
      this.gapMm = 0})
      : layout = layout ?? DesktopLabelLayout.defaults {
    if (order.boxes <= 0 ||
        startNumber < 1 ||
        startNumber > order.boxes ||
        groups < 1 ||
        groups > (order.boxes - startNumber + 2) ~/ 2 ||
        !gapMm.isFinite ||
        gapMm < 0 ||
        gapMm > 10) {
      throw ArgumentError('请输入有效组数及起始编号，不超过所选范围的剩余箱数');
    }
  }
  final DesktopLabelLayout layout;
  final bool showProductCode;
  final DesktopLabelOrder order;
  final int groups, startNumber;
  final bool continuousNumbering;
  final double gapMm;
  int get labelCount => math.min(groups * 2, order.boxes - startNumber + 1);
  int get nextNumber => startNumber + labelCount;
  PdfPageFormat get pageFormat =>
      PdfPageFormat((80 + gapMm) * PdfPageFormat.mm, 30 * PdfPageFormat.mm,
          marginAll: 0);
  (int, int?) groupAt(int index) {
    if (index < 0 || index >= groups) throw RangeError.index(index, this);
    final left = startNumber + index * 2;
    return (left, left + 1 <= order.boxes ? left + 1 : null);
  }
}

/// pdf accepts SFNT, not Windows TTC. Extract the first YaHei face locally,
/// rebasing every table and calculating the standalone font checksum.
Future<Uint8List> loadDesktopLabelFont() async {
  final windows = Platform.environment['WINDIR'] ?? r'C:\Windows';
  final bytes = await File('$windows/Fonts/msyh.ttc').readAsBytes();
  final data = ByteData.sublistView(bytes);
  if (data.getUint32(0) != 0x74746366) return bytes;
  final face = data.getUint32(12);
  final tables = data.getUint16(face + 4);
  final headerSize = 12 + tables * 16;
  var length = headerSize;
  for (var i = 0; i < tables; i++) {
    length += (data.getUint32(face + 12 + i * 16 + 12) + 3) & ~3;
  }
  final font = Uint8List(length);
  final out = ByteData.sublistView(font);
  font.setRange(0, headerSize, bytes, face);
  var cursor = headerSize;
  int? head;
  for (var i = 0; i < tables; i++) {
    final record = 12 + i * 16;
    final offset = data.getUint32(face + record + 8);
    final size = data.getUint32(face + record + 12);
    font.setRange(cursor, cursor + size, bytes, offset);
    out.setUint32(record + 8, cursor);
    if (data.getUint32(face + record) == 0x68656164) head = cursor;
    cursor += (size + 3) & ~3;
  }
  if (head != null) {
    out.setUint32(head + 8, 0);
    var checksum = 0;
    for (var offset = 0; offset < font.length; offset += 4) {
      checksum = (checksum + out.getUint32(offset)) & 0xffffffff;
    }
    out.setUint32(head + 8, (0xb1b0afba - checksum) & 0xffffffff);
  }
  return font;
}

// Never clip names or waybills. Refuse an unreadable physical template instead.
void _validatePrintableText(DesktopLabelOrder order) {
  if (order.merchant.trim().isEmpty || order.waybill.trim().isEmpty) {
    throw StateError('订单缺少商家或运单号，请先补齐订单信息');
  }
  if (order.merchant.runes.length > 64 || order.waybill.runes.length > 40) {
    throw StateError('商家超过64字或运单号超过40字，40×30mm标签无法保证可读；请核对订单');
  }
}

Future<Uint8List> buildDesktopOrderLabelPdf(DesktopLabelBatch batch,
    {Uint8List? fontBytes,
    int? previewGroup,
    PdfPageFormat? printerFormat}) async {
  _validatePrintableText(batch.order);
  final geometry = printerFormat == null
      ? null
      : DesktopLabelPrintGeometry.forPrinter(batch, printerFormat);
  final font = pw.Font.ttf(
      ByteData.sublistView(fontBytes ?? await loadDesktopLabelFont()));
  final document = pw.Document(
      theme: pw.ThemeData.withFont(base: font, bold: font), compress: false);
  final metrics = font.getFont(pw.Context(document: document.document));
  List<String> wrap(String text, double size, double width) {
    final lines = <String>[];
    var line = '';
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      if (char == '\n') {
        lines.add(line);
        line = '';
        continue;
      }
      if (line.isNotEmpty &&
          metrics.stringMetrics('$line$char').advanceWidth * size > width) {
        lines.add(line);
        line = '';
      }
      line += char;
    }
    lines.add(line);
    return lines;
  }

  pw.Widget label(int? number) {
    const width = 40 * PdfPageFormat.mm, height = 30 * PdfPageFormat.mm;
    if (number == null) return pw.SizedBox(width: width);
    final texts = desktopLabelTexts(batch, number);
    return pw.SizedBox(
        width: width,
        height: height,
        child: pw.Stack(children: [
          for (final e in texts.entries
              .where((e) => !batch.layout.footerGrouped || e.key != 'waybill'))
            (() {
              final r = desktopLabelRect(batch, e.key);
              final w = r.width * width, h = r.height * height;
              if (batch.layout.footerGrouped && e.key == 'brand') {
                var size = 7.0;
                const gap = 2 * PdfPageFormat.mm;
                final text = e.value + batch.order.waybill;
                while (size >= 6 &&
                    metrics.stringMetrics(text).advanceWidth * size + gap >
                        w - .4) {
                  size -= .25;
                }
                if (size < 6) throw StateError('运单号过长，标签底部无法保证可读');
                return pw.Positioned(
                    left: r.left * width,
                    top: r.top * height,
                    child: pw.SizedBox(
                        width: w,
                        height: h,
                        child: pw.Center(
                            child: pw.Row(
                                mainAxisSize: pw.MainAxisSize.min,
                                children: [
                              pw.Text(e.value,
                                  style: pw.TextStyle(fontSize: size)),
                              pw.SizedBox(width: gap),
                              pw.Text(batch.order.waybill,
                                  style: pw.TextStyle(fontSize: size)),
                            ]))));
              }
              var size = e.key == 'merchant'
                  ? 11.0
                  : e.key == 'warehouse'
                      ? 9.0
                      : 7.0;
              List<String> lines = [];
              for (; size >= 6; size -= .25) {
                lines = wrap(e.value, size, w - .4);
                if (metrics.emptyLineHeight * size * lines.length <= h - .4) {
                  break;
                }
              }
              if (size < 6) throw StateError('标签内容过长，请调整方案或核对订单');
              return pw.Positioned(
                  left: r.left * width,
                  top: r.top * height,
                  child: pw.SizedBox(
                      width: w,
                      height: h,
                      child: pw.Center(
                          child: pw.Text(lines.join('\n'),
                              softWrap: false,
                              textAlign: pw.TextAlign.center,
                              style: pw.TextStyle(fontSize: size)))));
            })(),
        ]));
  }

  final first = previewGroup ?? 0;
  final end = previewGroup == null ? batch.groups : first + 1;
  for (var i = first; i < end; i++) {
    final pair = batch.groupAt(i);
    final row = pw.SizedBox(
        width: batch.pageFormat.width,
        height: batch.pageFormat.height,
        child: pw.Row(children: [
          label(pair.$1),
          pw.SizedBox(width: batch.gapMm * PdfPageFormat.mm),
          label(pair.$2)
        ]));
    document.addPage(pw.Page(
        pageFormat: printerFormat ?? batch.pageFormat,
        margin: pw.EdgeInsets.zero,
        build: (_) => geometry == null
            ? row
            : pw.Stack(children: [
                pw.Positioned(
                    left: geometry.left,
                    top: geometry.top,
                    child: geometry.quarterTurns == 0
                        ? row
                        : pw.Transform.rotateBox(
                            angle: -geometry.quarterTurns * math.pi / 2,
                            child: row))
              ])));
  }
  return document.save();
}

typedef DesktopLabelPrint = Future<bool> Function(
    Printer printer, Uint8List pdf, PdfPageFormat format);
typedef DesktopLabelPdfBuilder = Future<Uint8List> Function(
    DesktopLabelBatch batch, Uint8List font);
typedef DesktopLabelNativePrint = Future<bool> Function(
    Printer printer, LayoutCallback onLayout, PdfPageFormat hint);

/// A document's millimetres never stretch to fill a driver's paper size.
/// Driver dimensions are already oriented; only turn the row if needed to fit.
class DesktopLabelPrintGeometry {
  const DesktopLabelPrintGeometry(this.left, this.top, this.quarterTurns);
  final double left, top;
  final int quarterTurns;
  factory DesktopLabelPrintGeometry.forPrinter(
      DesktopLabelBatch batch, PdfPageFormat format) {
    final values = [
      format.width,
      format.height,
      format.marginLeft,
      format.marginRight,
      format.marginTop,
      format.marginBottom
    ];
    if (values.any((v) => !v.isFinite || v < 0) ||
        format.availableWidth <= 0 ||
        format.availableHeight <= 0) {
      throw StateError('打印机未返回有效纸张尺寸，请检查系统打印首选项');
    }
    final width = batch.pageFormat.width, height = batch.pageFormat.height;
    // Allow only floating point roundoff, never a printable-area shrink.
    const tolerance = .01;
    int turn;
    if (width <= format.availableWidth + tolerance &&
        height <= format.availableHeight + tolerance) {
      turn = 0;
    } else if (height <= format.availableWidth + tolerance &&
        width <= format.availableHeight + tolerance) {
      turn = 1;
    } else {
      throw StateError('驱动可打印区域不足以容纳双列40×30mm标签，未缩放或裁切；请核对纸张和方向');
    }
    final across = turn == 0 ? width : height;
    return DesktopLabelPrintGeometry(
        format.marginLeft + math.max(0, (format.availableWidth - across) / 2),
        format.marginTop,
        turn);
  }
}

/// All device operations are injectable. Tests supply callbacks, never printers.
class DesktopLabelServices {
  DesktopLabelServices(
      {Future<List<Printer>> Function()? listPrinters,
      DesktopLabelPrint? printPdf,
      DesktopLabelNativePrint? nativePrint,
      Future<Uint8List> Function()? fontLoader,
      DesktopLabelPdfBuilder? pdfBuilder,
      Future<int?> Function(DesktopLabelOrder)? readResume,
      Future<void> Function(DesktopLabelOrder, int)? saveResume,
      DesktopPreferenceStore? layoutStore})
      : listPrinters = listPrinters ?? Printing.listPrinters,
        _injectedPrint = printPdf,
        nativePrint = nativePrint ?? _directPrint,
        fontLoader = fontLoader ?? loadDesktopLabelFont,
        pdfBuilder = pdfBuilder ??
            ((batch, font) =>
                buildDesktopOrderLabelPdf(batch, fontBytes: font)),
        readResume = readResume ?? _readResume,
        saveResume = saveResume ?? _saveResume,
        layoutStore = layoutStore ?? FileDesktopPreferenceStore();
  final DesktopPreferenceStore layoutStore;
  final Future<List<Printer>> Function() listPrinters;
  final DesktopLabelPrint? _injectedPrint;
  final DesktopLabelNativePrint nativePrint;
  Future<bool> printBatch(
      Printer printer, DesktopLabelBatch batch, Uint8List font,
      {void Function(PdfPageFormat)? onFormat}) async {
    if (_injectedPrint != null) {
      return _injectedPrint(
          printer, await pdfBuilder(batch, font), batch.pageFormat);
    }
    // Generate after the driver returns its effective paper and margins.
    return nativePrint(printer, (format) {
      onFormat?.call(format);
      return buildDesktopOrderLabelPdf(batch,
          fontBytes: font, printerFormat: format);
    }, batch.pageFormat);
  }

  final Future<Uint8List> Function() fontLoader;
  final DesktopLabelPdfBuilder pdfBuilder;
  final Future<int?> Function(DesktopLabelOrder) readResume;
  final Future<void> Function(DesktopLabelOrder, int) saveResume;
  static Future<bool> _directPrint(Printer printer, LayoutCallback onLayout,
          PdfPageFormat format) async =>
      printer.url.isEmpty
          ? Printing.layoutPdf(
              onLayout: onLayout,
              format: format,
              name: '洁美双列订单标签',
              usePrinterSettings: true,
              dynamicLayout: true)
          : Printing.directPrintPdf(
              printer: printer,
              onLayout: onLayout,
              format: format,
              name: '洁美双列订单标签',
              usePrinterSettings: true,
              dynamicLayout: true);
  static Future<File> _resumeFile(DesktopLabelOrder order) async {
    final root = await getApplicationSupportDirectory();
    final dir = Directory('${root.path}/order_label_progress');
    await dir.create(recursive: true);
    return File(
        '${dir.path}/${order.id}${order.productCode == null ? "" : "-${order.productCode}"}.json');
  }

  static Future<int?> _readResume(DesktopLabelOrder order) async {
    final file = await _resumeFile(order);
    if (!await file.exists()) return null;
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    if (data['fingerprint'] != order.fingerprint) return null;
    return data['nextNumber'] as int?;
  }

  static Future<void> _saveResume(DesktopLabelOrder order, int next) async {
    final file = await _resumeFile(order);
    final pending = File('${file.path}.pending');
    await pending.writeAsString(
        jsonEncode({
          'fingerprint': order.fingerprint,
          'nextNumber': next,
          'submittedAt': DateTime.now().toIso8601String()
        }),
        flush: true);
    await pending.rename(file.path);
  }
}

class DesktopOrderLabelsDialog extends StatefulWidget {
  const DesktopOrderLabelsDialog(
      {super.key, required this.detail, this.services});
  final OrderDetail detail;
  final DesktopLabelServices? services;
  @override
  State<DesktopOrderLabelsDialog> createState() =>
      _DesktopOrderLabelsDialogState();
}

class _DesktopOrderLabelsDialogState extends State<DesktopOrderLabelsDialog> {
  DesktopLabelOrder get _order =>
      DesktopLabelOrder.fromDetail(widget.detail, productCode: _product);
  String? _product;
  bool _showProduct = false;
  DesktopLabelLayout _layout = DesktopLabelLayout.defaults;
  final _schemes = <DesktopLabelLayout>[];
  DesktopLabelBatch? _lastPreview;
  late final _services = widget.services ?? DesktopLabelServices();
  final _groups = TextEditingController(text: '1');
  final _start = TextEditingController(text: '1');
  List<Printer> _printers = [];
  Printer? _printer;
  bool _numbering = true, _busy = false, _loading = true, _editing = false;
  int _page = 0;
  String? _notice;
  Uint8List? _font;
  PdfPageFormat? _driverFormat;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? error;
    try {
      final next = await _services.readResume(_order);
      if (mounted && next != null && next >= 1 && next <= _order.boxes + 1) {
        _start.text = '$next';
        if (next > _order.boxes) error = '此订单已全部发送；重打请手动设置起始编号';
      }
    } catch (e) {
      error = '接续记录读取失败，请核对起始编号：$e';
    }
    try {
      final text = await _services.layoutStore.read('order_label_layouts');
      if (text != null) {
        _schemes.addAll((jsonDecode(text) as List).map(
            (e) => DesktopLabelLayout.fromJson(e as Map<String, dynamic>)));
      }
    } catch (_) {
      error = '布局方案读取失败';
    }
    try {
      final printers = await _services.listPrinters();
      if (mounted) _printers = printers.where((p) => p.isAvailable).toList();
    } catch (e) {
      error = '${error == null ? '' : '$error；'}打印机读取失败：$e';
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _notice = error;
      });
    }
  }

  DesktopLabelBatch? get _batch {
    try {
      return DesktopLabelBatch(
          order: _order,
          groups: int.tryParse(_groups.text) ?? 0,
          startNumber: int.tryParse(_start.text) ?? 0,
          layout: _layout,
          gapMm: _layout.columnGapMm,
          showProductCode: _showProduct && _product != null,
          continuousNumbering: _numbering);
    } on ArgumentError {
      return null;
    }
  }

  void _changed() => setState(() {
        _page = 0;
      });
  Future<void> _selectProduct(String value) async {
    setState(() {
      _product = value.isEmpty ? null : value;
      _start.text = '1';
      _groups.text = '1';
      _page = 0;
      _lastPreview = null;
      _notice = null;
      _loading = true;
    });
    try {
      final next = await _services.readResume(_order);
      if (mounted && next != null && next >= 1 && next <= _order.boxes + 1) {
        _start.text = '$next';
      }
    } catch (_) {
      if (mounted) _notice = '接续记录读取失败';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveScheme({bool asNew = false}) async {
    setState(() => _busy = true);
    final name = asNew || _layout.name == '默认方案'
        ? '方案${_schemes.length + 1}'
        : _layout.name;
    final saved = DesktopLabelLayout(
        name: name,
        elements: _layout.elements,
        columnGapMm: _layout.columnGapMm,
        footerGrouped: _layout.footerGrouped);
    final schemes = List<DesktopLabelLayout>.of(_schemes);
    final i = schemes.indexWhere((e) => e.name == name);
    if (i < 0) {
      schemes.add(saved);
    } else {
      schemes[i] = saved;
    }
    try {
      await _services.layoutStore.write('order_label_layouts',
          jsonEncode(schemes.map((e) => e.toJson()).toList()));
      if (mounted) {
        setState(() {
          _schemes
            ..clear()
            ..addAll(schemes);
          _layout = saved;
          _notice = '方案已保存';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _notice = '方案保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List> _fontBytes() async =>
      _font ??= await _services.fontLoader();
  Future<void> _send(DesktopLabelBatch batch) async {
    final printer = _printer;
    if (printer == null || _busy || _loading) return;
    setState(() => _busy = true);
    try {
      final font = await _fontBytes();
      if (!mounted) return;
      final ok =
          await _services.printBatch(printer, batch, font, onFormat: (format) {
        if (mounted) setState(() => _driverFormat = format);
      });
      if (!ok) throw StateError('打印未成功返回，参数已保留，请核对队列后重试');
      // Advance once, only after true. Persistence failure must not suggest
      // retrying an already submitted job (which would duplicate labels).
      var message = '已发送${batch.groups}组，接续编号 ${batch.nextNumber}；请核对实际出纸';
      try {
        await _services.saveResume(batch.order, batch.nextNumber);
      } catch (e) {
        message += '；接续保存失败，请记下编号：$e';
      }
      if (mounted) {
        setState(() {
          _start.text = '${batch.nextNumber}';
          final remaining = (_order.boxes - batch.nextNumber + 2) ~/ 2;
          _groups.text = '${math.max(1, math.min(batch.groups, remaining))}';
          _page = 0;
          _notice = message;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _notice = '发送失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _groups.dispose();
    _start.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final batch = _batch;
    final ready = batch != null && !_busy && !_loading;
    if (batch != null) _lastPreview = batch;
    final preview = batch ?? _lastPreview;
    final colors = Theme.of(context).colorScheme;
    final products =
        widget.detail.lines.map((l) => l.product.code).toSet().toList()..sort();
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final enabled = !_busy && !_loading;
    Widget field(TextEditingController controller, String key, String title) =>
        TextField(
            key: ValueKey(key),
            controller: controller,
            enabled: enabled,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: title),
            onChanged: (_) => _changed());
    Widget section(IconData icon, String title, List<Widget> children) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 18, color: colors.primary),
            const SizedBox(width: 8),
            Expanded(
                child:
                    Text(title, style: Theme.of(context).textTheme.titleSmall)),
            if (title == '打印范围')
              IconButton(
                  tooltip: '关闭',
                  onPressed:
                      _busy ? null : () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.close, size: 18))
          ]),
          const SizedBox(height: 14),
          ...children
        ]);
    final settings = Container(
        key: const ValueKey('label-studio-settings'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.outlineVariant)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          section(Icons.tune_rounded, '打印范围', [
            DropdownButtonFormField<String>(
                key: ValueKey('label-product-${_product ?? "all"}'),
                initialValue: _product ?? '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: '产品'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('全部')),
                  for (final p in products)
                    DropdownMenuItem(value: p, child: Text(p))
                ],
                onChanged: enabled ? (v) => _selectProduct(v ?? '') : null),
            const SizedBox(height: 16),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: field(_groups, 'label-groups', '本次组数')),
              const SizedBox(width: 12),
              Expanded(child: field(_start, 'label-start', '起始编号'))
            ]),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
                key: const ValueKey('label-numbering'),
                contentPadding: EdgeInsets.zero,
                title: const Text('数字编号'),
                value: _numbering,
                onChanged: enabled
                    ? (v) {
                        _numbering = v;
                        _changed();
                      }
                    : null),
            if (_product != null)
              SwitchListTile.adaptive(
                  key: const ValueKey('label-show-product'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('编号前显示产品码'),
                  value: _showProduct,
                  onChanged: enabled
                      ? (v) {
                          _showProduct = v;
                          _changed();
                        }
                      : null),
          ]),
          const Divider(height: 24),
          section(Icons.layers_outlined, '布局方案', [
            DropdownButtonFormField<String>(
                key: ValueKey('label-layout-${_layout.name}'),
                initialValue: _layout.name,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '当前方案'),
                items: [
                  const DropdownMenuItem(value: '默认方案', child: Text('默认方案')),
                  for (final scheme in _schemes)
                    DropdownMenuItem(
                        value: scheme.name, child: Text(scheme.name))
                ],
                onChanged: enabled
                    ? (name) => setState(() => _layout = name == '默认方案'
                        ? DesktopLabelLayout.defaults
                        : _schemes.firstWhere((e) => e.name == name))
                    : null),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              TextButton.icon(
                  key: const ValueKey('label-save-layout'),
                  onPressed: enabled ? _saveScheme : null,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('保存方案')),
              TextButton(
                  onPressed: enabled ? () => _saveScheme(asNew: true) : null,
                  child: const Text('另存方案'))
            ]),
          ]),
          const Divider(height: 24),
          section(Icons.print_outlined, '打印设备', [
            DropdownButtonFormField<Printer>(
                key: const ValueKey('label-printers'),
                initialValue: _printer,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '选择打印机'),
                items: [
                  const DropdownMenuItem(
                      value:
                          Printer(url: '', name: '系统打印对话框', isAvailable: true),
                      child: Text('系统打印对话框')),
                  for (final p in _printers)
                    DropdownMenuItem(
                        value: p,
                        child: Text(p.name, overflow: TextOverflow.ellipsis))
                ],
                onChanged: enabled
                    ? (p) => setState(() {
                          _printer = p;
                          _driverFormat = null;
                        })
                    : null),
            if (!_loading && _printers.isEmpty)
              TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() => _loading = true);
                          _load();
                        },
                  child: const Text('重新读取打印机')),
            if (batch != null)
              Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('标签 40 × 30mm · 2列\n纸张与方向使用系统打印首选项',
                      style: Theme.of(context).textTheme.bodySmall)),
            if (_driverFormat != null)
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                      '驱动返回 ${(_driverFormat!.width / PdfPageFormat.mm).toStringAsFixed(1)} × '
                      '${(_driverFormat!.height / PdfPageFormat.mm).toStringAsFixed(1)}mm',
                      style: Theme.of(context).textTheme.bodySmall)),
            ExpansionTile(
                key: const ValueKey('label-paper-calibration'),
                tilePadding: EdgeInsets.zero,
                title: Text('列间距 ${_layout.columnGapMm.toStringAsFixed(1)}mm',
                    style: Theme.of(context).textTheme.bodySmall),
                children: [
                  Slider(
                      key: const ValueKey('label-column-gap'),
                      value: _layout.columnGapMm,
                      min: 0,
                      max: 10,
                      divisions: 100,
                      label: '${_layout.columnGapMm.toStringAsFixed(1)}mm',
                      onChanged: enabled
                          ? (gap) => setState(() => _layout =
                              DesktopLabelLayout(
                                  name: _layout.name,
                                  elements: _layout.elements,
                                  footerGrouped: _layout.footerGrouped,
                                  columnGapMm: gap))
                          : null)
                ]),
          ]),
        ]));
    final canvas = Container(
        key: const ValueKey('label-studio-preview'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.outlineVariant)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Text(_editing ? '单张标签编辑' : '双列订单标签',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600)),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      key: const ValueKey('label-edit'),
                      tooltip: '编辑标签',
                      isSelected: _editing,
                      iconSize: 19,
                      onPressed: enabled && !_editing
                          ? () => setState(() => _editing = true)
                          : null,
                      icon: const Icon(Icons.edit_outlined)),
                  IconButton(
                      key: const ValueKey('label-lock'),
                      tooltip: '锁定标签',
                      isSelected: !_editing,
                      iconSize: 19,
                      onPressed: _editing
                          ? () => setState(() => _editing = false)
                          : null,
                      icon: Icon(_editing
                          ? Icons.lock_open_rounded
                          : Icons.lock_outline_rounded)),
                ])
              ]),
          Text(
              '箱数 ${_order.boxes} · 标签数 ${_order.boxes} · 总组数 ${_order.totalGroups}',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
              decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14)),
              child: preview == null
                  ? const SizedBox(
                      height: 180, child: Center(child: Text('暂无可预览标签')))
                  : DesktopLabelPreview(
                      batch: preview,
                      singleLabel: _editing,
                      group: math.min(_page, preview.groups - 1),
                      onMove: enabled && _editing
                          ? (id, delta) =>
                              setState(() => _layout = _layout.move(id, delta))
                          : null)),
          const SizedBox(height: 16),
          if (batch != null) ...[
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                  tooltip: '上一组',
                  onPressed: _page > 0 && enabled
                      ? () => setState(() => _page--)
                      : null,
                  icon: const Icon(Icons.chevron_left)),
              Flexible(child: Text('第 ${_page + 1} / ${batch.groups} 组')),
              IconButton(
                  key: const ValueKey('label-next-preview'),
                  tooltip: '下一组',
                  onPressed: _page + 1 < batch.groups && enabled
                      ? () => setState(() => _page++)
                      : null,
                  icon: const Icon(Icons.chevron_right))
            ]),
            const SizedBox(height: 8),
            Text(
                '本次 ${batch.groups}组 / ${batch.labelCount}张 · 接续编号 ${batch.nextNumber}',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant)),
          ] else
            const Text('请输入有效组数、起始编号，不超过剩余箱数。'),
        ]));
    return PopScope(
        canPop: !_busy,
        child: Dialog(
            insetPadding: const EdgeInsets.all(16),
            backgroundColor: colors.surface,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            child: ConstrainedBox(
                key: const ValueKey('order-label-panel'),
                constraints: BoxConstraints(
                    maxWidth: 1120, maxHeight: math.min(780, 650 * scale)),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      const Divider(height: 1),
                      Expanded(child: LayoutBuilder(builder: (context, bounds) {
                        final wide = bounds.maxWidth - 40 >= 900 * scale;
                        // Canvas drags must not compete with the workspace's
                        // vertical drag recognizer when settings overflow.
                        // Wheel, trackpad and scrollbar scrolling stay enabled.
                        return ScrollConfiguration(
                            behavior: _editing
                                ? ScrollConfiguration.of(context)
                                    .copyWith(dragDevices: const {})
                                : ScrollConfiguration.of(context),
                            child: SingleChildScrollView(
                                key: const ValueKey('label-studio-scroll'),
                                padding: const EdgeInsets.all(16),
                                child: wide
                                    ? Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                            Expanded(child: canvas),
                                            const SizedBox(width: 20),
                                            SizedBox(
                                                width:
                                                    math.min(400, 288 * scale),
                                                child: settings)
                                          ])
                                    : Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                            canvas,
                                            const SizedBox(height: 16),
                                            settings
                                          ])));
                      })),
                      if (_notice != null)
                        Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 24, vertical: 8),
                            child: SelectableText(_notice!,
                                style: Theme.of(context).textTheme.bodySmall)),
                      SizedBox(
                          height: 3,
                          child: _busy || _loading
                              ? const LinearProgressIndicator()
                              : const SizedBox.shrink()),
                      const Divider(height: 1),
                      Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 12),
                          child: Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                FilledButton(
                                    key: const ValueKey('label-send'),
                                    onPressed: ready && _printer != null
                                        ? () => _send(batch)
                                        : null,
                                    child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.print_outlined, size: 18),
                                          SizedBox(width: 8),
                                          Text('打印')
                                        ]))
                              ])),
                    ]))));
  }
}

Map<String, String> desktopLabelTexts(DesktopLabelBatch batch, int number) => {
      'warehouse': '浙江洁美花露水库',
      'merchant': batch.order.merchant,
      'brand': '宁波洁美',
      'waybill': batch.order.waybill,
      if (batch.showProductCode && batch.order.productCode != null)
        'product': batch.order.productCode!,
      if (batch.continuousNumbering) 'number': '$number',
    };
Rect desktopLabelRect(DesktopLabelBatch batch, String key) {
  final r = batch.layout.elements[key]!;
  return r;
}

/// Only the left paper edits the shared physical layout.
class DesktopLabelPreview extends StatefulWidget {
  const DesktopLabelPreview(
      {super.key,
      required this.batch,
      required this.group,
      this.onMove,
      this.singleLabel = false});
  final DesktopLabelBatch batch;
  final int group;
  final bool singleLabel;
  final void Function(String, Offset)? onMove;
  @override
  State<DesktopLabelPreview> createState() => _DesktopLabelPreviewState();
}

class _DesktopLabelPreviewState extends State<DesktopLabelPreview> {
  String? active;
  Offset? pointerStart;
  Rect? dragOrigin;
  double? guideX, guideY;
  @override
  void didUpdateWidget(DesktopLabelPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onMove == null ||
        oldWidget.group != widget.group ||
        oldWidget.batch.layout.name != widget.batch.layout.name) {
      active = null;
      pointerStart = null;
      dragOrigin = null;
      guideX = null;
      guideY = null;
    }
  }

  void finish() => setState(() {
        pointerStart = null;
        dragOrigin = null;
        guideX = null;
        guideY = null;
      });

  void move(String id, Offset raw, Size paper, {bool snap = true}) {
    if (widget.onMove == null) return;
    final current = desktopLabelRect(widget.batch, id);
    final origin = dragOrigin ?? current;
    var next = origin.shift(raw);
    next = Rect.fromLTWH(next.left.clamp(.01, .99 - next.width),
        next.top.clamp(.01, .99 - next.height), next.width, next.height);
    double? x, y;
    if (snap) {
      final xs = <double>[.01, .5, .99], ys = <double>[.01, .5, .99];
      for (final entry in desktopLabelTexts(
              widget.batch, widget.batch.groupAt(widget.group).$1)
          .entries) {
        if (entry.key == id) continue;
        final r = desktopLabelRect(widget.batch, entry.key);
        xs.addAll([r.left, r.center.dx, r.right]);
        ys.addAll([r.top, r.center.dy, r.bottom]);
      }
      (double, double?) axis(List<double> targets, List<double> anchors,
          double threshold, double low, double high) {
        var best = threshold;
        var correction = 0.0;
        double? guide;
        for (final target in targets) {
          for (final anchor in anchors) {
            final d = target - anchor;
            if (d.abs() <= best &&
                low + d >= .01 - 1e-9 &&
                high + d <= .99 + 1e-9) {
              best = d.abs();
              correction = d;
              guide = target;
            }
          }
        }
        return (correction, guide);
      }

      final dx = axis(xs, [next.left, next.center.dx, next.right],
          6 / paper.width, next.left, next.right);
      final dy = axis(ys, [next.top, next.center.dy, next.bottom],
          6 / paper.height, next.top, next.bottom);
      next = next.shift(Offset(dx.$1, dy.$1));
      x = dx.$2;
      y = dy.$2;
    }
    widget.onMove!(id, next.topLeft - current.topLeft);
    setState(() {
      active = id;
      guideX = x;
      guideY = y;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pair = widget.batch.groupAt(widget.group);
    final colors = Theme.of(context).colorScheme;
    Widget label(int? number, int side) =>
        Expanded(child: LayoutBuilder(builder: (context, bounds) {
          final width = bounds.maxWidth, height = width * .75;
          final editable = side == 0 && widget.onMove != null;
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                        widget.singleLabel
                            ? '40 × 30mm · 共用模板'
                            : side == 0
                                ? '左侧标签'
                                : '同步预览',
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center)),
                SizedBox(
                    key: ValueKey('label-paper-$side'),
                    height: height,
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(
                                color: editable
                                    ? colors.primary
                                    : colors.outlineVariant),
                            boxShadow: [
                              BoxShadow(
                                  color: Colors.black.withValues(alpha: .06),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4))
                            ]),
                        child: number == null
                            ? const Center(
                                child: Text('空白',
                                    style: TextStyle(color: Colors.black54)))
                            : DefaultTextStyle.merge(
                                style: const TextStyle(color: Colors.black),
                                child: Stack(
                                    clipBehavior: Clip.hardEdge,
                                    children: [
                                      for (final e in desktopLabelTexts(
                                              widget.batch, number)
                                          .entries
                                          .where((e) =>
                                              !widget
                                                  .batch.layout.footerGrouped ||
                                              e.key != 'waybill'))
                                        (() {
                                          final r = desktopLabelRect(
                                              widget.batch, e.key);
                                          return Positioned(
                                              left: r.left * width,
                                              top: r.top * height,
                                              width: r.width * width,
                                              height: r.height * height,
                                              child: Focus(
                                                  canRequestFocus: editable,
                                                  onKeyEvent: (node, event) {
                                                    if (!editable ||
                                                        event is! KeyDownEvent &&
                                                            event
                                                                is! KeyRepeatEvent) {
                                                      return KeyEventResult
                                                          .ignored;
                                                    }
                                                    final delta = switch (
                                                        event.logicalKey) {
                                                      LogicalKeyboardKey
                                                            .arrowLeft =>
                                                        const Offset(-1, 0),
                                                      LogicalKeyboardKey
                                                            .arrowRight =>
                                                        const Offset(1, 0),
                                                      LogicalKeyboardKey
                                                            .arrowUp =>
                                                        const Offset(0, -1),
                                                      LogicalKeyboardKey
                                                            .arrowDown =>
                                                        const Offset(0, 1),
                                                      _ => null
                                                    };
                                                    if (delta == null) {
                                                      return KeyEventResult
                                                          .ignored;
                                                    }
                                                    final step =
                                                        HardwareKeyboard
                                                                .instance
                                                                .isShiftPressed
                                                            ? 5
                                                            : 1;
                                                    move(
                                                        e.key,
                                                        Offset(
                                                            delta.dx *
                                                                step /
                                                                width,
                                                            delta.dy *
                                                                step /
                                                                height),
                                                        Size(width, height),
                                                        snap: false);
                                                    return KeyEventResult
                                                        .handled;
                                                  },
                                                  onFocusChange: (focused) {
                                                    if (focused) {
                                                      setState(
                                                          () => active = e.key);
                                                    }
                                                  },
                                                  child: Builder(
                                                      builder: (c) =>
                                                          MouseRegion(
                                                              cursor: editable
                                                                  ? SystemMouseCursors
                                                                      .move
                                                                  : SystemMouseCursors
                                                                      .basic,
                                                              child:
                                                                  GestureDetector(
                                                                      key: ValueKey(
                                                                          'label-element-$side-${e.key}'),
                                                                      behavior:
                                                                          HitTestBehavior
                                                                              .opaque,
                                                                      dragStartBehavior:
                                                                          DragStartBehavior
                                                                              .down,
                                                                      onTap: editable
                                                                          ? () => Focus.of(c)
                                                                              .requestFocus()
                                                                          : null,
                                                                      onPanStart:
                                                                          editable
                                                                              ? (d) {
                                                                                  pointerStart = d.globalPosition;
                                                                                  dragOrigin = r;
                                                                                  setState(() => active = e.key);
                                                                                }
                                                                              : null,
                                                                      onPanUpdate:
                                                                          editable
                                                                              ? (d) {
                                                                                  final delta = d.globalPosition - pointerStart!;
                                                                                  move(e.key, Offset(delta.dx / width, delta.dy / height), Size(width, height));
                                                                                }
                                                                              : null,
                                                                      onPanEnd: editable
                                                                          ? (_) =>
                                                                              finish()
                                                                          : null,
                                                                      onPanCancel: editable
                                                                          ? finish
                                                                          : null,
                                                                      child: DecoratedBox(
                                                                          decoration: BoxDecoration(border: editable && active == e.key ? Border.all(color: colors.primary) : null),
                                                                          child: LayoutBuilder(builder: (context, b) {
                                                                            var size = (e.key == 'merchant'
                                                                                    ? 11.0
                                                                                    : e.key == 'warehouse'
                                                                                        ? 9.0
                                                                                        : 7.0) *
                                                                                width /
                                                                                (40 * PdfPageFormat.mm);
                                                                            if (widget.batch.layout.footerGrouped &&
                                                                                e.key == 'brand') {
                                                                              final gap = width * .05;
                                                                              final style = DefaultTextStyle.of(context).style.copyWith(height: 1);
                                                                              final scaler = MediaQuery.textScalerOf(context);
                                                                              for (; size > 4; size -= .25) {
                                                                                final painter = TextPainter(text: TextSpan(text: e.value + widget.batch.order.waybill, style: style.copyWith(fontSize: size)), textDirection: TextDirection.ltr, textScaler: scaler)..layout();
                                                                                final fits = painter.width + gap <= b.maxWidth && painter.height <= b.maxHeight;
                                                                                painter.dispose();
                                                                                if (fits) break;
                                                                              }
                                                                              return Center(
                                                                                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                                                                                Text(e.value, style: style.copyWith(fontSize: size)),
                                                                                SizedBox(width: gap),
                                                                                Text(widget.batch.order.waybill, style: style.copyWith(fontSize: size))
                                                                              ]));
                                                                            }
                                                                            final scaler =
                                                                                MediaQuery.textScalerOf(context);
                                                                            final style =
                                                                                DefaultTextStyle.of(context).style.copyWith(height: 1, fontWeight: e.key == 'merchant' ? FontWeight.bold : FontWeight.normal);
                                                                            for (;
                                                                                size > 4;
                                                                                size -= .25) {
                                                                              final painter = TextPainter(text: TextSpan(text: e.value, style: style.copyWith(fontSize: size)), textDirection: TextDirection.ltr, textScaler: scaler)..layout(maxWidth: b.maxWidth);
                                                                              final fits = painter.height <= b.maxHeight;
                                                                              painter.dispose();
                                                                              if (fits) {
                                                                                break;
                                                                              }
                                                                            }
                                                                            return Center(child: Text(e.value, textAlign: TextAlign.center, style: style.copyWith(fontSize: size)));
                                                                          })))))));
                                        })(),
                                      if (editable && guideX != null)
                                        Positioned(
                                            left: guideX! * width,
                                            top: 0,
                                            bottom: 0,
                                            child: IgnorePointer(
                                                child: Container(
                                                    key: const ValueKey(
                                                        'label-guide-x'),
                                                    width: 1,
                                                    color: colors.primary))),
                                      if (editable && guideY != null)
                                        Positioned(
                                            top: guideY! * height,
                                            left: 0,
                                            right: 0,
                                            child: IgnorePointer(
                                                child: Container(
                                                    key: const ValueKey(
                                                        'label-guide-y'),
                                                    height: 1,
                                                    color: colors.primary))),
                                    ])))),
              ]);
        }));
    final row = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      label(pair.$1, 0),
      if (!widget.singleLabel) ...[const SizedBox(width: 16), label(pair.$2, 1)]
    ]);
    return widget.singleLabel
        ? Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400), child: row))
        : row;
  }
}
