import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:qrscan_windows/services/qr_parser.dart';

import 'desktop_order_labels.dart';
import 'desktop_supplement_layout.dart';

/// A print-only representation: never rewrites the stored date batch.
String desktopSupplementDate(String value) {
  final text = value.trim().replaceAll(RegExp(r'\s+'), '').replaceAll('。', '.');
  final separated =
      RegExp(r'^(\d{4})[.\-/年](\d{1,2})[.\-/月](\d{1,2})日?$').firstMatch(text);
  final compact = RegExp(r'^\d{8}$').hasMatch(text);
  if (separated == null && !compact) {
    throw const FormatException('日期批号无法转换，请使用年.月.日或8位年月日');
  }
  final year = int.parse(separated?.group(1) ?? text.substring(0, 4));
  final month = int.parse(separated?.group(2) ?? text.substring(4, 6));
  final day = int.parse(separated?.group(3) ?? text.substring(6, 8));
  final date = DateTime.utc(year, month, day);
  if (year < 1 || date.year != year || date.month != month || date.day != day) {
    throw const FormatException('日期批号无效，请核对年月日');
  }
  return '${year.toString().padLeft(4, '0')}'
      '${month.toString().padLeft(2, '0')}${day.toString().padLeft(2, '0')}';
}

class DesktopSupplementLabel {
  DesktopSupplementLabel(
      {required String productCode,
      required String actualBatch,
      required String dateBatch,
      required String serial})
      : productCode = productCode.trim().toUpperCase(),
        actualBatch = actualBatch.trim().toUpperCase(),
        dateText = desktopSupplementDate(dateBatch),
        serial = serial.trim() {
    if (!RegExp(r'^[A-Z0-9]{1,10}$').hasMatch(this.productCode)) {
      throw const FormatException('请核对产品编码（1至10位字母或数字）');
    }
    if (!RegExp(r'^[A-Z0-9]{7}$').hasMatch(this.actualBatch)) {
      throw const FormatException('批号需为7位字母或数字');
    }
    if (!RegExp(r'^\d{10}$').hasMatch(this.serial)) {
      throw const FormatException('流水号需为10位数字');
    }
  }
  final String productCode, actualBatch, dateText, serial;
  String get productText => productCode.padLeft(7, '0');
  String get content => QrParser.buildRecords(
          prefix: productCode,
          serialSeed: serial,
          batch: actualBatch,
          suffix: '31',
          count: 1,
          randomTailEnabled: false)
      .records
      .single
      .content;
  static const pageFormat =
      PdfPageFormat(40 * PdfPageFormat.mm, 30 * PdfPageFormat.mm, marginAll: 0);
  // Physical coordinates in mm, shared by widget preview and PDF.
  static const qrRect = Rect.fromLTWH(9, 0, 22, 22);
  Map<String, (String, Rect)> get texts => {
        'serial': (serial, const Rect.fromLTWH(2, 22.5, 18, 3)),
        'date': (dateText, const Rect.fromLTWH(21, 22.5, 17, 3)),
        'product': (productText, const Rect.fromLTWH(2, 25.8, 18, 3)),
        'batch': (actualBatch, const Rect.fromLTWH(21, 25.8, 17, 3)),
      };
}

