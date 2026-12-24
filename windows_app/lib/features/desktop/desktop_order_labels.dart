import 'dart:convert';
import 'dart:io';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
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

class DesktopLabelPage {
  const DesktopLabelPage(
      {this.name = '运单标签',
      this.widthMm = 40,
      this.heightMm = 30,
      this.columns = 2,
      this.rows = 1,
      this.columnGapMm = 0,
      this.rowGapMm = 0,
      this.leftMm = 0,
      this.rightMm = 0,
      this.topMm = 0,
      this.bottomMm = 0,
      this.leftHorizontalMm = 0,
      this.leftVerticalMm = 0,
      this.rightHorizontalMm = 0,
      this.rightVerticalMm = 0});
  final String name;
  final double widthMm,
      heightMm,
      columnGapMm,
      rowGapMm,
      leftMm,
      rightMm,
      topMm,
      bottomMm,
      leftHorizontalMm,
      leftVerticalMm,
      rightHorizontalMm,
      rightVerticalMm;
  Offset offsetForColumn(int column) => column.isEven
      ? Offset(leftHorizontalMm, leftVerticalMm)
      : Offset(rightHorizontalMm, rightVerticalMm);
  final int columns, rows;
  int get capacity => columns * rows;
  double get sheetWidth =>
      leftMm + rightMm + columns * widthMm + (columns - 1) * columnGapMm;
  double get sheetHeight =>
      topMm + bottomMm + rows * heightMm + (rows - 1) * rowGapMm;
  Map<String, Object> toJson() => {
        'name': name,
        'widthMm': widthMm,
        'heightMm': heightMm,
        'columns': columns,
        'rows': rows,
        'columnGapMm': columnGapMm,
        'rowGapMm': rowGapMm,
        'leftMm': leftMm,
        'rightMm': rightMm,
        'topMm': topMm,
        'bottomMm': bottomMm,
        'leftHorizontalMm': leftHorizontalMm,
        'leftVerticalMm': leftVerticalMm,
        'rightHorizontalMm': rightHorizontalMm,
        'rightVerticalMm': rightVerticalMm
      };
  factory DesktopLabelPage.fromJson(Map<String, dynamic> j) {
    double n(String key, double fallback) {
      final v = (j[key] as num?)?.toDouble() ?? fallback;
      if (!v.isFinite || v < 0 || v > 200) {
        throw const FormatException('页面尺寸无效');
      }
      return v;
    }

    double offset(String key) {
      final v = (j[key] as num?)?.toDouble() ?? 0;
      if (!v.isFinite || v.abs() > 100) {
        throw const FormatException('偏移必须是 -100 到 100 mm 之间的有限数字');
      }
      return v;
    }

    for (final key in ['columns', 'rows']) {
      final v = j[key];
      if (v is num && (v != v.toInt() || !v.isFinite)) {
        throw const FormatException('行列数必须为整数');
      }
    }
    final p = DesktopLabelPage(
        name: j['name'] as String? ?? '运单标签',
        widthMm: n('widthMm', 40),
        heightMm: n('heightMm', 30),
        columns: (j['columns'] as num?)?.toInt() ?? 2,
        rows: (j['rows'] as num?)?.toInt() ?? 1,
        columnGapMm: n('columnGapMm', 0),
        rowGapMm: n('rowGapMm', 0),
        leftMm: n('leftMm', 0),
        rightMm: n('rightMm', 0),
        topMm: n('topMm', 0),
        bottomMm: n('bottomMm', 0),
        leftHorizontalMm: offset('leftHorizontalMm'),
        leftVerticalMm: offset('leftVerticalMm'),
        rightHorizontalMm: offset('rightHorizontalMm'),
        rightVerticalMm: offset('rightVerticalMm'));
    if (p.widthMm < 10 ||
        p.heightMm < 10 ||
        p.columns < 1 ||
        p.columns > 10 ||
        p.rows < 1 ||
        p.rows > 10 ||
        p.sheetWidth > 1000 ||
        p.sheetHeight > 1000) {
      throw const FormatException('页面尺寸或行列数超出范围');
    }
    return p;
  }
}

/// Normalized physical label rectangles, shared by preview and PDF.
class DesktopLabelLayout {
  DesktopLabelLayout(
      {required this.name,
      required Map<String, Rect> elements,
      this.footerGrouped = false,
      this.columnGapMm = 0,
      this.page = const DesktopLabelPage(),
      this.fontSizes = const {},
      this.letterSpacings = const {},
      this.bold = const {},
      this.alignments = const {},
      this.textOverrides = const {}})
      : elements = Map.unmodifiable(elements);
  final String name;
  final DesktopLabelPage page;
  final Map<String, double> fontSizes, letterSpacings;
  final Map<String, bool> bold;
  final Map<String, String> alignments, textOverrides;
  double fontSize(String id) =>
      fontSizes[id] ??
      (id == 'merchant'
          ? 18
          : id == 'warehouse'
              ? 11
              : id == 'brand' || id == 'waybill'
                  ? 10
                  : id == 'number' || id == 'product'
                      ? 11
                      : 8);
  DesktopLabelLayout copyWith(
          {String? name,
          Map<String, Rect>? elements,
          DesktopLabelPage? page,
          Map<String, double>? fontSizes,
          Map<String, double>? letterSpacings,
          Map<String, bool>? bold,
          Map<String, String>? alignments,
          Map<String, String>? textOverrides}) =>
      DesktopLabelLayout(
          name: name ?? this.name,
          elements: elements ?? this.elements,
          footerGrouped: footerGrouped,
          columnGapMm: page?.columnGapMm ?? columnGapMm,
          page: page ?? this.page,
          fontSizes: fontSizes ?? this.fontSizes,
          letterSpacings: letterSpacings ?? this.letterSpacings,
          bold: bold ?? this.bold,
          alignments: alignments ?? this.alignments,
          textOverrides: textOverrides ?? this.textOverrides);
  final bool footerGrouped;
  final double columnGapMm;
  final Map<String, Rect> elements;
  static DesktopLabelLayout get defaults =>
      DesktopLabelLayout(name: '默认方案', footerGrouped: true, elements: const {
        'warehouse': Rect.fromLTWH(.04, .07, .92, .20),
        'merchant': Rect.fromLTWH(.04, .28, .92, .30),
        'brand': Rect.fromLTWH(.04, .59, .92, .17),
        'waybill': Rect.fromLTWH(.04, .59, .92, .17),
        'product': Rect.fromLTWH(.04, .77, .30, .19),
        'number': Rect.fromLTWH(.34, .77, .32, .19),
      });
  DesktopLabelLayout move(String id, Offset delta) {
    final old = elements[id]!;
    final next = Rect.fromLTWH(
        (old.left + delta.dx).clamp(.01, .99 - old.width),
        (old.top + delta.dy).clamp(.01, .99 - old.height),
        old.width,
        old.height);
    return copyWith(elements: {
      ...elements,
      id: next,
      if (footerGrouped && id == 'brand') 'waybill': next
    });
  }

