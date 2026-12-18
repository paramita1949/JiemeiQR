import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

DateTime desktopDay(DateTime d) => DateTime(d.year, d.month, d.day);
String desktopDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime? parseDesktopDate(String source) {
  final match = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$')
      .firstMatch(source.trim());
  if (match == null) return null;
  final y = int.parse(match[1]!),
      m = int.parse(match[2]!),
      d = int.parse(match[3]!);
  if (y < 1900 || y > 2200) return null;
  final date = DateTime(y, m, d);
  return date.year == y && date.month == m && date.day == d ? date : null;
}

String desktopRangeText(DateTimeRange? range) => range == null
    ? '全部日期'
    : range.start == range.end
        ? desktopDate(range.start)
        : '${desktopDate(range.start)} 至 ${desktopDate(range.end)}';

/// Explicit draft/apply. Shared by native task tools and configurable canvas card.
class DesktopDatePanel extends StatefulWidget {
  const DesktopDatePanel(
      {super.key,
      required this.value,
      required this.onApply,
      this.onCancel,
      this.title = '日期范围',
      this.allowAll = true});
  final DateTimeRange? value;
  final ValueChanged<DateTimeRange?> onApply;
  final VoidCallback? onCancel;
  final String title;
  final bool allowAll;
  @override
  State<DesktopDatePanel> createState() => _DesktopDatePanelState();
}

class _DesktopDatePanelState extends State<DesktopDatePanel> {
  final _start = TextEditingController(), _end = TextEditingController();
  String? _error;
  bool _pickingEnd = false;
  DateTimeRange? _draft;
  @override
  void initState() {
    super.initState();
    _set(widget.value);
  }

  @override
  void didUpdateWidget(DesktopDatePanel old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _set(widget.value);
  }

  void _set(DateTimeRange? r) {
    _draft = r;
    _start.text = r == null ? '' : desktopDate(r.start);
    _end.text = r == null ? '' : desktopDate(r.end);
    _error = null;
    _pickingEnd = false;
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  void _quick(String name) {
    final d = desktopDay(DateTime.now());
    DateTimeRange? r;
    if (name == '今天') r = DateTimeRange(start: d, end: d);
    if (name == '昨日') {
      final y = DateTime(d.year, d.month, d.day - 1);
      r = DateTimeRange(start: y, end: y);
    }
    if (name == '近7天') {
      r = DateTimeRange(start: DateTime(d.year, d.month, d.day - 6), end: d);
    }
    if (name == '本月') {
      r = DateTimeRange(start: DateTime(d.year, d.month), end: d);
    }
    setState(() => _set(r));
  }

  void _apply() {
    if (_start.text.trim().isEmpty &&
        _end.text.trim().isEmpty &&
        widget.allowAll) {
      widget.onApply(null);
      return;
    }
    final start = parseDesktopDate(_start.text),
        end = parseDesktopDate(_end.text);
    if (start == null || end == null) {
      setState(() => _error = '请输入有效日期，例如2026-12-18');
      return;
    }
    if (start.isAfter(end)) {
      setState(() => _error = '开始日期不能晚于结束日期');
      return;
    }
    widget.onApply(DateTimeRange(start: start, end: end));
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              _set(widget.value);
              widget.onCancel?.call();
              setState(() {});
            }
          },
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(widget.title,
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 12),
                    Wrap(spacing: 4, runSpacing: 4, children: [
                      for (final name in [
                        '今天',
                        '昨日',
                        '近7天',
                        '本月',
                        if (widget.allowAll) '全部'
                      ])
                        TextButton(
                            onPressed: () => _quick(name), child: Text(name))
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      Expanded(
                          child: TextField(
                              key: const ValueKey('desktop-date-start'),
                              controller: _start,
                              decoration: const InputDecoration(
                                  labelText: '开始日期', hintText: 'YYYY-MM-DD'),
                              onSubmitted: (_) => _apply())),
                      const SizedBox(width: 8),
                      Expanded(
                          child: TextField(
                              key: const ValueKey('desktop-date-end'),
                              controller: _end,
                              decoration: const InputDecoration(
                                  labelText: '结束日期', hintText: 'YYYY-MM-DD'),
                              onSubmitted: (_) => _apply()))
                    ]),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Semantics(
                              liveRegion: true,
                              child: Text(_error!,
                                  style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .error)))),
                    SizedBox(
                        height: 300,
                        child: CalendarDatePicker(
                            key: ValueKey(
                                'calendar-${_draft?.start}-$_pickingEnd'),
                            initialDate:
                                (_pickingEnd ? _draft?.end : _draft?.start) ??
                                    desktopDay(DateTime.now()),
                            firstDate: DateTime(1900),
                            lastDate: DateTime(2200, 12, 31),
                            onDateChanged: (date) => setState(() {
                                  if (!_pickingEnd) {
                                    _draft =
                                        DateTimeRange(start: date, end: date);
                                    _start.text = desktopDate(date);
                                    _end.text = desktopDate(date);
                                    _pickingEnd = true;
                                  } else {
                                    final start =
                                        parseDesktopDate(_start.text) ?? date;
                                    _start.text = desktopDate(
                                        date.isBefore(start) ? date : start);
                                    _end.text = desktopDate(
                                        date.isBefore(start) ? start : date);
                                    _draft = DateTimeRange(
                                        start: parseDesktopDate(_start.text)!,
                                        end: parseDesktopDate(_end.text)!);
                                    _pickingEnd = false;
                                  }
                                }))),
                    Text(_pickingEnd ? '请选择结束日期，或直接输入' : '点击日期选择起止范围，修改后点击应用',
                        style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 12),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      TextButton(
                          onPressed: () {
                            setState(() => _set(widget.value));
                            widget.onCancel?.call();
                          },
                          child: const Text('取消')),
                      const SizedBox(width: 8),
                      FilledButton(
                          key: const ValueKey('desktop-date-apply'),
                          onPressed: _apply,
                          child: const Text('应用时间'))
                    ]),
                  ])));
}

class DesktopDateControl extends StatefulWidget {
  const DesktopDateControl(
      {super.key,
      required this.value,
      required this.onChanged,
      this.label = '运单日期'});
  final DateTimeRange? value;
  final ValueChanged<DateTimeRange?> onChanged;
  final String label;
  @override
  State<DesktopDateControl> createState() => _DesktopDateControlState();
}

class _DesktopDateControlState extends State<DesktopDateControl> {
  final _controller = MenuController();
  @override
  Widget build(BuildContext context) => MenuAnchor(
      controller: _controller,
      menuChildren: [
        SizedBox(
            width: 384,
            child: PrimaryScrollController.none(
                child: DesktopDatePanel(
                    value: widget.value,
                    title: widget.label,
                    onApply: (r) {
                      widget.onChanged(r);
                      _controller.close();
                    },
                    onCancel: _controller.close)))
      ],
      builder: (context, controller, child) => OutlinedButton.icon(
          key: const ValueKey('desktop-date-control'),
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Icons.date_range, size: 18),
          label: Text('${widget.label} · ${desktopRangeText(widget.value)}')));
}