Future<Uint8List> buildDesktopSupplementLabelPdf(DesktopSupplementLabel label,
    {Uint8List? fontBytes, DesktopSupplementLayout? layout}) async {
  final template = layout ??
      DesktopSupplementLayout(page: const DesktopLabelPage(columns: 1));
  template.validate();
  final font = pw.Font.ttf(
      ByteData.sublistView(fontBytes ?? await loadDesktopLabelFont()));
  final document = pw.Document();
  final metrics = font.getFont(pw.Context(document: document.document));
  for (final e in label.texts.entries) {
    final size = template.fontSize(e.key), rect = template.elements[e.key]!;
    if (metrics.stringMetrics(e.value.$1).advanceWidth * size >
            rect.width * PdfPageFormat.mm ||
        size * 1.2 > rect.height * PdfPageFormat.mm) {
      throw FormatException(
          '${DesktopSupplementLayout.names[e.key]}放不下，请增大元素或减小字号');
    }
  }
  pw.Widget positioned(Rect r, pw.Widget child) => pw.Positioned(
      left: r.left * PdfPageFormat.mm,
      top: r.top * PdfPageFormat.mm,
      child: pw.SizedBox(
          width: r.width * PdfPageFormat.mm,
          height: r.height * PdfPageFormat.mm,
          child: child));
  document.addPage(pw.Page(
      pageFormat: template.format,
      margin: const pw.EdgeInsets.all(0),
      build: (_) => pw.Stack(fit: pw.StackFit.expand, children: [
            for (var column = 0; column < template.page.columns; column++) ...[
              positioned(
                  template.rect('qr', column),
                  pw.Padding(
                      padding: const pw.EdgeInsets.all(2 * PdfPageFormat.mm),
                      child: pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(),
                          data: label.content,
                          drawText: false))),
              for (final item in label.texts.entries)
                positioned(
                    template.rect(item.key, column),
                    pw.Align(
                        alignment: pw.Alignment.centerLeft,
                        child: pw.Text(item.value.$1,
                            style: pw.TextStyle(
                                font: font,
                                fontSize: template.fontSize(item.key))))),
            ],
          ])));
  return document.save();
}

Future<void> showDesktopSupplementLabels(BuildContext context,
        {required String productCode,
        required String actualBatch,
        required String dateBatch,
        DesktopLabelServices? services}) =>
    showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => DesktopSupplementLabelsDialog(
            productCode: productCode,
            actualBatch: actualBatch,
            dateBatch: dateBatch,
            services: services));

class DesktopSupplementLabelsDialog extends StatefulWidget {
  const DesktopSupplementLabelsDialog(
      {super.key,
      required this.productCode,
      required this.actualBatch,
      required this.dateBatch,
      this.services});
  final String productCode, actualBatch, dateBatch;
  final DesktopLabelServices? services;
  @override
  State<DesktopSupplementLabelsDialog> createState() =>
      _DesktopSupplementLabelsDialogState();
}

