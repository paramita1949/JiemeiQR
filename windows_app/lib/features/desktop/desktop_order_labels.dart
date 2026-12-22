import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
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
  DesktopLabelLayout({required this.name, required Map<String, Rect> elements})
      : elements = Map.unmodifiable(elements);
  final String name;
  final Map<String, Rect> elements;
  static DesktopLabelLayout get defaults =>
      DesktopLabelLayout(name: '默认方案', elements: const {
        'warehouse': Rect.fromLTWH(.04, .04, .92, .17),
        'merchant': Rect.fromLTWH(.04, .24, .92, .40),
        'brand': Rect.fromLTWH(.10, .68, .28, .14),
        'waybill': Rect.fromLTWH(.40, .68, .50, .14),
        'product': Rect.fromLTWH(.02, .84, .30, .12),
        'number': Rect.fromLTWH(.34, .84, .32, .12),
      });
  DesktopLabelLayout move(String id, Offset delta) {
    final old = elements[id]!;
    final next = Rect.fromLTWH(
        (old.left + delta.dx).clamp(.01, .99 - old.width),
        (old.top + delta.dy).clamp(.01, .99 - old.height),
        old.width,
        old.height);
    return DesktopLabelLayout(name: name, elements: {...elements, id: next});
  }

  Map<String, Object> toJson() => {
        'name': name,
        'elements': {
          for (final e in elements.entries)
            e.key: [e.value.left, e.value.top, e.value.width, e.value.height]
        }
      };
  factory DesktopLabelLayout.fromJson(Map<String, dynamic> data) {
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
    return DesktopLabelLayout(name: data['name'] as String, elements: elements);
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
    {Uint8List? fontBytes, int? previewGroup}) async {
  _validatePrintableText(batch.order);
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
          for (final e in texts.entries)
            (() {
              final r = desktopLabelRect(batch, e.key);
              final w = r.width * width, h = r.height * height;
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
    document.addPage(pw.Page(
        pageFormat: batch.pageFormat,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Row(children: [
              label(pair.$1),
              pw.SizedBox(width: batch.gapMm * PdfPageFormat.mm),
              label(pair.$2)
            ])));
  }
  return document.save();
}

typedef DesktopLabelPrint = Future<bool> Function(
    Printer printer, Uint8List pdf, PdfPageFormat format);
typedef DesktopLabelPdfBuilder = Future<Uint8List> Function(
    DesktopLabelBatch batch, Uint8List font);

/// All device operations are injectable. Tests supply callbacks, never printers.
class DesktopLabelServices {
  DesktopLabelServices(
      {Future<List<Printer>> Function()? listPrinters,
      DesktopLabelPrint? printPdf,
      Future<Uint8List> Function()? fontLoader,
      DesktopLabelPdfBuilder? pdfBuilder,
      Future<int?> Function(DesktopLabelOrder)? readResume,
      Future<void> Function(DesktopLabelOrder, int)? saveResume,
      Future<void> Function(Uint8List)? exportPdf,
      DesktopPreferenceStore? layoutStore})
      : listPrinters = listPrinters ?? Printing.listPrinters,
        printPdf = printPdf ?? _directPrint,
        fontLoader = fontLoader ?? loadDesktopLabelFont,
        pdfBuilder = pdfBuilder ??
            ((batch, font) =>
                buildDesktopOrderLabelPdf(batch, fontBytes: font)),
        readResume = readResume ?? _readResume,
        saveResume = saveResume ?? _saveResume,
        exportPdf = exportPdf ?? _exportPdf,
        layoutStore = layoutStore ?? FileDesktopPreferenceStore();
  final DesktopPreferenceStore layoutStore;
  final Future<List<Printer>> Function() listPrinters;
  final DesktopLabelPrint printPdf;
  final Future<Uint8List> Function() fontLoader;
  final DesktopLabelPdfBuilder pdfBuilder;
  final Future<int?> Function(DesktopLabelOrder) readResume;
  final Future<void> Function(DesktopLabelOrder, int) saveResume;
  final Future<void> Function(Uint8List) exportPdf;
  static Future<bool> _directPrint(
          Printer printer, Uint8List pdf, PdfPageFormat format) async =>
      Printing.directPrintPdf(
          printer: printer,
          onLayout: (_) async => pdf,
          format: format,
          name: '洁美双列订单标签',
          dynamicLayout: false);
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

  static Future<void> _exportPdf(Uint8List pdf) async {
    final path = await FilePicker.platform.saveFile(
        dialogTitle: '保存双列标签PDF（仅本机）',
        fileName: '洁美订单标签.pdf',
        type: FileType.custom,
        allowedExtensions: ['pdf']);
    if (path != null) await File(path).writeAsBytes(pdf, flush: true);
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
  bool _numbering = true, _busy = false, _loading = true;
  int _page = 0;
  String? _notice;
  Uint8List? _font;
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
    final saved = DesktopLabelLayout(name: name, elements: _layout.elements);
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
  Future<void> _export(DesktopLabelBatch batch) async {
    setState(() => _busy = true);
    try {
      final pdf = await _services.pdfBuilder(batch, await _fontBytes());
      await _services.exportPdf(pdf);
    } catch (e) {
      if (mounted) setState(() => _notice = 'PDF导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _previewPdf(DesktopLabelBatch batch) async {
    setState(() => _busy = true);
    try {
      final pdf = await buildDesktopOrderLabelPdf(batch,
          fontBytes: await _fontBytes(), previewGroup: _page);
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (c) => Dialog(
              child: SizedBox(
                  width: 560,
                  height: 480,
                  child: Column(children: [
                    Expanded(
                        child: PdfPreview(
                            build: (_) async => pdf,
                            initialPageFormat: batch.pageFormat,
                            allowPrinting: false,
                            allowSharing: false,
                            canChangePageFormat: false,
                            canChangeOrientation: false,
                            canDebug: false)),
                    TextButton(
                        onPressed: () => Navigator.pop(c),
                        child: const Text('关闭PDF预览')),
                  ]))));
    } catch (e) {
      if (mounted) setState(() => _notice = 'PDF预览失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send(DesktopLabelBatch batch) async {
    final printer = _printer;
    if (printer == null || _busy || _loading) return;
    setState(() => _busy = true);
    try {
      final pdf = await _services.pdfBuilder(batch, await _fontBytes());
      if (!mounted) return;
      final ok = await _services.printPdf(printer, pdf, batch.pageFormat);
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
    final products =
        widget.detail.lines.map((l) => l.product.code).toSet().toList()..sort();
    final fieldWidth = math.min(MediaQuery.sizeOf(context).width - 72,
        MediaQuery.textScalerOf(context).scale(152));
    Widget field(TextEditingController controller, String key, String label) =>
        SizedBox(
            width: fieldWidth,
            child: TextField(
                key: ValueKey(key),
                controller: controller,
                enabled: !_busy && !_loading,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: label),
                onChanged: (_) => _changed()));
    return PopScope(
        canPop: !_busy,
        child: Dialog(
            insetPadding: const EdgeInsets.all(16),
            child: ConstrainedBox(
                key: const ValueKey('order-label-panel'),
                constraints: const BoxConstraints(maxWidth: 560),
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text('双列订单标签',
                              style: TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                              key: ValueKey(
                                  'label-product-${_product ?? "all"}'),
                              initialValue: _product ?? '',
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: '产品'),
                              items: [
                                const DropdownMenuItem(
                                    value: '', child: Text('全部')),
                                for (final p in products)
                                  DropdownMenuItem(value: p, child: Text(p))
                              ],
                              onChanged: _busy || _loading
                                  ? null
                                  : (v) => _selectProduct(v ?? '')),
                          const SizedBox(height: 8),
                          Text(
                              '箱数 ${_order.boxes} · 标签数 ${_order.boxes} · 总组数 ${_order.totalGroups}'),
                          const SizedBox(height: 12),
                          Wrap(spacing: 12, runSpacing: 12, children: [
                            field(_groups, 'label-groups', '本次组数'),
                            field(_start, 'label-start', '起始编号（箱）'),
                          ]),
                          SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              key: const ValueKey('label-numbering'),
                              title: const Text('数字编号'),
                              value: _numbering,
                              onChanged: _busy
                                  ? null
                                  : (v) {
                                      _numbering = v;
                                      _changed();
                                    }),
                          if (_product != null)
                            SwitchListTile(
                                key: const ValueKey('label-show-product'),
                                contentPadding: EdgeInsets.zero,
                                title: const Text('编号前显示产品码'),
                                value: _showProduct,
                                onChanged: _busy
                                    ? null
                                    : (v) {
                                        _showProduct = v;
                                        _changed();
                                      }),
                          DropdownButtonFormField<String>(
                              key: ValueKey('label-layout-${_layout.name}'),
                              initialValue: _layout.name,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: '布局方案'),
                              items: [
                                const DropdownMenuItem(
                                    value: '默认方案', child: Text('默认方案')),
                                for (final scheme in _schemes)
                                  DropdownMenuItem(
                                      value: scheme.name,
                                      child: Text(scheme.name))
                              ],
                              onChanged: _busy
                                  ? null
                                  : (name) => setState(() => _layout = name ==
                                          '默认方案'
                                      ? DesktopLabelLayout.defaults
                                      : _schemes
                                          .firstWhere((e) => e.name == name))),
                          Wrap(spacing: 8, children: [
                            TextButton(
                                key: const ValueKey('label-save-layout'),
                                onPressed: _busy ? null : _saveScheme,
                                child: const Text('保存方案')),
                            TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _saveScheme(asNew: true),
                                child: const Text('另存方案'))
                          ]),
                          if (batch == null)
                            const Text('请输入有效组数、起始编号，不超过剩余箱数。'),
                          if (preview != null)
                            DesktopLabelPreview(
                                batch: preview,
                                group: math.min(_page, preview.groups - 1),
                                onMove: _busy
                                    ? null
                                    : (id, delta) => setState(() =>
                                        _layout = _layout.move(id, delta))),
                          if (batch != null) ...[
                            Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  IconButton(
                                      tooltip: '上一组',
                                      onPressed: _page > 0 && !_busy
                                          ? () => setState(() => _page--)
                                          : null,
                                      icon: const Icon(Icons.chevron_left)),
                                  Text('第 ${_page + 1} / ${batch.groups} 组'),
                                  IconButton(
                                      key: const ValueKey('label-next-preview'),
                                      tooltip: '下一组',
                                      onPressed:
                                          _page + 1 < batch.groups && !_busy
                                              ? () => setState(() => _page++)
                                              : null,
                                      icon: const Icon(Icons.chevron_right)),
                                ]),
                            Text(
                                '本次 ${batch.groups}组 / ${batch.labelCount}张 · 接续编号 ${batch.nextNumber}'),
                          ],
                          const SizedBox(height: 12),
                          DropdownButtonFormField<Printer>(
                              key: const ValueKey('label-printers'),
                              initialValue: _printer,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: '选择打印机'),
                              items: [
                                for (final p in _printers)
                                  DropdownMenuItem(
                                      value: p,
                                      child: Text(p.name,
                                          overflow: TextOverflow.ellipsis))
                              ],
                              onChanged: _busy || _loading
                                  ? null
                                  : (p) => setState(() {
                                        _printer = p;
                                      })),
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
                            Text('纸张 ${80 + batch.gapMm} × 30mm；每张40 × 30mm'),
                          if (_notice != null)
                            Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: SelectableText(_notice!)),
                          if (_busy || _loading)
                            const LinearProgressIndicator(),
                          const SizedBox(height: 12),
                          Wrap(
                              alignment: WrapAlignment.end,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () =>
                                            Navigator.of(context).maybePop(),
                                    child: const Text('关闭')),
                                OutlinedButton(
                                    onPressed:
                                        ready ? () => _previewPdf(batch) : null,
                                    child: const Text('预览 PDF')),
                                OutlinedButton(
                                    key: const ValueKey('label-export'),
                                    onPressed:
                                        ready ? () => _export(batch) : null,
                                    child: const Text('导出 PDF')),
                                FilledButton(
                                    key: const ValueKey('label-send'),
                                    onPressed: ready && _printer != null
                                        ? () => _send(batch)
                                        : null,
                                    child: const Text('打印')),
                              ]),
                        ])))));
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

