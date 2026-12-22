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
      required this.boxes});
  factory DesktopLabelOrder.fromDetail(OrderDetail detail) => DesktopLabelOrder(
      id: detail.order.id,
      merchant: detail.order.merchantName,
      waybill: detail.order.waybillNo,
      boxes: detail.lines.fold(0, (sum, line) => sum + line.item.boxes));
  final int id;
  final String merchant, waybill;
  final int boxes;
  int get totalGroups => (boxes + 1) ~/ 2;
  String get fingerprint => sha256
      .convert(utf8.encode(jsonEncode([id, merchant, waybill, boxes])))
      .toString();
}

/// Positions are order-box ordinals even when printed numbering is hidden.
/// No list of labels/pages is allocated; a group is addressed on demand.
class DesktopLabelBatch {
  DesktopLabelBatch(
      {required this.order,
      this.groups = 1,
      this.startNumber = 1,
      this.continuousNumbering = true,
      this.gapMm = 0}) {
    if (order.boxes <= 0 ||
        startNumber < 1 ||
        startNumber > order.boxes ||
        groups < 1 ||
        groups > maxGroups ||
        groups > (order.boxes - startNumber + 2) ~/ 2 ||
        !gapMm.isFinite ||
        gapMm < 0 ||
        gapMm > 10) {
      throw ArgumentError('起始编号须在订单箱数内，本次1–100组且不超过剩余组数，间距0–10mm');
    }
  }
  static const maxGroups = 100;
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