class _DesktopSupplementLabelsDialogState
    extends State<DesktopSupplementLabelsDialog> {
  final _serial = TextEditingController();
  final _focus = FocusNode();
  late final _services = widget.services ?? DesktopLabelServices();
  List<Printer> _printers = [];
  Printer? _printer;
  DesktopSupplementLabel? _label;
  bool _loading = true, _busy = false;
  String? _error, _notice;
  DesktopSupplementLayout _layout = DesktopSupplementLayout();
  bool _editing = false;
  String _selected = 'qr';
  Future<void> _layoutWrite = Future<void>.value();
  final _schemes = <String, DesktopSupplementLayout>{};
  String? _activeScheme;
  Map<String, Object?> _snapshot(DesktopSupplementLayout layout,
          Map<String, DesktopSupplementLayout> schemes, String? active) =>
      {
        ...layout.toJson(),
        'activeScheme': active,
        'schemes': {for (final e in schemes.entries) e.key: e.value.toJson()},
      };
  final _toolControllers = <String, TextEditingController>{};
  final _toolFocus = <String, FocusNode>{};
  TextEditingController _toolController(String id, double value) {
    final controller = _toolControllers.putIfAbsent(
        id, () => TextEditingController(text: value.toStringAsFixed(2)));
    final focus = _toolFocus.putIfAbsent(id, FocusNode.new);
    if (!focus.hasFocus && double.tryParse(controller.text) != value) {
      controller.text = value.toStringAsFixed(2);
    }
    return controller;
  }

  void _setLayout(DesktopSupplementLayout next) {
    try {
      next.validate();
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    setState(() {
      _layout = next;
      _error = null;
      _notice = null;
    });
    final snapshot = jsonEncode(_snapshot(next, _schemes, _activeScheme));
    _layoutWrite = _layoutWrite.then((_) async {
      try {
        await _services.layoutStore
            .write(DesktopSupplementLayout.storeKey, snapshot);
      } catch (_) {
        if (mounted && identical(_layout, next)) {
          setState(() => _error = '标签属性保存失败，本次修改仍保留');
        }
      }
    });
  }

  Future<String?> _nameScheme({String? initial}) async {
    return showDialog<String>(
        context: context,
        builder: (_) => _SupplementSchemeNameDialog(
            initial: initial,
            existing: _schemes.keys.toSet(),
            allowedExisting: initial));
  }

  Future<void> _commitSchemes(Map<String, DesktopSupplementLayout> schemes,
      String? active, DesktopSupplementLayout layout, String notice) async {
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _layoutWrite;
      // One atomic preference document contains the current layout and all named schemes.
      await _services.layoutStore.write(DesktopSupplementLayout.storeKey,
          jsonEncode(_snapshot(layout, schemes, active)));
      if (!mounted) return;
      setState(() {
        _schemes
          ..clear()
          ..addAll(schemes);
        _activeScheme = active;
        _layout = layout;
        _error = null;
        _notice = notice;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '方案保存失败，原方案与当前排版保留，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveScheme({bool asNew = false}) async {
    if (_busy || _loading) return;
    final name =
        asNew || _activeScheme == null ? await _nameScheme() : _activeScheme;
    if (name == null || !mounted) return;
    await _commitSchemes(
        {..._schemes, name: _layout}, name, _layout, '方案已保存：$name');
  }

  Future<void> _renameScheme() async {
    final old = _activeScheme;
    if (old == null || _busy) return;
    final name = await _nameScheme(initial: old);
    if (name == null || name == old || !mounted) return;
    final schemes = Map<String, DesktopSupplementLayout>.of(_schemes);
    final saved = schemes.remove(old)!;
    schemes[name] = saved;
    await _commitSchemes(schemes, name, _layout, '方案已重命名：$name');
  }

  Future<void> _deleteScheme() async {
    final name = _activeScheme;
    if (name == null || _busy) return;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('删除排版方案？'),
                content: Text('删除“$name”？当前排版和补码输入会保留。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('删除方案'))
                ]));
    if (confirmed != true || !mounted) return;
    final schemes = Map<String, DesktopSupplementLayout>.of(_schemes)
      ..remove(name);
    await _commitSchemes(schemes, null, _layout, '方案已删除：$name');
  }

  void _selectScheme(String? name) {
    if (_busy || _loading) return;
    _activeScheme = name == '' ? null : name;
    _setLayout(_activeScheme == null
        ? DesktopSupplementLayout()
        : _schemes[_activeScheme]!);
  }

  Widget _schemeTools() =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KeyedSubtree(
            key: const ValueKey('supplement-schemes'),
            child: DropdownButtonFormField<String>(
                key: ValueKey(
                    'supplement-scheme-${_activeScheme ?? ''}-${_schemes.keys.join('|')}'),
                initialValue: _activeScheme ?? '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: '排版方案'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('默认方案')),
                  for (final name in _schemes.keys)
                    DropdownMenuItem(
                        value: name,
                        child: Text(name, overflow: TextOverflow.ellipsis))
                ],
                onChanged: _busy || _loading ? null : _selectScheme)),
        Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                  onPressed: _busy || _loading ? null : () => _saveScheme(),
                  child: const Text('保存方案')),
              TextButton(
                  onPressed:
                      _busy || _loading ? null : () => _saveScheme(asNew: true),
                  child: const Text('另存方案')),
              PopupMenuButton<String>(
                  tooltip: '方案管理',
                  enabled: !_busy && !_loading,
                  onSelected: (action) {
                    if (action == 'rename') {
                      _renameScheme();
                    } else if (action == 'delete') {
                      _deleteScheme();
                    } else {
                      _setLayout(DesktopSupplementLayout());
                    }
                  },
                  itemBuilder: (_) => [
                        PopupMenuItem(
                            value: 'rename',
                            enabled: _activeScheme != null,
                            child: const Text('重命名方案')),
                        PopupMenuItem(
                            value: 'delete',
                            enabled: _activeScheme != null,
                            child: const Text('删除排版方案')),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                            value: 'reset', child: Text('恢复默认')),
                      ],
                  icon: const Icon(Icons.more_horiz, size: 20)),
            ]),
      ]);

  Future<void> _properties() async {
    final next = await showDialog<DesktopSupplementLayout>(
        context: context,
        builder: (_) => DesktopSupplementPropertiesDialog(
            layout: _layout,
            preview: _label == null
                ? null
                : (layout) => DesktopSupplementLabelPreview(
                    label: _label!, layout: layout)));
    if (next != null && mounted) _setLayout(next);
  }

  Widget _elementTools() {
    final rect = _layout.elements[_selected]!;
    final values = {
      'x': rect.left,
      'y': rect.top,
      'width': rect.width,
      'height': rect.height,
      if (_selected != 'qr') 'font': _layout.fontSize(_selected)
    };
    const titles = {
      'x': '水平位置',
      'y': '垂直位置',
      'width': '元素宽',
      'height': '元素高',
      'font': '字号'
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(
          key: ValueKey('supplement-selected-$_selected'),
          initialValue: _selected,
          decoration: const InputDecoration(labelText: '编辑元素'),
          items: [
            for (final e in DesktopSupplementLayout.names.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value))
          ],
          onChanged:
              _busy ? null : (id) => setState(() => _selected = id ?? 'qr')),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in values.entries)
          SizedBox(
              width: 106,
              child: TextFormField(
                  key: ValueKey('supplement-element-$_selected-${e.key}'),
                  controller: _toolController('$_selected-${e.key}', e.value),
                  focusNode: _toolFocus['$_selected-${e.key}'],
                  enabled: !_busy,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText: titles[e.key],
                      suffixText: e.key == 'font' ? 'pt' : 'mm'),
                  onChanged: (raw) {
                    final v = double.tryParse(raw);
                    if (v == null || !v.isFinite) {
                      setState(() => _error = '请输入有效数字');
                      return;
                    }
                    final r = _layout.elements[_selected]!;
                    if (e.key == 'font') {
                      _setLayout(_layout
                          .copyWith(fonts: {..._layout.fonts, _selected: v}));
                      return;
                    }
                    final width = e.key == 'width' ||
                            _selected == 'qr' && e.key == 'height'
                        ? v
                        : r.width;
                    final height = e.key == 'height' ||
                            _selected == 'qr' && e.key == 'width'
                        ? v
                        : r.height;
                    _setLayout(_layout.copyWith(elements: {
                      ..._layout.elements,
                      _selected: Rect.fromLTWH(e.key == 'x' ? v : r.left,
                          e.key == 'y' ? v : r.top, width, height)
                    }));
                  })),
      ]),
      const SizedBox(height: 8),
    ]);
  }

  @override
  void initState() {
    super.initState();
    _loadPrinters();
  }

  @override
  void dispose() {
    _serial.dispose();
    _focus.dispose();
    for (final controller in _toolControllers.values) {
      controller.dispose();
    }
    for (final focus in _toolFocus.values) {
      focus.dispose();
    }
    super.dispose();
  }

  Future<void> _loadPrinters() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final printers = (await _services.listPrinters())
          .where((p) => p.url.isNotEmpty)
          .toList();
      final saved = await _services.layoutStore.read('order_label_printer');
      final savedLayout =
          await _services.layoutStore.read(DesktopSupplementLayout.storeKey);
      DesktopSupplementLayout? template;
      String? layoutError;
      if (savedLayout != null) {
        try {
          final json = jsonDecode(savedLayout) as Map<String, dynamic>;
          template = DesktopSupplementLayout.fromJson(json);
          final schemes = <String, DesktopSupplementLayout>{};
          for (final e in (json['schemes'] as Map? ?? {}).entries) {
            final name = e.key as String;
            if (name.trim().isEmpty || name.length > 40) {
              throw const FormatException('方案名称无效');
            }
            schemes[name] = DesktopSupplementLayout.fromJson(
                Map<String, dynamic>.from(e.value as Map));
          }
          if (mounted) {
            _schemes
              ..clear()
              ..addAll(schemes);
            final active = json['activeScheme'] as String?;
            _activeScheme = schemes.containsKey(active) ? active : null;
          }
        } catch (_) {
          layoutError = '已保存的标签属性无效，已使用默认布局';
        }
      }
      Printer? selected;
      if (saved != null) {
        final data = jsonDecode(saved) as Map<String, dynamic>;
        final url = data['url'] as String? ?? '';
        if (url.isNotEmpty) {
          selected = printers.where((p) => p.url == url).firstOrNull;
          if (selected == null) {
            selected = Printer(
                url: url,
                name: data['name'] as String? ?? url,
                isAvailable: false);
            printers.add(selected);
          }
        }
      }
      selected ??=
          printers.where((p) => p.isDefault && p.isAvailable).firstOrNull;
      if (!mounted) return;
      setState(() {
        _printers = printers;
        _printer = selected;
        if (template != null) _layout = template;
        if (layoutError != null) _error = layoutError;
        if (printers.isEmpty) {
          _error = '未找到打印机，请连接后重试';
        } else if (selected != null && !selected.isAvailable) {
          _error = '已保存的打印机不可用，请重新选择';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _error = '打印机或设置读取失败，请重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _choosePrinter(Printer? printer) async {
    if (printer == null) return;
    setState(() {
      _printer = printer;
      _error = null;
      _notice = null;
    });
    try {
      await _services.layoutStore.write('order_label_printer',
          jsonEncode({'url': printer.url, 'name': printer.name}));
    } catch (_) {
      if (mounted) setState(() => _error = '打印机选择未能保存，本次仍可打印');
    }
  }

  void _preview({bool validate = false}) {
    DesktopSupplementLabel? label;
    String? error;
    try {
      if (validate || _serial.text.length == 10) {
        label = DesktopSupplementLabel(
            productCode: widget.productCode,
            actualBatch: widget.actualBatch,
            dateBatch: widget.dateBatch,
            serial: _serial.text);
      }
    } on FormatException catch (e) {
      error = e.message;
    }
    setState(() {
      _label = label;
      _error = error;
      _notice = null;
    });
  }

  Future<void> _print() async {
    if (_busy || _loading) return;
    _preview(validate: true);
    final label = _label, printer = _printer;
    if (label == null) {
      _focus.requestFocus();
      return;
    }
    if (printer == null || !printer.isAvailable) {
      setState(() => _error = '请选择可用的打印机');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final font = await _services.fontLoader();
      final pdf = await buildDesktopSupplementLabelPdf(label,
          fontBytes: font, layout: _layout);
      final ok = await _services.printDocument(
          printer, (_) async => pdf, _layout.format);
      if (!mounted) return;
      setState(() {
        if (ok) {
          _notice = '已提交打印：${label.serial}';
        } else {
          _error = '打印未完成，输入已保留，可重试';
        }
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '打印失败，输入已保留，请检查打印机后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final enabled = !_busy && !_loading;
    Widget section(IconData icon, String title, List<Widget> children) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(icon, size: 18, color: colors.primary),
            const SizedBox(width: 8),
            Expanded(
                child:
                    Text(title, style: Theme.of(context).textTheme.titleSmall))
          ]),
          const SizedBox(height: 14),
          ...children,
        ]);
    final settings = Container(
        key: const ValueKey('supplement-studio-settings'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.outlineVariant)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          section(Icons.qr_code_outlined, '补码', [
            Text('${widget.productCode} · ${widget.actualBatch}'),
            const SizedBox(height: 4),
            Text(widget.dateBatch,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant)),
            const SizedBox(height: 14),
            TextField(
                key: const ValueKey('supplement-serial'),
                controller: _serial,
                focusNode: _focus,
                autofocus: true,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10)
                ],
                decoration: const InputDecoration(labelText: '流水号'),
                onChanged: (_) => _preview(),
                onSubmitted: (_) => _preview(validate: true)),
          ]),
          const Divider(height: 24),
          section(Icons.layers_outlined, '布局方案', [_schemeTools()]),
          const Divider(height: 24),
          section(Icons.print_outlined, '打印设备', [
            DropdownButtonFormField<Printer>(
                key: ValueKey(_printer?.url),
                initialValue: _printer,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '打印机'),
                items: [
                  for (final p in _printers)
                    DropdownMenuItem(
                        value: p,
                        child: Text('${p.name}${p.isAvailable ? '' : '（不可用）'}',
                            overflow: TextOverflow.ellipsis))
                ],
                onChanged: enabled ? _choosePrinter : null),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              TextButton.icon(
                  onPressed:
                      enabled && _printer != null && _printer!.isAvailable
                          ? () async {
                              try {
                                await _services.printerProperties(_printer!);
                              } catch (_) {
                                if (mounted) {
                                  setState(() => _error = '打印机属性打开失败，请重试');
                                }
                              }
                            }
                          : null,
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  label: const Text('打印机属性')),
              IconButton(
                  tooltip: '刷新打印机',
                  onPressed: enabled ? _loadPrinters : null,
                  icon: const Icon(Icons.refresh, size: 20)),
            ]),
          ]),
        ]));
    final canvas = Container(
        key: const ValueKey('supplement-studio-preview'),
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
                Text(_editing ? '标签编辑' : '标签预览',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600)),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      key: const ValueKey('supplement-edit'),
                      tooltip: '编辑标签',
                      isSelected: _editing,
                      iconSize: 19,
                      onPressed: enabled && !_editing
                          ? () => setState(() => _editing = true)
                          : null,
                      icon: const Icon(Icons.edit_outlined)),
                  IconButton(
                      key: const ValueKey('supplement-properties'),
                      tooltip: '标签属性',
                      iconSize: 19,
                      onPressed: enabled ? _properties : null,
                      icon: const Icon(Icons.tune)),
                  IconButton(
                      key: const ValueKey('supplement-lock'),
                      tooltip: '锁定标签',
                      isSelected: !_editing,
                      iconSize: 19,
                      onPressed: !_busy && _editing
                          ? () => setState(() => _editing = false)
                          : null,
                      icon: Icon(_editing
                          ? Icons.lock_open_rounded
                          : Icons.lock_outline_rounded)),
                ]),
              ]),
          const SizedBox(height: 12),
          Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
              decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14)),
              child: _label == null
                  ? const SizedBox(
                      height: 180, child: Center(child: Text('暂无标签')))
                  : Center(
                      child: ConstrainedBox(
                          constraints:
                              BoxConstraints(maxWidth: _editing ? 360 : 560),
                          child: DesktopSupplementLabelPreview(
                              label: _label!,
                              layout: _layout,
                              singleLabel: _editing,
                              selected: _editing ? _selected : null,
                              onSelect: _editing
                                  ? (id) => setState(() => _selected = id)
                                  : null,
                              onMove: enabled && _editing
                                  ? (id, delta) =>
                                      _setLayout(_layout.move(id, delta))
                                  : null,
                              onResize: enabled && _editing
                                  ? (id, delta) =>
                                      _setLayout(_layout.resize(id, delta))
                                  : null)))),
          const SizedBox(height: 8),
          Text(
              '${_layout.page.widthMm.toStringAsFixed(0)} × ${_layout.page.heightMm.toStringAsFixed(0)} mm',
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant)),
          if (_editing) ...[const Divider(height: 24), _elementTools()],
        ]));
    return PopScope(
        canPop: !_busy,
        child: Dialog(
            insetPadding: const EdgeInsets.all(16),
            backgroundColor: colors.surface,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            child: ConstrainedBox(
                key: const ValueKey('supplement-panel'),
                constraints: BoxConstraints(
                    maxWidth: 1120, maxHeight: math.min(780, 650 * scale)),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 14),
                          child: Text('补码打印',
                              style: Theme.of(context).textTheme.titleMedium)),
                      const Divider(height: 1),
                      Expanded(child: LayoutBuilder(builder: (context, bounds) {
                        final wide = bounds.maxWidth - 40 >= 900 * scale;
                        return ScrollConfiguration(
                            behavior: _editing
                                ? ScrollConfiguration.of(context)
                                    .copyWith(dragDevices: const {})
                                : ScrollConfiguration.of(context),
                            child: SingleChildScrollView(
                                key: const ValueKey('supplement-studio-scroll'),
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
                                                child: settings),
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
                                                    child: settings)),
                                          ])));
                      })),
                      if (_error != null || _notice != null)
                        Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 8),
                            child: Semantics(
                                liveRegion: true,
                                child: Text(_error ?? _notice!,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                            color: _error == null
                                                ? colors.onSurfaceVariant
                                                : colors.error)))),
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
                                TextButton(
                                    onPressed: _busy
                                        ? null
                                        : () => Navigator.pop(context),
                                    child: const Text('关闭')),
                                OutlinedButton(
                                    key: const ValueKey('supplement-next'),
                                    onPressed: _busy
                                        ? null
                                        : () {
                                            _serial.clear();
                                            _preview();
                                            _focus.requestFocus();
                                          },
                                    child: const Text('下一张')),
                                FilledButton.icon(
                                    key: const ValueKey('supplement-print'),
                                    onPressed: enabled &&
                                            _label != null &&
                                            _printer != null &&
                                            _printer!.isAvailable
                                        ? _print
                                        : null,
                                    icon: const Icon(Icons.print_outlined,
                                        size: 18),
                                    label: Text(_busy ? '打印中…' : '打印')),
                              ])),
                    ]))));
  }
}

