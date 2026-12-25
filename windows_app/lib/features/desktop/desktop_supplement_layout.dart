import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'desktop_order_labels.dart';

/// Reuses the order label page units/offsets; replacement layout has its own key.
class DesktopSupplementLayout {
  DesktopSupplementLayout(
      {this.page = const DesktopLabelPage(name: '补码标签'),
      Map<String, Rect>? elements,
      Map<String, double>? fonts})
      : elements = Map.unmodifiable(elements ?? defaults),
        fonts = Map.unmodifiable(fonts ?? const {});
  static const storeKey = 'supplement_label_layout';
  static const names = {
    'qr': '二维码',
    'serial': '流水号',
    'date': '日期文字',
    'product': '产品编码',
    'batch': '批号'
  };
  static const defaults = {
    'qr': Rect.fromLTWH(9, 0, 22, 22),
    'serial': Rect.fromLTWH(2, 22.5, 18, 3),
    'date': Rect.fromLTWH(21, 22.5, 17, 3),
    'product': Rect.fromLTWH(2, 25.8, 18, 3),
    'batch': Rect.fromLTWH(21, 25.8, 17, 3),
  };
  final DesktopLabelPage page;
  final Map<String, Rect> elements;
  final Map<String, double> fonts;
  double fontSize(String id) => fonts[id] ?? 7;
  PdfPageFormat get format => PdfPageFormat(
      page.sheetWidth * PdfPageFormat.mm, page.sheetHeight * PdfPageFormat.mm,
      marginAll: 0);
  DesktopSupplementLayout copyWith(
          {DesktopLabelPage? page,
          Map<String, Rect>? elements,
          Map<String, double>? fonts}) =>
      DesktopSupplementLayout(
          page: page ?? this.page,
          elements: elements ?? this.elements,
          fonts: fonts ?? this.fonts);
  Rect rect(String id, int column) => elements[id]!.shift(Offset(
          page.leftMm + column * (page.widthMm + page.columnGapMm),
          page.topMm) +
      page.offsetForColumn(column));
  DesktopSupplementLayout move(String id, Offset delta) {
    final r = elements[id]!;
    final next = r.shift(Offset(
        (r.left + delta.dx).clamp(0, page.widthMm - r.width) - r.left,
        (r.top + delta.dy).clamp(0, page.heightMm - r.height) - r.top));
    return copyWith(elements: {...elements, id: next});
  }

  DesktopSupplementLayout resize(String id, Offset delta) {
    final r = elements[id]!;
    final maxWidth = page.widthMm - r.left, maxHeight = page.heightMm - r.top;
    var w = (r.width + delta.dx).clamp(id == 'qr' ? 10.0 : 1.0, maxWidth);
    var h = (r.height + delta.dy).clamp(id == 'qr' ? 10.0 : 1.0, maxHeight);
    if (id == 'qr') {
      w = h = math.min(w, h);
    }
    return copyWith(
        elements: {...elements, id: Rect.fromLTWH(r.left, r.top, w, h)});
  }

  void validate() {
    if (page.columns < 1 || page.columns > 2 || page.rows != 1) {
      throw const FormatException('补码标签只支持单列或双列');
    }
    for (final id in names.keys) {
      final r = elements[id];
      if (r == null ||
          [r.left, r.top, r.width, r.height].any((v) => !v.isFinite) ||
          r.left < 0 ||
          r.top < 0 ||
          r.width <= 0 ||
          r.height <= 0 ||
          r.right > page.widthMm ||
          r.bottom > page.heightMm) {
        throw FormatException('${names[id]}超出标签范围，请调整位置或大小');
      }
      if (id == 'qr' && ((r.width - r.height).abs() > .01 || r.width < 10)) {
        throw const FormatException('二维码须为至少10mm的正方形');
      }
      if (!fontSize(id).isFinite || fontSize(id) < 6 || fontSize(id) > 24) {
        throw const FormatException('字号须为6至24');
      }
      // Printer calibration may move ink beyond the paper edge. Validate the
      // unshifted element above, but do not reject the physical print offset.
    }
  }