  const contentWidth = 37 * PdfPageFormat.mm;
  final waybillLines = wrap(batch.order.waybill, 7, contentWidth - 32 - 3 - .2);
  final middleHeight = 27 * PdfPageFormat.mm -
      metrics.emptyLineHeight * 9 -
      math.max(metrics.emptyLineHeight * 8,
          metrics.emptyLineHeight * 7 * waybillLines.length) -
      (batch.continuousNumbering ? metrics.emptyLineHeight * 7 : 0) -
      2;
  double? merchantSize;
  List<String> merchantLines = [];
  for (final size in [11.0, 10.0, 9.0, 8.0]) {
    final lines = wrap(batch.order.merchant, size, contentWidth - .2);
    if (metrics.emptyLineHeight * size * lines.length <= middleHeight) {
      merchantSize = size;
      merchantLines = lines;
      break;
    }
  }
  if (merchantSize == null) {
    throw StateError('商家和运单号在40×30mm内无法完整可读，请核对订单；未生成或发送标签');
  }
  pw.Widget label(int? number) {
    const width = 40 * PdfPageFormat.mm;
    if (number == null) return pw.SizedBox(width: width);
    return pw.Container(
        width: width,
        height: 30 * PdfPageFormat.mm,
        padding: const pw.EdgeInsets.all(1.5 * PdfPageFormat.mm),
        child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Text('浙江洁美花露水库',
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 9)),
              pw.Expanded(
                  child: pw.Center(
                      child: pw.Text(merchantLines.join('\n'),
                          softWrap: false,
                          textAlign: pw.TextAlign.center,
                          style: pw.TextStyle(fontSize: merchantSize)))),
              pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
                pw.Text('宁波洁美', style: const pw.TextStyle(fontSize: 8)),
                pw.SizedBox(width: 3),
                pw.Expanded(
                    child: pw.Text(waybillLines.join('\n'),
                        softWrap: false,
                        textAlign: pw.TextAlign.right,
                        style: const pw.TextStyle(fontSize: 7))),
              ]),
              if (batch.continuousNumbering)
                pw.Text('$number',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(fontSize: 7)),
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
      Future<void> Function(Uint8List)? exportPdf})
      : listPrinters = listPrinters ?? Printing.listPrinters,
        printPdf = printPdf ?? _directPrint,
        fontLoader = fontLoader ?? loadDesktopLabelFont,
        pdfBuilder = pdfBuilder ??
            ((batch, font) =>
                buildDesktopOrderLabelPdf(batch, fontBytes: font)),
        readResume = readResume ?? _readResume,
        saveResume = saveResume ?? _saveResume,
        exportPdf = exportPdf ?? _exportPdf;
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
    return File('${dir.path}/${order.id}.json');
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
  late final _order = DesktopLabelOrder.fromDetail(widget.detail);
  late final _services = widget.services ?? DesktopLabelServices();
  final _groups = TextEditingController(text: '1');
  final _start = TextEditingController(text: '1');
  final _gap = TextEditingController(text: '0');
  List<Printer> _printers = [];
  Printer? _printer;
  bool _numbering = true, _confirmed = false, _busy = false, _loading = true;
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
          gapMm: double.tryParse(_gap.text) ?? double.nan,
          continuousNumbering: _numbering);
    } on ArgumentError {
      return null;
    }
  }

  void _changed() => setState(() {
        _confirmed = false;
        _page = 0;
      });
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
    if (!_confirmed || printer == null || _busy || _loading) return;
    setState(() => _busy = true);
    try {
      final yes = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (c) => AlertDialog(
                  title: const Text('再次确认发送'),
                  content: SingleChildScrollView(
                      child: Text(
                          '打印机：${printer.name}\n纸张：${80 + batch.gapMm} × 30mm\n'
                          '单标签：40 × 30mm，双列间距：${batch.gapMm}mm\n'
                          '本次：${batch.groups}组 / ${batch.labelCount}张\n'
                          '箱编号：${batch.startNumber}–${batch.nextNumber - 1}\n'
                          '连续编号：${batch.continuousNumbering ? '显示' : '不显示'}\n'
                          '请确认驱动纸张与走纸方向。成功返回仅代表打印接口接收，实际出纸仍需核对。')),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('取消发送')),
                    FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('确认发送到打印机'))
                  ]));
      if (yes != true || !mounted) return;
      final pdf = await _services.pdfBuilder(batch, await _fontBytes());
      if (!mounted) return;
      final ok = await _services.printPdf(printer, pdf, batch.pageFormat);
      if (!ok) throw StateError('打印未成功返回，参数已保留，请核对队列后重试');
      // Advance once, only after true. Persistence failure must not suggest
      // retrying an already submitted job (which would duplicate labels).
      var message = '已发送${batch.groups}组，接续编号 ${batch.nextNumber}；请核对实际出纸';
      try {
        await _services.saveResume(_order, batch.nextNumber);
      } catch (e) {
        message += '；接续保存失败，请记下编号：$e';
      }
      if (mounted) {
        setState(() {
          _start.text = '${batch.nextNumber}';
          final remaining = (_order.boxes - batch.nextNumber + 2) ~/ 2;
          _groups.text = '${math.max(1, math.min(batch.groups, remaining))}';
          _confirmed = false;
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
    _gap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final batch = _batch;
    final ready = batch != null && !_busy && !_loading;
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
                          Text(
                              '箱数 ${_order.boxes} · 标签数 ${_order.boxes} · 总组数 ${_order.totalGroups}'),
                          const SizedBox(height: 12),
                          Wrap(spacing: 12, runSpacing: 12, children: [
                            field(_groups, 'label-groups', '本次组数（1–100）'),
                            field(_start, 'label-start', '起始编号（箱）'),
                            field(_gap, 'label-gap', '双列间距 mm'),
                          ]),
                          SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('底部连续编号'),
                              value: _numbering,
                              onChanged: _busy
                                  ? null
                                  : (v) {
                                      _numbering = v;
                                      _changed();
                                    }),
                          if (batch == null)
                            const Text('请输入有效参数；不能超过剩余组数或每批100组。'),
                          if (batch != null) ...[
                            DesktopLabelPreview(
                                batch: batch,
                                group: math.min(_page, batch.groups - 1)),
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
                              decoration: const InputDecoration(
                                  labelText: '选择打印机（不会自动发送）'),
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
                                        _confirmed = false;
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
                          OutlinedButton(
                              key: const ValueKey('label-confirm-settings'),
                              onPressed: ready && _printer != null
                                  ? () => setState(() => _confirmed = true)
                                  : null,
                              child: Text(_confirmed
                                  ? '已确认打印机、纸张、间距和本次组数'
                                  : '确认打印机、纸张、间距和本次组数')),
                          const Text('设备及走纸尚需实机验收。先少量试打，核对驱动纸张和出纸后再续打。'),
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
                                    child: const Text('预览当前组PDF')),
                                OutlinedButton(
                                    key: const ValueKey('label-export'),
                                    onPressed:
                                        ready ? () => _export(batch) : null,
                                    child: const Text('导出本次PDF')),
                                FilledButton(
                                    key: const ValueKey('label-send'),
                                    onPressed:
                                        ready && _confirmed && _printer != null
                                            ? () => _send(batch)
                                            : null,
                                    child: const Text('发送前再次确认')),
                              ]),
                        ])))));
  }
}

/// One group only, retaining normal text scaling and complete Chinese names.
class DesktopLabelPreview extends StatelessWidget {
  const DesktopLabelPreview(
      {super.key, required this.batch, required this.group});
  final DesktopLabelBatch batch;
  final int group;
  @override
  Widget build(BuildContext context) {
    final pair = batch.groupAt(group);
    Widget label(int? number) => Expanded(
        child: number == null
            ? const SizedBox.shrink()
            : Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    border: Border.all(color: Theme.of(context).dividerColor)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('浙江洁美花露水库', textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Text(batch.order.merchant,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    const Flexible(child: Text('宁波洁美')),
                    const SizedBox(width: 6),
                    Expanded(
                        child: Text(batch.order.waybill,
                            textAlign: TextAlign.right)),
                  ]),
                  if (batch.continuousNumbering) Text('$number'),
                ])));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('内容预览（非屏幕实物尺寸；PDF为40×30mm）'),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        label(pair.$1),
        SizedBox(width: 8 + batch.gapMm),
        label(pair.$2)
      ]),
    ]);
  }
}