class _SupplementSchemeNameDialog extends StatefulWidget {
  const _SupplementSchemeNameDialog(
      {this.initial, required this.existing, this.allowedExisting});
  final String? initial, allowedExisting;
  final Set<String> existing;
  @override
  State<_SupplementSchemeNameDialog> createState() =>
      _SupplementSchemeNameDialogState();
}

class _SupplementSchemeNameDialogState
    extends State<_SupplementSchemeNameDialog> {
  late final controller = TextEditingController(text: widget.initial ?? '');
  String? error;
  void save() {
    final name = controller.text.trim();
    if (name.isEmpty ||
        name.length > 40 ||
        name == '默认方案' ||
        name == '默认 / 当前排版' ||
        widget.existing.contains(name) && name != widget.allowedExisting) {
      setState(() => error = '方案名称须为1至40字，且不能重复');
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
          title: const Text('方案名称'),
          content: SizedBox(
              width: 320,
              child: TextField(
                  key: const ValueKey('supplement-scheme-name'),
                  controller: controller,
                  autofocus: true,
                  decoration:
                      InputDecoration(labelText: '名称', errorText: error),
                  onSubmitted: (_) => save())),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消')),
            FilledButton(
                key: const ValueKey('supplement-scheme-name-save'),
                onPressed: save,
                child: const Text('确定')),
          ]);
}