/// One editable group; no allocation of the full print batch for preview.
class DesktopLabelPreview extends StatelessWidget {
  const DesktopLabelPreview(
      {super.key, required this.batch, required this.group, this.onMove});
  final DesktopLabelBatch batch;
  final int group;
  final void Function(String, Offset)? onMove;
  @override
  Widget build(BuildContext context) {
    final pair = batch.groupAt(group);
    Widget label(int? number, int side) => Expanded(
        child: number == null
            ? const SizedBox.shrink()
            : LayoutBuilder(builder: (context, bounds) {
                final width = bounds.maxWidth, height = width * .75;
                return Container(
                    height: height,
                    decoration: BoxDecoration(
                        border:
                            Border.all(color: Theme.of(context).dividerColor)),
                    child: Stack(children: [
                      for (final e in desktopLabelTexts(batch, number).entries)
                        (() {
                          final r = desktopLabelRect(batch, e.key);
                          return Positioned(
                              left: r.left * width,
                              top: r.top * height,
                              width: r.width * width,
                              height: r.height * height,
                              child: MouseRegion(
                                  cursor: onMove == null
                                      ? SystemMouseCursors.basic
                                      : SystemMouseCursors.move,
                                  child: GestureDetector(
                                      key: ValueKey(
                                          'label-element-$side-${e.key}'),
                                      behavior: HitTestBehavior.opaque,
                                      onPanUpdate: onMove == null
                                          ? null
                                          : (d) => onMove!(
                                              e.key,
                                              Offset(d.delta.dx / width,
                                                  d.delta.dy / height)),
                                      child:
                                          LayoutBuilder(builder: (context, b) {
                                        var size = (e.key == 'merchant'
                                                ? 11.0
                                                : e.key == 'warehouse'
                                                    ? 9.0
                                                    : 7.0) *
                                            width /
                                            (40 * PdfPageFormat.mm);
                                        final scaler =
                                            MediaQuery.textScalerOf(context);
                                        for (; size > 4; size -= .25) {
                                          final painter = TextPainter(
                                              text: TextSpan(
                                                  text: e.value,
                                                  style: DefaultTextStyle.of(
                                                          context)
                                                      .style
                                                      .copyWith(
                                                          fontSize: size,
                                                          height: 1,
                                                          fontWeight: e.key ==
                                                                  'merchant'
                                                              ? FontWeight.bold
                                                              : FontWeight
                                                                  .normal)),
                                              textDirection: TextDirection.ltr,
                                              textScaler: scaler)
                                            ..layout(maxWidth: b.maxWidth);
                                          final fits =
                                              painter.height <= b.maxHeight;
                                          painter.dispose();
                                          if (fits) break;
                                        }
                                        return Center(
                                            child: Text(e.value,
                                                textAlign: TextAlign.center,
                                                style:
                                                    DefaultTextStyle.of(context)
                                                        .style
                                                        .copyWith(
                                                            fontSize: size,
                                                            height: 1,
                                                            fontWeight: e.key ==
                                                                    'merchant'
                                                                ? FontWeight
                                                                    .bold
                                                                : FontWeight
                                                                    .normal)));
                                      }))));
                        })()
                    ]));
              }));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('标签预览 · 拖动文字调整位置'),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        label(pair.$1, 0),
        const SizedBox(width: 8),
        label(pair.$2, 1)
      ])
    ]);
  }
}