  Map<String, Object> toJson() => {
        'name': name,
        'footerGrouped': footerGrouped,
        'columnGapMm': columnGapMm,
        'page': page.toJson(),
        'fontSizes': fontSizes,
        'letterSpacings': letterSpacings,
        'bold': bold,
        'alignments': alignments,
        'textOverrides': textOverrides,
        'elements': {
          for (final e in elements.entries)
            e.key: [e.value.left, e.value.top, e.value.width, e.value.height]
        }
      };
  static Map<String, double> _numbers(Object? raw, double min, double max) => {
        for (final e in (raw as Map? ?? {}).entries)
          e.key as String: (e.value as num).toDouble().clamp(min, max)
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
    // Upgrade only the unchanged old default geometry, never a custom scheme.
    if (data['name'] == '默认方案' &&
        elements['merchant'] == const Rect.fromLTWH(.04, .28, .92, .34) &&
        elements['brand'] == const Rect.fromLTWH(.04, .65, .92, .17) &&
        elements['waybill'] == const Rect.fromLTWH(.04, .65, .92, .17) &&
        elements['product'] == const Rect.fromLTWH(.04, .84, .30, .12) &&
        elements['number'] == const Rect.fromLTWH(.34, .84, .32, .12)) {
      for (final key in ['merchant', 'brand', 'waybill', 'product', 'number']) {
        elements[key] = defaults.elements[key]!;
      }
    }
    return DesktopLabelLayout(
        name: data['name'] as String,
        elements: elements,
        columnGapMm: gap,
        footerGrouped: data['footerGrouped'] == true,
        page: data['page'] == null
            ? DesktopLabelPage(columnGapMm: gap)
            : DesktopLabelPage.fromJson(data['page'] as Map<String, dynamic>),
        fontSizes: _numbers(data['fontSizes'], 6, 48),
        letterSpacings: _numbers(data['letterSpacings'], -2, 20),
        bold: Map<String, bool>.from(data['bold'] as Map? ?? {}),
        alignments: Map<String, String>.from(data['alignments'] as Map? ?? {}),
        textOverrides:
            Map<String, String>.from(data['textOverrides'] as Map? ?? {}));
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
  DesktopLabelPage get page => layout.page;
  int get pageCount => (labelCount + page.capacity - 1) ~/ page.capacity;
  int? numberAt(int pageIndex, int slot) {
    final ordinal = pageIndex * page.capacity + slot;
    return ordinal < labelCount ? startNumber + ordinal : null;
  }

  PdfPageFormat get pageFormat => PdfPageFormat(
      (page.sheetWidth + (page.columns - 1) * (gapMm - page.columnGapMm)) *
          PdfPageFormat.mm,
      page.sheetHeight * PdfPageFormat.mm,
      marginAll: 0);
  (int, int?) groupAt(int index) {
    if (index < 0 || index >= groups) throw RangeError.index(index, this);
    final left = startNumber + index * 2;
    return (left, left + 1 <= order.boxes ? left + 1 : null);
  }
}

/// pdf accepts SFNT, not Windows TTC. Extract the first YaHei face locally,
/// rebasing every table and calculating the standalone font checksum.
Future<Uint8List> loadDesktopLabelFont(
    {bool bold = false, String family = 'Microsoft YaHei'}) async {
  final windows = Platform.environment['WINDIR'] ?? r'C:\Windows';
  final file = family == 'SimSun'
      ? 'simsun.ttc'
      : family == 'Calibri'
          ? (bold ? 'calibrib.ttf' : 'calibri.ttf')
          : (bold ? 'msyhbd.ttc' : 'msyh.ttc');
  final bytes = await File('$windows/Fonts/$file').readAsBytes();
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
  final font = pw.Font.ttf(
      ByteData.sublistView(fontBytes ?? await loadDesktopLabelFont()));
  final boldFont = batch.layout.bold.values.any((v) => v)
      ? pw.Font.ttf(
          ByteData.sublistView(await loadDesktopLabelFont(bold: true)))
      : font;
  pw.Font elementFont(String id) =>
      batch.layout.bold[id] == true ? boldFont : font;
  final document = pw.Document(
      theme: pw.ThemeData.withFont(base: font, bold: boldFont),
      compress: false);
  var metrics = font.getFont(pw.Context(document: document.document));
  List<String> wrap(String text, double size, double width, double tracking) {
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
          metrics.stringMetrics('$line$char').advanceWidth * size +
                  line.runes.length * tracking >
              width) {
        lines.add(line);
        line = '';
      }
      line += char;
    }
    lines.add(line);
    return lines;
  }

  pw.Widget label(int? number, int column) {
    final width = batch.page.widthMm * PdfPageFormat.mm,
        height = batch.page.heightMm * PdfPageFormat.mm;
    if (number == null) return pw.SizedBox(width: width, height: height);
    final texts = desktopLabelTexts(batch, number);
    final warehouse = desktopLabelContentRect(batch, 'warehouse', column);
    metrics = elementFont('warehouse')
        .getFont(pw.Context(document: document.document));
    final warehouseText = texts['warehouse']!;
    var warehouseSize = batch.layout.fontSize('warehouse');
    var warehouseLines = <String>[];
    for (; warehouseSize >= 6; warehouseSize -= .25) {
      warehouseLines = wrap(
          warehouseText,
          warehouseSize,
          warehouse.width * width - .4,
          batch.layout.letterSpacings['warehouse'] ?? 0);
      if (metrics.emptyLineHeight * warehouseSize * warehouseLines.length <=
          warehouse.height * height - .4) {
        break;
      }
    }
    var warehouseTracking = batch.layout.letterSpacings['warehouse'] ?? 0.0;
    if (warehouseLines.length == 1 &&
        warehouseText.runes.length > 1 &&
        !batch.layout.letterSpacings.containsKey('warehouse') &&
        (batch.layout.alignments['warehouse'] ?? 'center') == 'center') {
      warehouseTracking = math.max(
          0,
          (warehouse.width * width -
                  metrics.stringMetrics(warehouseText).advanceWidth *
                      warehouseSize) /
              warehouseText.runes.length);
    }
    final warehouseMetrics = metrics.stringMetrics(warehouseText,
        letterSpacing: warehouseTracking / warehouseSize);
    final textWidth =
        warehouseMetrics.advanceWidth * warehouseSize + warehouseTracking;
    final alignment = batch.layout.alignments['warehouse'];
    final inset = alignment == 'left'
        ? 0.0
        : alignment == 'right'
            ? warehouse.width * width - textWidth
            : (warehouse.width * width - textWidth) / 2;
    final anchors = warehouseText.isEmpty || warehouseLines.length != 1
        ? warehouse
        : Rect.fromLTWH(
            warehouse.left +
                (inset + warehouseMetrics.left * warehouseSize) / width,
            warehouse.top,
            warehouseMetrics.width * warehouseSize / width,
            warehouse.height);
    return pw.SizedBox(
        width: width,
        height: height,
        child: pw.Stack(overflow: pw.Overflow.clip, children: [
          for (final e in texts.entries
              .where((e) => !batch.layout.footerGrouped || e.key != 'waybill'))
            (() {
              metrics = elementFont(e.key)
                  .getFont(pw.Context(document: document.document));
              final r = desktopLabelAnchoredRect(
                  desktopLabelContentRect(batch, e.key, column),
                  anchors,
                  e.key,
                  batch.layout.footerGrouped);
              final w = r.width * width, h = r.height * height;
              if (e.key == 'merchant' && !e.value.contains('\n')) {
                final chars = e.value.runes.map(String.fromCharCode).toList();
                var size = batch.layout.fontSize('merchant');
                double glyphWidth() => chars.fold(
                    0.0,
                    (sum, char) =>
                        sum + metrics.stringMetrics(char).width * size);
                while (size >= 6 &&
                    (glyphWidth() > w - .4 ||
                        metrics.emptyLineHeight * size > h - .4)) {
                  size -= .25;
                }
                // Preserve readable multi-line labels when a name cannot fit at 6pt.
                if (size >= 6) {
                  final gap = chars.length > 1
                      ? math.max(0.0, (w - glyphWidth()) / (chars.length - 1))
                      : 0.0;
                  var x = chars.length == 1 ? (w - glyphWidth()) / 2 : 0.0;
                  final children = <pw.Widget>[];
                  for (final char in chars) {
                    final m = metrics.stringMetrics(char);
                    children.add(pw.Positioned(
                        left: x - m.left * size,
                        top: 0,
                        child: pw.SizedBox(
                            width: m.advanceWidth * size,
                            height: h,
                            child: pw.Align(
                                alignment: pw.Alignment.centerLeft,
                                child: pw.Text(char,
                                    softWrap: false,
                                    style: pw.TextStyle(
                                        font: elementFont('merchant'),
                                        fontSize: size))))));
                    x += m.width * size + gap;
                  }
                  return pw.Positioned(
                      left: r.left * width,
                      top: r.top * height,
                      child: pw.SizedBox(
                          width: w,
                          height: h,
                          child: pw.Stack(
                              overflow: pw.Overflow.visible,
                              children: children)));
                }
              }
              if (batch.layout.footerGrouped && e.key == 'brand') {
                var size = batch.layout.fontSize(e.key);
                const gap = 2 * PdfPageFormat.mm;
                final waybillMetrics = elementFont('waybill')
                    .getFont(pw.Context(document: document.document));
                while (size >= 6 &&
                    (metrics.stringMetrics(e.value).advanceWidth +
                                    waybillMetrics
                                        .stringMetrics(texts['waybill']!)
                                        .advanceWidth) *
                                size +
                            gap >
                        w - .4) {
                  size -= .25;
                }
                if (size < 6) throw StateError('运单号过长，标签底部无法保证可读');
                final brandMetrics = metrics.stringMetrics(e.value);
                final billMetrics =
                    waybillMetrics.stringMetrics(texts['waybill']!);
                return pw.Positioned(
                    left: r.left * width,
                    top: r.top * height,
                    child: pw.SizedBox(
                        width: w,
                        height: h,
                        child:
                            pw.Stack(overflow: pw.Overflow.visible, children: [
                          pw.Positioned(
                              left: -brandMetrics.left * size,
                              top: 0,
                              child: pw.SizedBox(
                                  width: brandMetrics.advanceWidth * size,
                                  height: h,
                                  child: pw.Align(
                                      alignment: pw.Alignment.centerLeft,
                                      child: pw.Text(e.value,
                                          style: pw.TextStyle(
                                              font: elementFont('brand'),
                                              fontSize: size))))),
                          pw.Positioned(
                              left: w - billMetrics.right * size,
                              top: 0,
                              child: pw.SizedBox(
                                  width: billMetrics.advanceWidth * size,
                                  height: h,
                                  child: pw.Align(
                                      alignment: pw.Alignment.centerLeft,
                                      child: pw.Text(texts['waybill']!,
                                          style: pw.TextStyle(
                                              font: elementFont('waybill'),
                                              fontSize: size)))))
                        ])));
              }
              var size = batch.layout.fontSize(e.key);
              List<String> lines = [];
              for (; size >= 6; size -= .25) {
                lines = wrap(e.value, size, w - .4,
                    batch.layout.letterSpacings[e.key] ?? 0);
                if (metrics.emptyLineHeight * size * lines.length <= h - .4) {
                  break;
                }
              }
              if (size < 6) throw StateError('标签内容过长，请调整方案或核对订单');
              var tracking = batch.layout.letterSpacings[e.key] ?? 0.0;
              if (e.key == 'warehouse' &&
                  lines.length == 1 &&
                  e.value.runes.length > 1 &&
                  !batch.layout.letterSpacings.containsKey(e.key) &&
                  (batch.layout.alignments[e.key] ?? 'center') == 'center') {
                tracking = math.max(
                    0,
                    (w - metrics.stringMetrics(e.value).advanceWidth * size) /
                        e.value.runes.length);
              }
              return pw.Positioned(
                  left: r.left * width,
                  top: r.top * height,
                  child: pw.SizedBox(
                      width: w,
                      height: h,
                      child: pw.Align(
                          alignment: batch.layout.alignments[e.key] == 'left'
                              ? pw.Alignment.centerLeft
                              : batch.layout.alignments[e.key] == 'right'
                                  ? pw.Alignment.centerRight
                                  : pw.Alignment.center,
                          child: pw.Text(lines.join('\n'),
                              softWrap: false,
                              textAlign: batch.layout.alignments[e.key] ==
                                      'left'
                                  ? pw.TextAlign.left
                                  : batch.layout.alignments[e.key] == 'right'
                                      ? pw.TextAlign.right
                                      : pw.TextAlign.center,
                              style: pw.TextStyle(
                                  font: elementFont(e.key),
                                  fontSize: size,
                                  letterSpacing: tracking,
                                  fontWeight: batch.layout.bold[e.key] == true
                                      ? pw.FontWeight.bold
                                      : pw.FontWeight.normal)))));
            })(),
        ]));
  }

  final first = previewGroup ?? 0;
  final end = previewGroup == null ? batch.pageCount : first + 1;
  for (var i = first; i < end; i++) {
    final page = batch.page;
    document.addPage(pw.Page(
        pageFormat: batch.pageFormat,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(children: [
              for (var row = 0; row < page.rows; row++)
                for (var col = 0; col < page.columns; col++)
                  pw.Positioned(
                      left: (page.leftMm + col * (page.widthMm + batch.gapMm)) *
                          PdfPageFormat.mm,
                      top:
                          (page.topMm + row * (page.heightMm + page.rowGapMm)) *
                              PdfPageFormat.mm,
                      child: label(
                          batch.numberAt(i, row * page.columns + col), col))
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

/// All device operations are injectable. Tests supply callbacks, never printers.
class DesktopLabelServices {
  DesktopLabelServices(
      {Future<List<Printer>> Function()? listPrinters,
      DesktopLabelPrint? printPdf,
      DesktopLabelNativePrint? nativePrint,
      Future<void> Function(Printer)? printerProperties,
      Future<Uint8List> Function()? fontLoader,
      DesktopLabelPdfBuilder? pdfBuilder,
      Future<int?> Function(DesktopLabelOrder)? readResume,
      Future<void> Function(DesktopLabelOrder, int)? saveResume,
      DesktopPreferenceStore? layoutStore})
      : listPrinters = listPrinters ?? Printing.listPrinters,
        _injectedPrint = printPdf,
        nativePrint = nativePrint ?? _directPrint,
        printerProperties = printerProperties ?? _openPrinterProperties,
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
  final Future<void> Function(Printer) printerProperties;
  static Future<void> _openPrinterProperties(Printer printer) async {
    if (!Platform.isWindows || printer.url.isEmpty) {
      throw StateError('请选择 Windows 打印机后打开属性');
    }
    final windows = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final result = await Process.run('$windows/System32/rundll32.exe',
        ['printui.dll,PrintUIEntry', '/e', '/n', printer.name]);
    if (result.exitCode != 0) {
      throw StateError('系统打印机属性打开失败：${result.stderr}');
    }
  }

  Future<bool> printBatch(
      Printer printer, DesktopLabelBatch batch, Uint8List font,
      {void Function(PdfPageFormat)? onFormat}) =>
      printDocument(printer, (format) {
        if (_injectedPrint == null) onFormat?.call(format);
        return _injectedPrint != null
            ? pdfBuilder(batch, font)
            : buildDesktopOrderLabelPdf(batch, fontBytes: font);
      }, batch.pageFormat);

  /// Shared driver path for order labels and single replacement QR labels.
  Future<bool> printDocument(
      Printer printer, LayoutCallback onLayout, PdfPageFormat format) async {
    if (printer.url.isEmpty) {
      printer = await defaultPrinter();
    }
    if (!printer.isAvailable) {
      throw StateError('已保存的打印机不可用，请在标签属性设置中重新选择');
    }
    if (_injectedPrint != null) {
      return _injectedPrint(printer, await onLayout(format), format);
    }
    // Render label pages only; paper, orientation and feed belong to the driver.
    return nativePrint(printer, onLayout, format);
  }

  final Future<Uint8List> Function() fontLoader;
  final DesktopLabelPdfBuilder pdfBuilder;
  final Future<int?> Function(DesktopLabelOrder) readResume;
  final Future<void> Function(DesktopLabelOrder, int) saveResume;
  static Future<bool> _directPrint(Printer printer, LayoutCallback onLayout,
          PdfPageFormat format) async =>
      Printing.directPrintPdf(
          printer: printer,
          onLayout: onLayout,
          format: format,
          name: '洁美双列订单标签',
          usePrinterSettings: true,
          dynamicLayout: true);

  Future<Printer> defaultPrinter() async {
    final printer = (await listPrinters())
        .where((p) => p.isDefault && p.isAvailable && p.url.isNotEmpty)
        .firstOrNull;
    if (printer == null) {
      throw StateError('没有可用的系统默认打印机，请在标签属性设置中选择打印机');
    }
    return printer;
  }

  /// The order toolbar prints immediately; editing stays in label properties.
  Future<String> printOrder(OrderDetail detail) async {
    final savedPrinter = await layoutStore.read('order_label_printer');
    Printer printer;
    if (savedPrinter == null ||
        (jsonDecode(savedPrinter) as Map<String, dynamic>)['url'] == '') {
      printer = await defaultPrinter();
    } else {
      final url = (jsonDecode(savedPrinter) as Map<String, dynamic>)['url'];
      final selected = (await listPrinters())
          .where((p) => p.url == url && p.isAvailable)
          .firstOrNull;
      if (selected == null) {
        throw StateError('已保存的打印机不可用，请在标签属性设置中重新选择');
      }
      printer = selected;
    }
    var layout = DesktopLabelLayout.defaults;
    final current = await layoutStore.read('order_label_current');
    if (current != null) {
      final data = jsonDecode(current) as Map<String, dynamic>;
      layout = DesktopLabelLayout.fromJson(data);
      if (data['orderFingerprint'] !=
          DesktopLabelOrder.fromDetail(detail).fingerprint) {
        layout = layout.copyWith(
            textOverrides: Map.of(layout.textOverrides)
              ..remove('merchant')
              ..remove('waybill'));
      }
    }
    final order = DesktopLabelOrder.fromDetail(detail);
    _validatePrintableText(order);
    final start = await readResume(order) ?? 1;
    if (start < 1 || start > order.boxes + 1) {
      throw StateError('接续编号无效，请在标签属性设置中核对');
    }
    if (start > order.boxes) return '此订单已全部发送；重打请在标签属性设置中调整';
    final batch = DesktopLabelBatch(
        order: order,
        groups: (order.boxes - start + 2) ~/ 2,
        startNumber: start,
        layout: layout,
        gapMm: layout.columnGapMm);
    final font = await fontLoader();
    if (!await printBatch(printer, batch, font)) {
      return '打印未完成；接续编号未推进，请核对实际出纸';
    }
    try {
      await saveResume(order, batch.nextNumber);
    } catch (_) {
      return '已发送，但接续保存失败；请核对出纸，不要重复打印';
    }
    return '订单标签已发送，请核对实际出纸';
  }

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
    final data = jsonDecode(await SecurityFiles.readText(file) ?? '')
        as Map<String, dynamic>;
    if (data['fingerprint'] != order.fingerprint) return null;
    return data['nextNumber'] as int?;
  }

  static Future<void> _saveResume(DesktopLabelOrder order, int next) async {
    final file = await _resumeFile(order);
    final pending = File('${file.path}.tmp');
    if (VaultSession.active == null && await file.exists()) {
      await SecurityFiles.readBytes(file);
    }
    await SecurityFiles.writeText(
        pending,
        jsonEncode({
          'fingerprint': order.fingerprint,
          'nextNumber': next,
          'submittedAt': DateTime.now().toIso8601String()
        }));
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
  String? _selected;
  final _undo = <DesktopLabelLayout>[], _redo = <DesktopLabelLayout>[];
  DesktopLabelLayout? _dragOriginal;
  Future<void> _writes = Future.value();
  void _applyLayout(DesktopLabelLayout next, {bool persist = true}) {
    setState(() {
      if (persist) {
        _undo.add(_layout);
        if (_undo.length > 50) _undo.removeAt(0);
        _redo.clear();
      } else {
        _dragOriginal ??= _layout;
      }
      _layout = next;
    });
    if (persist) _persistLayout();
  }

  Future<void> _persistLayout() {
    if (_dragOriginal != null) {
      _undo.add(_dragOriginal!);
      _redo.clear();
      _dragOriginal = null;
    }
    final json = jsonEncode(
        {..._layout.toJson(), 'orderFingerprint': _order.fingerprint});
    return _writes = _writes
        .then((_) => _services.layoutStore.write('order_label_current', json))
        .catchError((Object e) {
      if (mounted) setState(() => _notice = '标签属性保存失败，请重试：$e');
    });
  }

  Future<void> _selectPrinter(Printer? p) async {
    if (p == null) return;
    setState(() {
      _printer = p;
      _busy = true;
    });
    try {
      await _services.layoutStore.write(
          'order_label_printer', jsonEncode({'url': p.url, 'name': p.name}));
      if (mounted) {
        setState(() => _notice = p.isAvailable ? '打印设备已保存' : '打印设备不可用，请连接后重试');
      }
    } catch (e) {
      if (mounted) setState(() => _notice = '打印设备保存失败，请重试：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pageProperties() async {
    final original = _layout;
    final batch = _batch;
    final page = await showDialog<DesktopLabelPage>(
        context: context,
        builder: (_) => DesktopLabelPageDialog(
            page: original.page,
            batch: batch,
            onChanged: (draft) {
              if (mounted) {
                setState(() => _layout = original.copyWith(page: draft));
              }
            }));
    if (!mounted) return;
    setState(() => _layout = original);
    if (page == null) return;
    _page = 0;
    _applyLayout(original.copyWith(page: page));
  }

  Future<void> _editText(String id) async {
    final batch = _batch;
    if (batch == null || !_editing) return;
    final texts = desktopLabelTexts(batch, batch.startNumber);
    final ids =
        id == 'brand' && _layout.footerGrouped ? ['brand', 'waybill'] : [id];
    final values = {for (final key in ids) key: texts[key] ?? ''};
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('修改标签文字'),
                content: SizedBox(
                    width: 380,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('仅修改标签显示，不改变客户或订单记录。'),
                      for (final key in ids)
                        TextFormField(
                            key: ValueKey('label-text-$key'),
                            initialValue: values[key],
                            decoration:
                                InputDecoration(labelText: _elementName(key)),
                            onChanged: (v) => values[key] = v)
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('取消')),
                  TextButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('确定'))
                ]));
    if (ok == true && mounted) {
      if (id == 'number' || id == 'product') {
        setState(() => _notice = '编号和产品码由订单自动生成；请在打印范围中调整');
        return;
      }
      _applyLayout(_layout
          .copyWith(textOverrides: {..._layout.textOverrides, ...values}));
    }
  }

  String _elementName(String id) =>
      const {
        'warehouse': '仓库名称',
        'merchant': '客户名称',
        'brand': '公司与订单号',
        'waybill': '订单号',
        'product': '产品码',
        'number': '编号'
      }[id] ??
      id;
  Widget _textTools() {
    final id = _selected;
    return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                  key: const ValueKey('label-undo'),
                  tooltip: '撤销',
                  onPressed: _undo.isEmpty
                      ? null
                      : () {
                          setState(() {
                            _redo.add(_layout);
                            _layout = _undo.removeLast();
                          });
                          _persistLayout();
                        },
                  icon: const Icon(Icons.undo)),
              IconButton(
                  key: const ValueKey('label-redo'),
                  tooltip: '重做',
                  onPressed: _redo.isEmpty
                      ? null
                      : () {
                          setState(() {
                            _undo.add(_layout);
                            _layout = _redo.removeLast();
                          });
                          _persistLayout();
                        },
                  icon: const Icon(Icons.redo)),
              if (id == null)
                const Text('选中文字可调整字号，双击修改文字')
              else ...[
                Text(_elementName(id)),
                IconButton(
                    tooltip: '缩小文字',
                    onPressed: () => _applyLayout(_layout.copyWith(fontSizes: {
                          ..._layout.fontSizes,
                          id: (_layout.fontSize(id) - 1).clamp(6, 48)
                        })),
                    icon: const Icon(Icons.text_decrease)),
                Text('字号 ${_layout.fontSize(id).toStringAsFixed(0)}'),
                IconButton(
                    tooltip: '放大文字',
                    onPressed: () => _applyLayout(_layout.copyWith(fontSizes: {
                          ..._layout.fontSizes,
                          id: (_layout.fontSize(id) + 1).clamp(6, 48)
                        })),
                    icon: const Icon(Icons.text_increase)),
                IconButton(
                    tooltip: '加粗',
                    isSelected: _layout.bold[id] ?? false,
                    onPressed: () => _applyLayout(_layout.copyWith(bold: {
                          ..._layout.bold,
                          id: !(_layout.bold[id] ?? false)
                        })),
                    icon: const Icon(Icons.format_bold)),
                for (final alignment in ['left', 'center', 'right'])
                  IconButton(
                      tooltip: const {
                        'left': '左对齐',
                        'center': '居中对齐',
                        'right': '右对齐'
                      }[alignment],
                      isSelected:
                          (_layout.alignments[id] ?? 'center') == alignment,
                      onPressed: () => _applyLayout(_layout.copyWith(
                          alignments: {..._layout.alignments, id: alignment})),
                      icon: Icon(alignment == 'left'
                          ? Icons.format_align_left
                          : alignment == 'right'
                              ? Icons.format_align_right
                              : Icons.format_align_center)),
                TextButton(
                    onPressed: () => _editText(id), child: const Text('修改文字')),
                TextButton(
                    onPressed: () => _elementProperties(id),
                    child: const Text('字间距 / 位置')),
                TextButton(
                    onPressed: () => _applyLayout(_layout.copyWith(
                        textOverrides: {..._layout.textOverrides}..remove(id))),
                    child: const Text('恢复自动文字')),
              ]
            ]));
  }

  Future<void> _elementProperties(String id) async {
    final r = _layout.elements[id]!;
    final values = {
      '字间距（pt）': (_layout.letterSpacings[id] ?? 0).toString(),
      '横向位置（%）': (r.left * 100).toString(),
      '纵向位置（%）': (r.top * 100).toString()
    };
    String? error;
    final next = await showDialog<(double, double, double)>(
        context: context,
        builder: (c) => StatefulBuilder(
            builder: (c, update) => AlertDialog(
                    title: Text('${_elementName(id)}属性'),
                    content: SizedBox(
                        width: 360,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          for (final e in values.entries)
                            TextFormField(
                                initialValue: e.value,
                                decoration: InputDecoration(labelText: e.key),
                                onChanged: (v) => values[e.key] = v),
                          if (error != null) Text(error!)
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('取消')),
                      TextButton(
                          onPressed: () {
                            final v =
                                values.values.map(double.tryParse).toList();
                            if (v.any((n) => n == null || !n.isFinite) ||
                                v[0]! < -2 ||
                                v[0]! > 20 ||
                                v[1]! < 1 ||
                                v[1]! > 99 - r.width * 100 ||
                                v[2]! < 1 ||
                                v[2]! > 99 - r.height * 100) {
                              update(() => error = '请输入有效字间距与标签内的位置');
                              return;
                            }
                            Navigator.pop(c, (v[0]!, v[1]! / 100, v[2]! / 100));
                          },
                          child: const Text('确定'))
                    ])));
    if (next != null && mounted) {
      _applyLayout(_layout
          .move(id, Offset(next.$2 - r.left, next.$3 - r.top))
          .copyWith(letterSpacings: {..._layout.letterSpacings, id: next.$1}));
    }
  }

  DesktopLabelOrder get _order =>
      DesktopLabelOrder.fromDetail(widget.detail, productCode: _product);
  String? _product;
  bool _showProduct = false;
  bool _sequential = false;
  final _selectedProducts = <String>{};
  final _submittedProducts = <String>{};
  bool _renaming = false;
  final _schemeName = TextEditingController();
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
  @override
  void initState() {
    super.initState();
    _selectedProducts
        .addAll(widget.detail.lines.map((line) => line.product.code));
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
      _schemes.clear();
      final text = await _services.layoutStore.read('order_label_layouts');
      if (text != null) {
        _schemes.addAll((jsonDecode(text) as List).map(
            (e) => DesktopLabelLayout.fromJson(e as Map<String, dynamic>)));
      }
    } catch (_) {
      error = '布局方案读取失败';
    }
    try {
      final current = await _services.layoutStore.read('order_label_current');
      if (current != null) {
        final data = jsonDecode(current) as Map<String, dynamic>;
        _layout = DesktopLabelLayout.fromJson(data);
        if (data['orderFingerprint'] != _order.fingerprint) {
          _layout = _layout.copyWith(
              textOverrides: Map.of(_layout.textOverrides)
                ..remove('merchant')
                ..remove('waybill'));
        }
      }
    } catch (_) {
      error = '当前标签属性读取失败';
    }
    try {
      final saved = await _services.layoutStore.read('order_label_printer');
      final printers = await _services.listPrinters();
      if (mounted) {
        _printers = printers.toList();
        if (saved != null) {
          final j = jsonDecode(saved) as Map<String, dynamic>;
          final url = j['url'] as String;
          _printer = url.isEmpty
              ? const Printer(url: '', name: '系统默认打印机', isAvailable: true)
              : _printers.where((p) => p.url == url).firstOrNull;
          if (_printer == null || !_printer!.isAvailable) {
            _printer ??= Printer(
                url: url, name: j['name'] as String, isAvailable: false);
            if (!_printers.any((p) => p.url == url)) _printers.add(_printer!);
            error = '已保存的打印机不可用，请连接设备或重新选择';
          }
        } else {
          _printer =
              _printers.where((p) => p.isDefault && p.isAvailable).firstOrNull;
        }
      }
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
      if (_sequential) return _sequenceBatches.firstOrNull;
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
      _showProduct = _product != null;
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
    final saved = _layout.copyWith(name: name);
    final template = saved.copyWith(
        textOverrides: Map.of(saved.textOverrides)
          ..remove('merchant')
          ..remove('waybill'));
    final schemes = List<DesktopLabelLayout>.of(_schemes);
    final i = schemes.indexWhere((e) => e.name == name);
    if (i < 0) {
      schemes.add(template);
    } else {
      schemes[i] = template;
    }
    try {
      await _services.layoutStore.write('order_label_layouts',
          jsonEncode(schemes.map((e) => e.toJson()).toList()));
      await _services.layoutStore.write(
          'order_label_current',
          jsonEncode(
              {...saved.toJson(), 'orderFingerprint': _order.fingerprint}));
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

  Future<void> _renameScheme() async {
    final name = _schemeName.text.trim();
    if (name.isEmpty ||
        name.length > 40 ||
        name == '默认方案' ||
        _schemes.any((s) => s.name == name && s.name != _layout.name)) {
      setState(() => _notice = '方案名称须为1–40字，且不能重复');
      return;
    }
    final oldName = _layout.name;
    final oldSchemes = List<DesktopLabelLayout>.of(_schemes);
    final saved = _layout.copyWith(name: name);
    final templates = List<DesktopLabelLayout>.of(_schemes)
      ..removeWhere((s) => s.name == oldName);
    templates.add(saved.copyWith(
        textOverrides: Map.of(saved.textOverrides)
          ..remove('merchant')
          ..remove('waybill')));
    setState(() => _busy = true);
    try {
      await _services.layoutStore.write('order_label_layouts',
          jsonEncode(templates.map((s) => s.toJson()).toList()));
      await _services.layoutStore.write(
          'order_label_current',
          jsonEncode(
              {...saved.toJson(), 'orderFingerprint': _order.fingerprint}));
      if (mounted) {
        setState(() {
          _layout = saved;
          _schemes
            ..clear()
            ..addAll(templates);
          _renaming = false;
          _notice = '方案已保存';
        });
      }
    } catch (_) {
      try {
        await _services.layoutStore.write('order_label_layouts',
            jsonEncode(oldSchemes.map((s) => s.toJson()).toList()));
      } catch (_) {}
      if (mounted) setState(() => _notice = '方案保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _beginRename() {
    if (_busy || _loading) return;
    _schemeName.text = _layout.name == '默认方案' ? '' : _layout.name;
    setState(() => _renaming = true);
  }

  List<DesktopLabelBatch> get _sequenceBatches => [
        for (final code
            in widget.detail.lines.map((line) => line.product.code).toSet())
          if (_selectedProducts.contains(code) &&
              !_submittedProducts.contains(code))
            DesktopLabelBatch(
                order: DesktopLabelOrder.fromDetail(widget.detail,
                    productCode: code),
                groups: DesktopLabelOrder.fromDetail(widget.detail,
                        productCode: code)
                    .totalGroups,
                startNumber: 1,
                continuousNumbering: true,
                showProductCode: true,
                layout: _layout,
                gapMm: _layout.columnGapMm),
      ];
  Future<void> _sendSequential() async {
    if (_printer == null || !_printer!.isAvailable || _busy || _loading) return;
    setState(() => _busy = true);
    try {
      final batches = _sequenceBatches;
      for (final batch in batches) {
        _validatePrintableText(batch.order);
      }
      final font = await _fontBytes();
      for (final batch in batches) {
        if (!mounted) return;
        final ok = await _services.printBatch(_printer!, batch, font);
        if (!mounted) return;
        if (!ok) {
          setState(() => _notice = '已停止；继续打印将从未发送的产品开始');
          return;
        }
        setState(() {
          _submittedProducts.add(batch.order.productCode!);
          _page = 0;
          _notice = '${batch.order.productCode} 已发送 ${batch.labelCount} 张';
        });
        try {
          await _services.saveResume(batch.order, batch.nextNumber);
        } catch (_) {
          if (mounted) {
            setState(() =>
                _notice = '${batch.order.productCode} 已发送，接续记录保存失败；请核对出纸');
          }
          return;
        }
      }
      if (mounted) setState(() => _notice = '所选产品已按顺序发送，请核对实际出纸');
    } catch (e) {
      if (mounted) setState(() => _notice = '顺序打印停止：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List> _fontBytes() async =>
      _font ??= await _services.fontLoader();
  Future<void> _send(DesktopLabelBatch batch) async {
    final printer = _printer;
    if (printer == null || !printer.isAvailable || _busy || _loading) return;
    setState(() => _busy = true);
    try {
      final font = await _fontBytes();
      if (!mounted) return;
      final ok = await _services.printBatch(printer, batch, font);
      if (!ok) {
        if (mounted) setState(() => _notice = '已取消系统打印，参数和接续编号未改变');
        return;
      }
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
    _schemeName.dispose();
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
        widget.detail.lines.map((l) => l.product.code).toSet().toList();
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
            CheckboxListTile(
                key: const ValueKey('label-sequential'),
                contentPadding: EdgeInsets.zero,
                title: const Text('顺序打印'),
                value: _sequential,
                onChanged: enabled
                    ? (v) => setState(() => _sequential = v ?? false)
                    : null),
            if (_sequential) ...[
              CheckboxListTile(
                  key: const ValueKey('label-select-all'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('全选'),
                  value: _selectedProducts.length == products.length,
                  onChanged: enabled
                      ? (v) => setState(() {
                            _selectedProducts.clear();
                            if (v == true) _selectedProducts.addAll(products);
                          })
                      : null),
              for (final code in products)
                CheckboxListTile(
                    key: ValueKey('label-sequence-$code'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                        '$code · ${DesktopLabelOrder.fromDetail(widget.detail, productCode: code).boxes} 箱'),
                    subtitle: _submittedProducts.contains(code)
                        ? const Text('已发送')
                        : null,
                    value: _selectedProducts.contains(code),
                    onChanged: enabled
                        ? (v) => setState(() {
                              if (v == true) {
                                _selectedProducts.add(code);
                              } else {
                                _selectedProducts.remove(code);
                              }
                            })
                        : null),
              if (_submittedProducts.isNotEmpty)
                TextButton(
                    onPressed: enabled
                        ? () => setState(() => _submittedProducts.clear())
                        : null,
                    child: const Text('重新开始')),
            ],
            if (!_sequential) ...[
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
              Wrap(
                  key: const ValueKey('label-options-row'),
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const Text('编号'),
                      const SizedBox(width: 4),
                      Switch.adaptive(
                          key: const ValueKey('label-numbering'),
                          value: _numbering,
                          onChanged: enabled
                              ? (v) {
                                  _numbering = v;
                                  _changed();
                                }
                              : null),
                    ]),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      const Text('产品码'),
                      const SizedBox(width: 4),
                      Switch.adaptive(
                          key: const ValueKey('label-show-product'),
                          value: _showProduct,
                          onChanged: enabled && _product != null
                              ? (v) {
                                  _showProduct = v;
                                  _changed();
                                }
                              : null),
                    ]),
                  ]),
            ],
          ]),
          const Divider(height: 24),
          section(Icons.layers_outlined, '布局方案', [
            GestureDetector(
                onDoubleTap: _beginRename,
                onSecondaryTap: _beginRename,
                child: _renaming
                    ? Focus(
                        onKeyEvent: (_, event) {
                          if (event is KeyDownEvent &&
                              event.logicalKey == LogicalKeyboardKey.escape) {
                            setState(() => _renaming = false);
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: TextField(
                            key: const ValueKey('label-scheme-name'),
                            controller: _schemeName,
                            autofocus: true,
                            enabled: enabled,
                            decoration: InputDecoration(
                                labelText: '当前方案',
                                suffixIcon: IconButton(
                                    tooltip: '保存名称',
                                    onPressed: enabled ? _renameScheme : null,
                                    icon: const Icon(Icons.check))),
                            onSubmitted: (_) => _renameScheme()))
                    : DropdownButtonFormField<String>(
                        key: ValueKey('label-layout-${_layout.name}'),
                        initialValue: _layout.name,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: '当前方案'),
                        items: [
                          const DropdownMenuItem(
                              value: '默认方案', child: Text('默认方案')),
                          for (final scheme in _schemes)
                            DropdownMenuItem(
                                value: scheme.name, child: Text(scheme.name))
                        ],
                        onChanged: enabled
                            ? (name) => _applyLayout(name == '默认方案'
                                ? DesktopLabelLayout.defaults
                                : _schemes.firstWhere((e) => e.name == name))
                            : null)),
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
                          Printer(url: '', name: '系统默认打印机', isAvailable: true),
                      child: Text('系统默认打印机')),
                  for (final p in _printers)
                    DropdownMenuItem(
                        value: p,
                        child: Text(p.isAvailable ? p.name : '${p.name}（不可用）',
                            overflow: TextOverflow.ellipsis))
                ],
                onChanged: enabled ? _selectPrinter : null),
            if (!_loading)
              Wrap(spacing: 8, children: [
                TextButton.icon(
                    key: const ValueKey('label-printer-properties'),
                    icon: const Icon(Icons.settings_outlined, size: 18),
                    label: const Text('打印机属性'),
                    onPressed: enabled &&
                            _printer != null &&
                            _printer!.isAvailable &&
                            _printer!.url.isNotEmpty
                        ? () async {
                            setState(() => _busy = true);
                            try {
                              await _services.printerProperties(_printer!);
                            } catch (e) {
                              if (mounted) setState(() => _notice = '$e');
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          }
                        : null),
                TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            setState(() => _loading = true);
                            _load();
                          },
                    child: const Text('刷新')),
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
                      key: const ValueKey('label-properties'),
                      tooltip: '标签位置',
                      icon: const Icon(Icons.tune),
                      onPressed: enabled ? _pageProperties : null),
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
              '箱数 ${batch?.order.boxes ?? _order.boxes}    组数 ${batch?.order.totalGroups ?? _order.totalGroups}',
              key: const ValueKey('label-quantity-summary'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface)),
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
                      group: math.min(_page, preview.pageCount - 1),
                      onMove: enabled && _editing
                          ? (id, delta) => _applyLayout(_layout.move(id, delta),
                              persist: false)
                          : null,
                      onResize: enabled && _editing
                          ? (id, delta) => _applyLayout(_layout
                                  .copyWith(fontSizes: {
                                ..._layout.fontSizes,
                                id: (_layout.fontSize(id) + delta).clamp(6, 48)
                              }))
                          : null,
                      onEdit: enabled && _editing ? _editText : null,
                      onSelect: (id) => setState(() => _selected = id),
                      onMoveEnd: _persistLayout)),
          if (_editing) _textTools(),
          const SizedBox(height: 16),
          if (batch != null) ...[
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                  tooltip: '上一组',
                  onPressed: _page > 0 && enabled
                      ? () => setState(() => _page--)
                      : null,
                  icon: const Icon(Icons.chevron_left)),
              Flexible(
                  child: Text(
                      '第 ${_page + 1} / ${batch.pageCount} ${batch.page.capacity == 2 ? "组" : "页"}')),
              IconButton(
                  key: const ValueKey('label-next-preview'),
                  tooltip: '下一组',
                  onPressed: _page + 1 < batch.pageCount && enabled
                      ? () => setState(() => _page++)
                      : null,
                  icon: const Icon(Icons.chevron_right))
            ]),
            const SizedBox(height: 8),
            Text(
                _sequential
                    ? '${batch.order.productCode}：1–${batch.order.boxes}'
                    : '本次 ${batch.groups}组 · 接续编号 ${batch.nextNumber}',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant)),
          ] else
            Text(_sequential
                ? (_selectedProducts.isEmpty ? '请选择产品' : '所选产品已发送')
                : '请输入有效组数、起始编号，不超过剩余箱数。'),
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
                                            Align(
                                                alignment: Alignment.topLeft,
                                                child: ConstrainedBox(
                                                    constraints: BoxConstraints(
                                                        maxWidth: math.min(
                                                            400, 288 * scale)),
                                                    child: settings))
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
                                    onPressed: enabled &&
                                            _printer != null &&
                                            _printer!.isAvailable &&
                                            (_sequential
                                                ? _selectedProducts
                                                    .difference(
                                                        _submittedProducts)
                                                    .isNotEmpty
                                                : ready)
                                        ? () => _sequential
                                            ? _sendSequential()
                                            : _send(batch!)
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
      for (final e in batch.layout.textOverrides.entries)
        if (e.key != 'product' && e.key != 'number') e.key: e.value,
    };