class DesktopSupplementLabelPreview extends StatelessWidget {
  const DesktopSupplementLabelPreview(
      {super.key,
      required this.label,
      this.layout,
      this.singleLabel = false,
      this.selected,
      this.onSelect,
      this.onMove,
      this.onResize});
  final DesktopSupplementLabel label;
  final DesktopSupplementLayout? layout;
  final bool singleLabel;
  final String? selected;
  final ValueChanged<String>? onSelect;
  final void Function(String, Offset)? onMove, onResize;
  @override
  Widget build(BuildContext context) {
    final template = layout ??
        DesktopSupplementLayout(page: const DesktopLabelPage(columns: 1));
    final width =
        singleLabel ? template.page.widthMm : template.page.sheetWidth;
    final height =
        singleLabel ? template.page.heightMm : template.page.sheetHeight;
    return AspectRatio(
        aspectRatio: width / height,
        child: LayoutBuilder(builder: (context, c) {
          final unit = c.maxWidth / width, editing = onSelect != null;
          Widget positioned(String id, int column, Widget child) {
            final r = singleLabel
                ? template.elements[id]!
                : template.rect(id, column);
            return Positioned(
                left: r.left * unit,
                top: r.top * unit,
                width: r.width * unit,
                height: r.height * unit,
                child: SizedBox(
                    key: ValueKey(
                        'supplement-label-$id${column == 0 ? '' : '-$column'}'),
                    child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: editing ? () => onSelect?.call(id) : null,
                        onPanStart: editing
                            ? (_) {
                                FocusScope.of(context).unfocus();
                                onSelect?.call(id);
                              }
                            : null,
                        onPanUpdate: editing
                            ? (d) => onMove?.call(id, d.delta / unit)
                            : null,
                        child: Stack(
                            clipBehavior: Clip.none,
                            fit: StackFit.expand,
                            children: [
                              child,
                              if (editing)
                                IgnorePointer(
                                    child: DecoratedBox(
                                        decoration: BoxDecoration(
                                            border: Border.all(
                                                color: selected == id
                                                    ? Theme.of(context)
                                                        .colorScheme
                                                        .primary
                                                    : Colors.black26)))),
                              if (editing && selected == id)
                                Positioned(
                                    right: 0,
                                    bottom: 0,
                                    width: 18,
                                    height: 18,
                                    child: GestureDetector(
                                        key: ValueKey('supplement-resize-$id'),
                                        behavior: HitTestBehavior.opaque,
                                        onPanUpdate: (d) =>
                                            onResize?.call(id, d.delta / unit),
                                        child: Icon(Icons.open_in_full,
                                            size: 16,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary))),
                            ]))));
          }

          return ColoredBox(
              color: Colors.white,
              child: Stack(children: [
                for (var column = 0;
                    column < (singleLabel ? 1 : template.page.columns);
                    column++) ...[
                  positioned(
                      'qr',
                      column,
                      QrImageView(
                          data: label.content,
                          padding: EdgeInsets.all(2 * unit),
                          gapless: true,
                          semanticsLabel: '补码二维码 ${label.serial}',
                          eyeStyle: const QrEyeStyle(
                              eyeShape: QrEyeShape.square, color: Colors.black),
                          dataModuleStyle: const QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: Colors.black))),
                  for (final e in label.texts.entries)
                    positioned(
                        e.key,
                        column,
                        Align(
                            alignment: Alignment.centerLeft,
                            // Physical artwork uses PDF point sizes, independently of UI text scaling.
                            child: Text(e.value.$1,
                                textScaler: TextScaler.noScaling,
                                style: TextStyle(
                                    fontFamily: 'Microsoft YaHei',
                                    color: Colors.black,
                                    fontSize: template.fontSize(e.key) /
                                        PdfPageFormat.mm *
                                        unit,
                                    height: 1)))),
                ],
              ]));
        }));
  }
}
