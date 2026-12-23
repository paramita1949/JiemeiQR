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
      this.compact = false,
      this.allowAll = true,
      this.showInputs = true,
      this.applyQuickSelection = false,
      this.immediateSelection = false,
      this.showDayNavigation = false,
      this.createdDate,
      this.onDateBasisChanged});
  final DateTimeRange? value;
  final ValueChanged<DateTimeRange?> onApply;
  final VoidCallback? onCancel;
  final String title;
  final bool allowAll;
  final bool compact;
  final bool showInputs;
  final bool applyQuickSelection;
  final bool immediateSelection, showDayNavigation;
  final bool? createdDate;
  final ValueChanged<bool>? onDateBasisChanged;
  @override
  State<DesktopDatePanel> createState() => _DesktopDatePanelState();
}

class _DesktopDatePanelState extends State<DesktopDatePanel> {
  final _start = TextEditingController(), _end = TextEditingController();
  String? _error;
  bool _pickingEnd = false;
  DateTimeRange? _draft;
  DateTime? _calendarSelection;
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
    _calendarSelection = r?.end;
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
    final range = DateTimeRange(start: start, end: end);
    setState(() => _set(range));
    widget.onApply(range);
  }

  void _shiftDay(int amount) {
    final range = _draft;
    final start = range?.start ?? desktopDay(DateTime.now());
    final end = range?.end ?? start;
    final next = DateTimeRange(
        start: DateTime(start.year, start.month, start.day + amount),
        end: DateTime(end.year, end.month, end.day + amount));
    if (next.start.isBefore(DateTime(1900)) ||
        next.end.isAfter(DateTime(2200, 12, 31))) {
      return;
    }
    setState(() => _set(next));
    widget.onApply(next);
  }

  Future<void> _calendar() async {
    var basis = widget.createdDate ?? true;
    var applied = false;
    DateTimeRange? range;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => Dialog(
                child: ConstrainedBox(
                    constraints: BoxConstraints(
                        maxWidth: 480,
                        maxHeight: MediaQuery.sizeOf(context).height - 48),
                    child: SingleChildScrollView(
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                      if (widget.createdDate != null)
                        Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                            child: SegmentedButton<bool>(
                                showSelectedIcon: false,
                                segments: const [
                                  ButtonSegment(
                                      value: true, label: Text('创建日期')),
                                  ButtonSegment(
                                      value: false, label: Text('运单日期'))
                                ],
                                selected: {basis},
                                onSelectionChanged: (v) =>
                                    update(() => basis = v.first))),
                      DesktopDatePanel(
                          value: _draft,
                          title: widget.title,
                          allowAll: widget.allowAll,
                          showInputs: widget.showInputs,
                          immediateSelection: widget.immediateSelection,
                          applyQuickSelection: widget.showInputs,
                          onCancel: () => Navigator.pop(context),
                          onApply: (value) {
                            range = value;
                            applied = true;
                            Navigator.pop(context);
                          })
                    ]))))));
    if (mounted && applied) {
      setState(() => _set(range));
      widget.onDateBasisChanged?.call(basis);
      widget.onApply(range);
    }
  }

  String get _shortRange {
    final r = widget.value;
    if (r == null) return '${widget.title} · 全部';
    String short(DateTime d) =>
        r.start.year == r.end.year ? '${d.month}/${d.day}' : desktopDate(d);
    final day = desktopDay(DateTime.now());
    var preset = '';
    if (r.start == day && r.end == day) preset = '今天 · ';
    if (r.start == DateTime(day.year, day.month, day.day - 6) && r.end == day) {
      preset = '近7天 · ';
    }
    if (r.start == DateTime(day.year, day.month) && r.end == day) {
      preset = '本月 · ';
    }
    final prefix = widget.createdDate == null
        ? ''
        : widget.createdDate!
            ? '创建 · '
            : '运单 · ';
    return '$prefix$preset${short(r.start)}${r.start == r.end ? '' : ' — ${short(r.end)}'}';
  }

  Widget _compact(BuildContext context, BoxConstraints bounds) {
    final painter = TextPainter(
        text: TextSpan(
            text: _shortRange, style: Theme.of(context).textTheme.labelLarge),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context))
      ..layout();
    final width = (painter.width + 58).clamp(0.0, bounds.maxWidth).toDouble();
    painter.dispose();
    return Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: SizedBox(
            width: width,
            child: Tooltip(
                message: '${widget.title}：${desktopRangeText(widget.value)}',
                child: OutlinedButton.icon(
                    key: const ValueKey('desktop-date-calendar'),
                    onPressed: _calendar,
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8))),
                    icon: const Icon(Icons.calendar_month_outlined, size: 20),
                    label: Text(_shortRange,
                        key: const ValueKey('desktop-date-range-label'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis)))));
  }

  Widget _presets(BuildContext context) =>
      LayoutBuilder(builder: (context, bounds) {
        final names = ['今天', '昨日', '近7天', '本月', if (widget.allowAll) '全部'];
        // Keep each label whole; reflow the collection, never shrink the font.
        var cellWidth = 48.0;
        for (final name in names) {
          final painter = TextPainter(
              text: TextSpan(
                  text: name, style: Theme.of(context).textTheme.labelLarge),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context))
            ..layout();
          if (painter.width + 12 > cellWidth) cellWidth = painter.width + 12;
          painter.dispose();
        }
        final columns =
            cellWidth * names.length + 4 * (names.length - 1) <= bounds.maxWidth
                ? names.length
                : (names.length / 2).ceil();
        final width = (bounds.maxWidth - 4 * (columns - 1)) / columns;
        return Wrap(
            key: const ValueKey('desktop-date-presets'),
            alignment: WrapAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final name in names)
                SizedBox(
                    width: width,
                    child: TextButton(
                        key: ValueKey('desktop-date-preset-$name'),
                        style: TextButton.styleFrom(
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(horizontal: 6)),
                        onPressed: () {
                          _quick(name);
                          if (widget.applyQuickSelection ||
                              widget.immediateSelection) {
                            widget.onApply(_draft);
                          }
                        },
                        child: Text(name, maxLines: 1, softWrap: false)))
            ]);
      });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, bounds) => CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () {
                  _set(widget.value);
                  widget.onCancel?.call();
                  setState(() {});
                }
              },
              child: (widget.compact || bounds.maxWidth < 280)
                  ? _compact(context, bounds)
                  : Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(widget.title,
                                style: Theme.of(context).textTheme.titleMedium),
                            if (widget.createdDate != null)
                              Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: SegmentedButton<bool>(
                                      showSelectedIcon: false,
                                      segments: const [
                                        ButtonSegment(
                                            value: true, label: Text('创建日期')),
                                        ButtonSegment(
                                            value: false, label: Text('运单日期')),
                                      ],
                                      selected: {widget.createdDate!},
                                      onSelectionChanged: (v) => widget
                                          .onDateBasisChanged
                                          ?.call(v.first))),
                            if (widget.showDayNavigation)
                              Row(children: [
                                IconButton(
                                    tooltip: '上一天',
                                    onPressed: () => _shiftDay(-1),
                                    icon: const Icon(Icons.chevron_left)),
                                Expanded(
                                    child: Text(desktopRangeText(_draft),
                                        key: const ValueKey(
                                            'desktop-date-draft-range'),
                                        textAlign: TextAlign.center)),
                                IconButton(
                                    tooltip: '下一天',
                                    onPressed: () => _shiftDay(1),
                                    icon: const Icon(Icons.chevron_right)),
                              ]),
                            const SizedBox(height: 12),
                            _presets(context),
                            const SizedBox(height: 12),
                            if (widget.showInputs)
                              Row(children: [
                                Expanded(
                                    child: TextField(
                                        key: const ValueKey(
                                            'desktop-date-start'),
                                        controller: _start,
                                        decoration: const InputDecoration(
                                            labelText: '开始日期',
                                            hintText: 'YYYY-MM-DD'),
                                        onSubmitted: (_) => _apply())),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: TextField(
                                        key: const ValueKey('desktop-date-end'),
                                        controller: _end,
                                        decoration: const InputDecoration(
                                            labelText: '结束日期',
                                            hintText: 'YYYY-MM-DD'),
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
                                        'calendar-$_calendarSelection-${_draft?.start}-${_draft?.end}-$_pickingEnd'),
                                    initialDate: _calendarSelection ??
                                        desktopDay(DateTime.now()),
                                    firstDate: DateTime(1900),
                                    lastDate: DateTime(2200, 12, 31),
                                    onDateChanged: (date) {
                                      setState(() {
                                        // Calendar focus is the literal last click, not the
                                        // range start or today's unrelated outline marker.
                                        _calendarSelection = desktopDay(date);
                                        _error = null;
                                        if (widget.immediateSelection ||
                                            !_pickingEnd) {
                                          _draft = DateTimeRange(
                                              start: date, end: date);
                                          _start.text = desktopDate(date);
                                          _end.text = desktopDate(date);
                                          _pickingEnd =
                                              !widget.immediateSelection;
                                        } else {
                                          final start =
                                              parseDesktopDate(_start.text) ??
                                                  date;
                                          _start.text = desktopDate(
                                              date.isBefore(start)
                                                  ? date
                                                  : start);
                                          _end.text = desktopDate(
                                              date.isBefore(start)
                                                  ? start
                                                  : date);
                                          _draft = DateTimeRange(
                                              start: parseDesktopDate(
                                                  _start.text)!,
                                              end:
                                                  parseDesktopDate(_end.text)!);
                                          _pickingEnd = false;
                                        }
                                      });
                                      if (widget.immediateSelection) {
                                        widget.onApply(_draft);
                                      }
                                    })),
                            if (!widget.immediateSelection &&
                                !widget.showDayNavigation)
                              Text(desktopRangeText(_draft),
                                  key: const ValueKey(
                                      'desktop-date-draft-range'),
                                  textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            if (!widget.immediateSelection)
                              Wrap(
                                  alignment: WrapAlignment.end,
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    TextButton(
                                        key: const ValueKey(
                                            'desktop-date-cancel'),
                                        onPressed: () {
                                          setState(() => _set(widget.value));
                                          widget.onCancel?.call();
                                        },
                                        child: const Text('取消')),
                                    const SizedBox(width: 8),
                                    FilledButton(
                                        key: const ValueKey(
                                            'desktop-date-apply'),
                                        onPressed: _apply,
                                        child: const Text('应用'))
                                  ]),
                          ]))));
}

/// Visible native date component: no menu, overlay, or date dropdown.
class DesktopDateControl extends StatelessWidget {
  const DesktopDateControl(
      {super.key,
      required this.value,
      required this.onChanged,
      this.allowAll = true,
      this.compact = true,
      this.label = '日期范围',
      this.showInputs = true,
      this.createdDate,
      this.immediateSelection = false,
      this.onDateBasisChanged});
  final DateTimeRange? value;
  final ValueChanged<DateTimeRange?> onChanged;
  final String label;
  final bool compact;
  final bool showInputs;
  final bool immediateSelection;
  final bool? createdDate;
  final ValueChanged<bool>? onDateBasisChanged;
  final bool allowAll;
  @override
  Widget build(BuildContext context) => SizedBox(
      key: const ValueKey('desktop-date-control'),
      width: compact ? null : 360,
      child: DesktopDatePanel(
          value: value,
          title: label,
          compact: compact,
          immediateSelection: immediateSelection,
          allowAll: allowAll,
          showInputs: compact && showInputs,
          createdDate: createdDate,
          onDateBasisChanged: onDateBasisChanged,
          onApply: onChanged));
}