  Map<String, Object> toJson() => {
        'page': page.toJson(),
        'fonts': fonts,
        'elements': {
          for (final e in elements.entries)
            e.key: [e.value.left, e.value.top, e.value.width, e.value.height]
        },
      };
  factory DesktopSupplementLayout.fromJson(Map<String, dynamic> json) {
    final elements = <String, Rect>{};
    for (final id in names.keys) {
      final raw = (json['elements'] as Map)[id] as List;
      if (raw.length != 4) throw const FormatException('标签元素数据无效');
      final v = raw.cast<num>().map((v) => v.toDouble()).toList();
      elements[id] = Rect.fromLTWH(v[0], v[1], v[2], v[3]);
    }
    final layout = DesktopSupplementLayout(
        page: DesktopLabelPage.fromJson(json['page'] as Map<String, dynamic>),
        elements: elements,
        fonts: {
          for (final e in (json['fonts'] as Map? ?? {}).entries)
            e.key as String: (e.value as num).toDouble()
        });
    layout.validate();
    return layout;
  }
}

class DesktopSupplementPropertiesDialog extends StatefulWidget {
  const DesktopSupplementPropertiesDialog(
      {super.key, required this.layout, this.preview});
  final DesktopSupplementLayout layout;
  final Widget Function(DesktopSupplementLayout)? preview;
  @override
  State<DesktopSupplementPropertiesDialog> createState() =>
      _DesktopSupplementPropertiesDialogState();
}

class _DesktopSupplementPropertiesDialogState
    extends State<DesktopSupplementPropertiesDialog> {
  static const labels = {
    'leftVerticalMm': '左标签垂直',
    'leftHorizontalMm': '左标签水平',
    'rightVerticalMm': '右标签垂直',
    'rightHorizontalMm': '右标签水平'
  };
  late final values = {
    for (final id in labels.keys) id: widget.layout.page.toJson()[id].toString()
  };
  late int columns = widget.layout.page.columns;
  late DesktopSupplementLayout lastValid = widget.layout;
  String? error;
  DesktopSupplementLayout? get draft {
    try {
      final json = {...widget.layout.page.toJson(), 'columns': columns};
      for (final id in labels.keys) {
        final value = double.tryParse(values[id]!);
        if (value == null || !value.isFinite) {
          throw const FormatException('请输入有效数字');
        }
        json[id] = value;
      }
      final next =
          widget.layout.copyWith(page: DesktopLabelPage.fromJson(json));
      next.validate();
      error = null;
      return next;
    } on FormatException catch (e) {
      error = e.message;
      return null;
    }
  }

  void changed() {
    final next = draft;
    if (next != null) lastValid = next;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final next = draft;
    return AlertDialog(
        title: const Text('标签属性'),
        content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<int>(
                  initialValue: columns,
                  decoration: const InputDecoration(labelText: '列数'),
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('单列')),
                    DropdownMenuItem(value: 2, child: Text('双列'))
                  ],
                  onChanged: (v) {
                    columns = v ?? 2;
                    changed();
                  }),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final side in ['left', 'right']) ...[
                  if (side == 'right') const SizedBox(width: 16),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                        Text(side == 'left' ? '左标签' : '右标签',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleSmall),
                        for (final axis in ['Horizontal', 'Vertical']) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                              key: ValueKey('supplement-page-$side${axis}Mm'),
                              initialValue: values['$side${axis}Mm'],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true, signed: true),
                              decoration: InputDecoration(
                                  labelText: axis == 'Horizontal' ? '水平' : '垂直',
                                  suffixText: 'mm'),
                              onChanged: (v) {
                                values['$side${axis}Mm'] = v;
                                changed();
                              }),
                        ],
                      ])),
                ],
              ]),
              const SizedBox(height: 12),
              if (error != null)
                Text(error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              if (widget.preview != null) widget.preview!(lastValid),
            ]))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
              key: const ValueKey('supplement-page-save'),
              onPressed:
                  next == null ? null : () => Navigator.pop(context, next),
              child: const Text('确定')),
        ]);
  }
}