String desktopLabelFontFamily(String id) => 'Microsoft YaHei';
Rect desktopLabelRect(DesktopLabelBatch batch, String key) {
  final r = batch.layout.elements[key]!;
  return r;
}

Rect desktopLabelContentRect(DesktopLabelBatch batch, String key, int column) {
  final offset = batch.page.offsetForColumn(column);
  return desktopLabelRect(batch, key).shift(
      Offset(offset.dx / batch.page.widthMm, offset.dy / batch.page.heightMm));
}

// The first row stays put. Only dependent rows inherit its horizontal span.
Rect desktopLabelAnchoredRect(
        Rect original, Rect anchors, String id, bool grouped) =>
    id == 'merchant' || grouped && (id == 'brand' || id == 'waybill')
        ? Rect.fromLTWH(
            anchors.left, original.top, anchors.width, original.height)
        : original;

/// Only the left paper edits the shared physical layout.
class DesktopLabelPreview extends StatefulWidget {
  const DesktopLabelPreview(
      {super.key,
      required this.batch,
      required this.group,
      this.onMove,
      this.singleLabel = false,
      this.onResize,
      this.onEdit,
      this.onSelect,
      this.onMoveEnd});
  final DesktopLabelBatch batch;
  final int group;
  final bool singleLabel;
  final void Function(String, Offset)? onMove;
  final void Function(String, double)? onResize;
  final ValueChanged<String>? onEdit, onSelect;
  final VoidCallback? onMoveEnd;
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
              widget.batch,
              widget.batch.numberAt(widget.group, 0) ??
                  widget.batch.startNumber)
          .entries) {
        if (entry.key == id) continue;
        final r = desktopLabelRect(widget.batch, entry.key);
        xs.addAll([r.left, r.center.dx, r.right]);
        ys.addAll([r.top, r.center.dy, r.bottom]);
      }
      (double, double?) axis(List<double> targets, List<double> anchors,
          double threshold, double low, double high) {
        final centerDelta = .5 - anchors[1];
        if (centerDelta.abs() <= threshold &&
            low + centerDelta >= .01 &&
            high + centerDelta <= .99) {
          return (centerDelta, .5);
        }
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

  TextStyle fittedStyle(
      String id, String value, String waybill, Size box, double ratio,
      {bool singleLine = false}) {
    final layout = widget.batch.layout;
    final grouped = layout.footerGrouped && id == 'brand';
    final alignment = layout.alignments[id] ?? 'center';
    final bold = layout.bold[id] ?? false;
    final base = DefaultTextStyle.of(context).style.copyWith(
        fontFamily: desktopLabelFontFamily(id),
        height: 1,
        color: Colors.black,
        fontWeight: bold ? FontWeight.bold : FontWeight.normal);
    var size = layout.fontSize(id) * ratio;
    var spacing = (layout.letterSpacings[id] ?? 0) * ratio;
    TextPainter measure(String text, double font, double tracking,
            {double maxWidth = double.infinity, String? family}) =>
        TextPainter(
            text: TextSpan(
                text: text,
                style: base.copyWith(
                    fontFamily: family,
                    fontSize: font,
                    letterSpacing: tracking)),
            textDirection: TextDirection.ltr)
          ..layout(maxWidth: maxWidth);
    final full = grouped ? value + waybill : value;
    for (; size > 1; size -= .25 * ratio) {
      final p = measure(full, size, spacing,
          maxWidth: grouped || singleLine ? double.infinity : box.width);
      final left = grouped ? measure(value, size, spacing) : null;
      final right = grouped
          ? measure(waybill, size, spacing,
              family: desktopLabelFontFamily('waybill'))
          : null;
      final measuredWidth = grouped
          ? left!.width + right!.width + 2 * PdfPageFormat.mm * ratio
          : p.width;
      final fits = measuredWidth <= box.width && p.height <= box.height;
      left?.dispose();
      right?.dispose();
      p.dispose();
      if (fits) break;
    }
    if (!grouped &&
        id == 'warehouse' &&
        alignment == 'center' &&
        !layout.letterSpacings.containsKey(id) &&
        !value.contains(String.fromCharCode(10)) &&
        value.runes.length > 1) {
      final p = measure(value, size, 0);
      if (p.width <= box.width) {
        spacing = (box.width - p.width) / value.runes.length;
      }
      p.dispose();
    }
    return base.copyWith(fontSize: size, letterSpacing: spacing);
  }

  TextPainter painter(String value, TextStyle style) => TextPainter(
      text: TextSpan(text: value, style: style),
      textDirection: TextDirection.ltr)
    ..layout();

  // Exclude trailing tracking from the last glyph selection box.
  // The actual first/last characters, not their element rectangle, are anchors.
  (double, double) glyphEdges(TextPainter p, String value, double spacing) {
    final firstLength = String.fromCharCode(value.runes.first).length;
    final lastLength = String.fromCharCode(value.runes.last).length;
    final first = p
        .getBoxesForSelection(
            TextSelection(baseOffset: 0, extentOffset: firstLength))
        .first;
    final last = p
        .getBoxesForSelection(TextSelection(
            baseOffset: value.length - lastLength, extentOffset: value.length))
        .last;
    return (first.left, last.right - spacing);
  }

  Rect headerAnchors(Map<String, String> texts, Size paper, int column) {
    final r = desktopLabelContentRect(widget.batch, 'warehouse', column);
    final value = texts['warehouse']!;
    if (value.isEmpty || value.contains('\n')) return r;
    final box = Size(r.width * paper.width, r.height * paper.height);
    final style = fittedStyle('warehouse', value, '', box,
        paper.width / (widget.batch.page.widthMm * PdfPageFormat.mm));
    final alignment = widget.batch.layout.alignments['warehouse'];
    final p = TextPainter(
        text: TextSpan(text: value, style: style),
        textDirection: TextDirection.ltr,
        textAlign: alignment == 'left'
            ? TextAlign.left
            : alignment == 'right'
                ? TextAlign.right
                : TextAlign.center)
      ..layout(maxWidth: box.width);
    final edges = glyphEdges(p, value, style.letterSpacing ?? 0);
    final inset = alignment == 'left'
        ? 0.0
        : alignment == 'right'
            ? box.width - p.width
            : (box.width - p.width) / 2;
    p.dispose();
    return Rect.fromLTWH(r.left + (inset + edges.$1) / paper.width, r.top,
        (edges.$2 - edges.$1) / paper.width, r.height);
  }

  Widget textElement(
      String id, String value, String waybill, Size box, double ratio) {
    final layout = widget.batch.layout;
    final grouped = layout.footerGrouped && id == 'brand';
    final alignment = layout.alignments[id] ?? 'center';
    var style = fittedStyle(id, value, waybill, box, ratio,
        singleLine: id == 'merchant' && !value.contains('\n'));
    final readableSingleLine = (style.fontSize ?? 0) >= 6 * ratio;
    if (id == 'merchant' && !readableSingleLine) {
      style = fittedStyle(id, value, waybill, box, ratio);
    }
    if (id == 'merchant' &&
        readableSingleLine &&
        value.runes.length > 1 &&
        !value.contains('\n')) {
      final plain = painter(value, style.copyWith(letterSpacing: 0));
      final unit = painter(value, style.copyWith(letterSpacing: 1));
      final a = glyphEdges(plain, value, 0);
      final b = glyphEdges(unit, value, 1);
      final slope = (b.$2 - b.$1) - (a.$2 - a.$1);
      final spacing =
          slope > 0 ? math.max(0.0, (box.width - (a.$2 - a.$1)) / slope) : 0.0;
      plain.dispose();
      unit.dispose();
      style = style.copyWith(letterSpacing: spacing);
      final p = painter(value, style);
      final edges = glyphEdges(p, value, spacing);
      final width = p.width, height = p.height;
      p.dispose();
      return Stack(clipBehavior: Clip.none, children: [
        Positioned(
            left: -edges.$1,
            top: (box.height - height) / 2,
            width: width,
            child: Text(value,
                textScaler: TextScaler.noScaling,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: style))
      ]);
    }
    final align = alignment == 'left'
        ? Alignment.centerLeft
        : alignment == 'right'
            ? Alignment.centerRight
            : Alignment.center;
    return Align(
        alignment: align,
        child: grouped
            ? Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text(value, textScaler: TextScaler.noScaling, style: style),
                Text(waybill,
                    textScaler: TextScaler.noScaling,
                    style: style.copyWith(
                        fontFamily: desktopLabelFontFamily('waybill')))
              ])
            : Text(value,
                textScaler: TextScaler.noScaling,
                textAlign: alignment == 'left'
                    ? TextAlign.left
                    : alignment == 'right'
                        ? TextAlign.right
                        : TextAlign.center,
                style: style));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final page = widget.batch.page;
    Widget
        label(int? number, int side) =>
            Expanded(child: LayoutBuilder(builder: (context, bounds) {
              final width = bounds.maxWidth,
                  height = width * page.heightMm / page.widthMm;
              final editable = side == 0 && widget.onMove != null;
              final texts = number == null
                  ? <String, String>{}
                  : desktopLabelTexts(widget.batch, number);
              final anchors = texts.isEmpty
                  ? null
                  : headerAnchors(
                      texts, Size(width, height), side % page.columns);
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (page.rows == 1 || widget.singleLabel)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                              widget.singleLabel
                                  ? '${page.widthMm.toStringAsFixed(0)} mm'
                                  : side == 0
                                      ? '左标签'
                                      : '右标签',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall)),
                    SizedBox(
                        key: ValueKey('label-paper-$side'),
                        height: height,
                        child: DecoratedBox(
                            decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(
                                    color: editable
                                        ? colors.primary
                                        : colors.outlineVariant)),
                            child: number == null
                                ? const Center(
                                    child: Text('空白',
                                        style:
                                            TextStyle(color: Colors.black54)))
                                : Stack(clipBehavior: Clip.hardEdge, children: [
                                    for (final e in texts.entries.where((e) =>
                                        !widget.batch.layout.footerGrouped ||
                                        e.key != 'waybill'))
                                      (() {
                                        final original =
                                            desktopLabelContentRect(
                                                widget.batch,
                                                e.key,
                                                side % page.columns);
                                        final r = desktopLabelAnchoredRect(
                                            original,
                                            anchors!,
                                            e.key,
                                            widget.batch.layout.footerGrouped);
                                        return Positioned(
                                            left: r.left * width,
                                            top: r.top * height,
                                            width: r.width * width,
                                            height: r.height * height,
                                            child: Focus(
                                                canRequestFocus: editable,
                                                onFocusChange: (focused) {
                                                  if (focused) {
                                                    setState(
                                                        () => active = e.key);
                                                    widget.onSelect
                                                        ?.call(e.key);
                                                  }
                                                },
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
                                                  final step = HardwareKeyboard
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
                                                  widget.onMoveEnd?.call();
                                                  return KeyEventResult.handled;
                                                },
                                                child: Builder(
                                                    builder: (c) => Listener(
                                                        onPointerDown: editable
                                                            ? (_) {
                                                                setState(() =>
                                                                    active =
                                                                        e.key);
                                                                widget.onSelect
                                                                    ?.call(
                                                                        e.key);
                                                              }
                                                            : null,
                                                        onPointerSignal:
                                                            (event) {
                                                          if (editable &&
                                                              active == e.key &&
                                                              event
                                                                  is PointerScrollEvent &&
                                                              widget.onResize !=
                                                                  null) {
                                                            GestureBinding
                                                                .instance
                                                                .pointerSignalResolver
                                                                .register(
                                                                    event,
                                                                    (_) => widget
                                                                            .onResize!(
                                                                        e.key,
                                                                        event.scrollDelta.dy <
                                                                                0
                                                                            ? 1
                                                                            : -1));
                                                          }
                                                        },
                                                        child: MouseRegion(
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
                                                                    onTap:
                                                                        editable
                                                                            ? () {
                                                                                Focus.of(c).requestFocus();
                                                                                setState(() => active = e.key);
                                                                                widget.onSelect?.call(e.key);
                                                                              }
                                                                            : null,
                                                                    onDoubleTap: editable &&
                                                                            widget.onEdit !=
                                                                                null
                                                                        ? () => widget.onEdit!(e
                                                                            .key)
                                                                        : null,
                                                                    onPanStart:
                                                                        editable
                                                                            ? (d) {
                                                                                pointerStart = d.globalPosition;
                                                                                dragOrigin = original;
                                                                                setState(() => active = e.key);
                                                                                widget.onSelect?.call(e.key);
                                                                              }
                                                                            : null,
                                                                    onPanUpdate:
                                                                        editable
                                                                            ? (d) {
                                                                                final delta = d.globalPosition - pointerStart!;
                                                                                move(e.key, Offset(delta.dx / width, delta.dy / height), Size(width, height));
                                                                              }
                                                                            : null,
                                                                    onPanEnd:
                                                                        editable
                                                                            ? (_) {
                                                                                finish();
                                                                                widget.onMoveEnd?.call();
                                                                              }
                                                                            : null,
                                                                    onPanCancel:
                                                                        editable
                                                                            ? () {
                                                                                finish();
                                                                                widget.onMoveEnd?.call();
                                                                              }
                                                                            : null,
                                                                    child: DecoratedBox(
                                                                        decoration:
                                                                            BoxDecoration(border: editable && active == e.key ? Border.all(color: colors.primary) : null),
                                                                        child: LayoutBuilder(builder: (c, b) => textElement(e.key, e.value, texts['waybill'] ?? '', Size(b.maxWidth, b.maxHeight), width / (page.widthMm * PdfPageFormat.mm))))))))));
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
                                                  color: colors.primary)))
                                  ])))
                  ]);
            }));
    final result = LayoutBuilder(builder: (context, bounds) {
      if (widget.singleLabel) {
        return Row(children: [
          RotatedBox(
              quarterTurns: 3,
              child: Text('${page.heightMm.toStringAsFixed(0)} mm',
                  style: Theme.of(context).textTheme.bodySmall)),
          const SizedBox(width: 8),
          label(widget.batch.numberAt(widget.group, 0), 0)
        ]);
      }
      final widthMm = page.sheetWidth +
          (page.columns - 1) * (widget.batch.gapMm - page.columnGapMm);
      final ratio = bounds.maxWidth / widthMm;
      return Padding(
          padding: EdgeInsets.fromLTRB(page.leftMm * ratio, page.topMm * ratio,
              page.rightMm * ratio, page.bottomMm * ratio),
          child: Column(children: [
            for (var row = 0; row < page.rows; row++) ...[
              if (row > 0) SizedBox(height: page.rowGapMm * ratio),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var col = 0; col < page.columns; col++) ...[
                  if (col > 0) SizedBox(width: widget.batch.gapMm * ratio),
                  label(
                      widget.batch
                          .numberAt(widget.group, row * page.columns + col),
                      row * page.columns + col)
                ]
              ])
            ]
          ]));
    });
    return widget.singleLabel
        ? Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: result))
        : result;
  }
}

class DesktopLabelPageDialog extends StatefulWidget {
  const DesktopLabelPageDialog(
      {super.key, required this.page, this.batch, this.onChanged});
  final DesktopLabelPage page;
  final DesktopLabelBatch? batch;
  final ValueChanged<DesktopLabelPage>? onChanged;
  @override
  State<DesktopLabelPageDialog> createState() => _DesktopLabelPageDialogState();
}

class _DesktopLabelPageDialogState extends State<DesktopLabelPageDialog> {
  static const fields = [
    'leftHorizontalMm',
    'leftVerticalMm',
    'rightHorizontalMm',
    'rightVerticalMm'
  ];
  late final values = {
    for (final key in fields) key: widget.page.toJson()[key].toString()
  };
  late DesktopLabelPage lastValid = widget.page;
  DesktopLabelPage? get draft {
    final parsed = <String, double>{};
    for (final key in fields) {
      final value = double.tryParse(values[key]!);
      if (value == null || !value.isFinite || value.abs() > 100) return null;
      parsed[key] = value;
    }
    return DesktopLabelPage.fromJson({...widget.page.toJson(), ...parsed});
  }

  void changed(String key, String value) {
    setState(() => values[key] = value);
    final next = draft;
    if (next != null) {
      setState(() => lastValid = next);
      widget.onChanged?.call(next);
    }
  }

  DesktopLabelBatch get preview {
    final original = widget.batch;
    return DesktopLabelBatch(
        order: original?.order ??
            const DesktopLabelOrder(
                id: 0,
                merchant: '华南RDC',
                waybill: '1719034',
                productCode: '72067',
                boxes: 2),
        groups: 1,
        startNumber: original?.startNumber ?? 1,
        continuousNumbering: original?.continuousNumbering ?? true,
        showProductCode: original?.showProductCode ?? true,
        gapMm: original?.gapMm ?? lastValid.columnGapMm,
        layout: (original?.layout ?? DesktopLabelLayout.defaults)
            .copyWith(page: lastValid));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('标签位置'),
          content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final side in ['left', 'right']) ...[
                            if (side == 'right') const SizedBox(width: 16),
                            Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                  Text(side == 'left' ? '左标签' : '右标签',
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall),
                                  for (final axis in [
                                    'Horizontal',
                                    'Vertical'
                                  ]) ...[
                                    const SizedBox(height: 12),
                                    TextFormField(
                                        key: ValueKey(
                                            'label-page-$side${axis}Mm'),
                                        initialValue: values['$side${axis}Mm'],
                                        keyboardType: const TextInputType
                                            .numberWithOptions(
                                            decimal: true, signed: true),
                                        decoration: InputDecoration(
                                            labelText: axis == 'Horizontal'
                                                ? '水平'
                                                : '垂直',
                                            suffixText: 'mm'),
                                        onChanged: (value) =>
                                            changed('$side${axis}Mm', value)),
                                  ],
                                ])),
                          ],
                        ]),
                    const SizedBox(height: 16),
                    if (draft == null)
                      Text('请输入 -100 到 100 之间的数字；未完成输入不改变预览。',
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    DesktopLabelPreview(batch: preview, group: 0),
                    const SizedBox(height: 8),
                  ]))),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消')),
            FilledButton(
                key: const ValueKey('label-page-save'),
                onPressed:
                    draft == null ? null : () => Navigator.pop(context, draft),
                child: const Text('确定')),
          ]);
}
