import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/data/daos/qr_preview_history_dao.dart';
import 'package:qrscan_windows/data/daos/qr_range_history_dao.dart';
import 'package:qrscan_windows/data/daos/broken_box_code_dao.dart';
import 'package:qrscan_windows/models/qr_record.dart';
import 'package:qrscan_windows/services/qr_parser.dart';
import 'desktop_feedback.dart';
import 'desktop_dates.dart';
import 'desktop_workspaces.dart';

class DesktopQrSession {
  String mode = 'single',
      raw = '',
      start = '',
      end = '',
      count = '20',
      query = '';
  bool random = false;
  List<ParsedQr> scans = [];
  QrBuildResult? result;
  int index = 0;
  double seconds = 1, size = 280;
}

/// Same stable cluster rule as mobile: gap <=100, largest group, then smallest span.
List<int> desktopStableQrSerials(List<ParsedQr> scans) {
  final values = scans.map((s) => s.serialInt).toSet().toList()..sort();
  if (values.isEmpty) return [];
  final clusters = <List<int>>[
    [values.first]
  ];
  for (final v in values.skip(1)) {
    if (v - clusters.last.last <= 100) {
      clusters.last.add(v);
    } else {
      clusters.add([v]);
    }
  }
  clusters.sort((a, b) {
    final size = b.length.compareTo(a.length);
    return size != 0 ? size : (a.last - a.first).compareTo(b.last - b.first);
  });
  return clusters.first;
}

class DesktopQrWorkspace extends StatefulWidget {
  const DesktopQrWorkspace(
      {super.key,
      required this.database,
      required this.task,
      this.onOpenBatch});
  final AppDatabase database;
  final DesktopTaskContext task;
  final ValueChanged<int>? onOpenBatch;
  @override
  State<DesktopQrWorkspace> createState() => _DesktopQrWorkspaceState();
}

class _DesktopQrWorkspaceState extends State<DesktopQrWorkspace>
    with WidgetsBindingObserver {
  late DesktopQrSession s;
  final _raw = TextEditingController(),
      _start = TextEditingController(),
      _end = TextEditingController(),
      _count = TextEditingController(),
      _query = TextEditingController();
  final _focus = FocusNode();
  Timer? _timer;
  bool _playing = false, _busy = false;
  String? _error, _notice;
  int _generation = 0;
  List<QrPreviewHistoryEntry> _history = [];
  List<QrRangeHistoryEntry> _ranges = [];
  List<BrokenBoxCodeEntry> _broken = [];
  MatchedBaseInfo? _matched;
  BatchRecord? _matchedBatch;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    s = (widget.task.qrSession ??= DesktopQrSession()) as DesktopQrSession;
    _raw.text = s.raw;
    _start.text = s.start;
    _end.text = s.end;
    _count.text = s.count;
    _query.text = s.query;
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    for (final c in [_raw, _start, _end, _count, _query]) {
      c.dispose();
    }
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _pause();
  }

  void _pause() {
    _timer?.cancel();
    if (mounted) setState(() => _playing = false);
  }

  Future<void> _load() async {
    final generation = ++_generation;
    try {
      final h = await QrPreviewHistoryDao(widget.database).latest();
      final r = await QrRangeHistoryDao(widget.database).latest();
      final b = await BrokenBoxCodeDao(widget.database).latest();
      if (!mounted || generation != _generation) return;
      setState(() {
        _history = h;
        _ranges = r;
        _broken = b;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = '记录读取失败，请刷新重试');
      }
    }
  }

  void _mode(String v) {
    _pause();
    setState(() => s.mode = v);
    _focus.requestFocus();
  }

  Future<void> _accept() async {
    if (_busy) return;
    final raw = _raw.text.trim(), parsed = QrParser.parse(raw);
    if (parsed == null) {
      setState(() => _error = '箱码格式不匹配：需包含 10 位流水号、7 位批号和 2 位尾码');
      _focus.requestFocus();
      return;
    }
    s.raw = raw;
    _pause();
    if (s.mode == 'range') {
      if (s.scans.isNotEmpty &&
          (s.scans.first.prefix != parsed.prefix ||
              s.scans.first.batch != parsed.batch ||
              s.scans.first.suffix != parsed.suffix)) {
        setState(() => _error = '范围样本必须同产品、同批号及尾码');
        return;
      }
      if (s.scans.any((e) => e.serial == parsed.serial)) {
        setState(() => _notice = '该箱码已在样本中，未重复添加');
        return;
      }
      s.scans.add(parsed);
      final stable = desktopStableQrSerials(s.scans);
      if (stable.length >= 2) {
        _start.text = s.start = stable.first.toString().padLeft(10, '0');
        _end.text = s.end = stable.last.toString().padLeft(10, '0');
      }
      setState(() {
        _error = null;
        _notice = '已采集 ${s.scans.length} 个样本；稳定样本 ${stable.length} 个';
        _raw.clear();
      });
      _focus.requestFocus();
      await _match(parsed);
      return;
    }
    if (s.mode == 'broken') {
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        await BrokenBoxCodeDao(widget.database).insert(
            day: desktopDate(DateTime.now()),
            productCode: parsed.prefix.replaceAll(RegExp(r'[^0-9A-Za-z]'), ''),
            actualBatch: parsed.batch,
            fullCode: QrParser.ensureLeading00(raw));
        if (mounted) setState(() => _notice = '破损箱码已登记 · 不修改库存');
        await _load();
      } catch (_) {
        if (mounted) setState(() => _error = '登记失败，原输入保留，请重试');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    _start.text = s.start = parsed.serial;
    await _match(parsed);
    await _build();
  }

  Future<void> _match(ParsedQr p) async {
    final g = _generation;
    try {
      final m = await ProductDao(widget.database)
          .findMatchedBaseInfoByActualBatch(p.batch);
      final batches = await (widget.database.select(widget.database.batches)
            ..where((b) => b.actualBatch.equals(p.batch)))
          .get();
      if (mounted && g == _generation) {
        setState(() {
          _matched = m;
          _matchedBatch = batches.length == 1 ? batches.single : null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _matched = null);
    }
  }

  Future<void> _build(
      {bool history = false, String? raw, int? from, int? to}) async {
    if (_busy) return;
    final anchor = QrParser.parse(raw ?? s.raw);
    if (anchor == null) {
      setState(() => _error = '先输入有效箱码');
      return;
    }
    final begin = from ?? int.tryParse(_start.text.trim()),
        finish = to ?? int.tryParse(_end.text.trim());
    final range = s.mode == 'range' || to != null;
    final count = range && begin != null && finish != null
        ? finish - begin + 1
        : int.tryParse(_count.text.trim());
    if (begin == null ||
        begin < 0 ||
        begin > 9999999999 ||
        count == null ||
        count < 1 ||
        count > 10000 ||
        begin + count - 1 > 9999999999 ||
        range && finish == null) {
      setState(() => _error = '请填写有效的 10 位流水号；结束不小于起始，一次最多 10000 个');
      return;
    }
    _pause();
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.task.businessSaving = true;
    try {
      final result = QrParser.buildRecords(
          prefix: anchor.prefix,
          serialSeed: anchor.serial,
          batch: anchor.batch,
          suffix: anchor.suffix,
          count: count,
          startSerial: begin,
          randomTailEnabled: !range && s.random);
      if (!history) {
        if (range) {
          await QrRangeHistoryDao(widget.database).insert(QrRangeHistoryEntry(
              productCode: anchor.prefix,
              actualBatch: anchor.batch,
              dateBatch: _matched?.dateBatch ?? '',
              startSerial: result.records.first.serial,
              endSerial: result.records.last.serial,
              generatedCount: result.records.length,
              ignoredCount:
                  s.scans.length - desktopStableQrSerials(s.scans).length,
              scannedCount: s.scans.length,
              rawAnchorContent: s.raw,
              scannedCodes: s.scans
                  .map((e) => '${e.prefix}${e.serial}${e.batch}${e.suffix}')
                  .toList(),
              createdAt: DateTime.now()));
        } else {
          await QrPreviewHistoryDao(widget.database).insert(
              QrPreviewHistoryEntry(
                  generatedCodes: result.records.map((r) => r.content).toList(),
                  source: s.random ? '电脑随机生成' : '电脑输入',
                  actualBatch: anchor.batch,
                  startSerial: result.records.first.serial,
                  endSerial: result.records.last.serial,
                  generatedCount: result.records.length,
                  rawContent: s.raw,
                  prefix: anchor.prefix,
                  suffix: anchor.suffix,
                  createdAt: DateTime.now()));
        }
      }
      if (mounted) {
        setState(() {
          s.result = result;
          s.index = 0;
          _notice = history
              ? '已打开历史，未重复登记'
              : '已生成 ${result.records.length} 个箱码 · 不影响库存';
        });
      }
      if (!history) await _load();
    } catch (_) {
      if (mounted) setState(() => _error = '生成或登记失败，请核对范围；原输入保留。随机尾号最多 1000 个');
    } finally {
      widget.task.businessSaving = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openHistory(QrPreviewHistoryEntry h) {
    _pause();
    if (h.generatedCodes.isEmpty) {
      if (h.source.contains('随机')) {
        setState(() => _error = '旧随机记录未保存具体箱码，不能伪造原序列；请重新生成');
        return;
      }
      s.raw = h.rawContent;
      _raw.text = s.raw;
      _start.text = h.startSerial;
      _count.text = h.generatedCount.toString();
      _build(
          history: true,
          raw: h.rawContent,
          from: int.tryParse(h.startSerial),
          to: int.tryParse(h.endSerial));
      return;
    }
    final parsed = h.generatedCodes.map(QrParser.parse).toList();
    if (parsed.any((p) => p == null) || parsed.length != h.generatedCount) {
      setState(() => _error = '记录中的具体箱码无效，未替换当前预览');
      return;
    }
    final first = parsed.first!;
    if (parsed.any((p) =>
        p!.prefix != first.prefix ||
        p.batch != first.batch ||
        p.suffix != first.suffix)) {
      setState(() => _error = '历史箱码不是同一组，未替换当前预览');
      return;
    }
    setState(() {
      s.raw = h.rawContent;
      _raw.text = s.raw;
      _start.text = s.start = h.startSerial;
      _count.text = s.count = h.generatedCount.toString();
      s.result = QrBuildResult(
          records: [
            for (var i = 0; i < parsed.length; i++)
              QrRecord(content: h.generatedCodes[i], serial: parsed[i]!.serial)
          ],
          scanIndex: 0,
          group: QrGroup(
              prefix: first.prefix,
              batch: first.batch,
              suffix: first.suffix,
              sourceSerial: first.serial,
              startSerial: first.serialInt,
              count: parsed.length,
              randomTailEnabled: h.source.contains('随机'),
              randomTailDigits: 3));
      s.index = 0;
      _notice = '已恢复原箱码序列，未重复登记';
      _error = null;
    });
  }

  void _play() {
    if (_playing) {
      _pause();
      return;
    }
    if (s.result == null || s.result!.records.length < 2) return;
    setState(() => _playing = true);
    _timer =
        Timer.periodic(Duration(milliseconds: (s.seconds * 1000).round()), (_) {
      if (!mounted || !TickerMode.valuesOf(context).enabled) {
        _pause();
        return;
      }
      if (s.index >= s.result!.records.length - 1) {
        _pause();
        return;
      }
      setState(() => s.index++);
    });
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _notice = '已复制箱码');
    } catch (_) {
      if (mounted) setState(() => _error = '复制失败，请检查剪贴板后重试');
    }
  }

  Future<void> _delete(String kind, int id) async {
    final yes = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                    title: const Text('删除此箱码记录？'),
                    content: const Text('仅删除此记录，不影响产品、订单、库存或其他历史。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('保留')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('删除记录'))
                    ])) ??
        false;
    if (!yes || !mounted) return;
    try {
      if (kind == 'preview') {
        await QrPreviewHistoryDao(widget.database).deleteById(id);
      } else if (kind == 'range') {
        await QrRangeHistoryDao(widget.database).deleteById(id);
      } else {
        await BrokenBoxCodeDao(widget.database).deleteById(id);
      }
      await _load();
    } catch (_) {
      if (mounted) setState(() => _error = '删除失败，请刷新重试');
    }
  }

  Widget _card(String key, Widget child) => Card(
      key: ValueKey(key),
      margin: EdgeInsets.zero,
      child: Padding(padding: const EdgeInsets.all(16), child: child));
  Widget _input() => _card(
      'desktop-qr-input',
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            s.mode == 'range'
                ? '范围采集'
                : s.mode == 'broken'
                    ? '破损登记'
                    : '箱码输入',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        TextField(
            key: const ValueKey('qr-raw'),
            controller: _raw,
            focusNode: _focus,
            autofocus: true,
            maxLines: 1,
            textInputAction: TextInputAction.done,
            onChanged: (v) => s.raw = v,
            onSubmitted: (_) => _accept(),
            decoration: const InputDecoration(
                labelText: '完整箱码',
                hintText: '扫码枪输入或粘贴箱码…',
                prefixIcon: Icon(Icons.qr_code_scanner))),
        const SizedBox(height: 8),
        FilledButton.icon(
            key: const ValueKey('qr-accept'),
            onPressed: _busy ? null : _accept,
            icon: const Icon(Icons.keyboard_return, size: 18),
            label: Text(s.mode == 'range'
                ? '加入样本'
                : s.mode == 'broken'
                    ? '登记箱码'
                    : '识别并预览')),
        const SizedBox(height: 16),
        if (s.mode != 'broken') ...[
          TextField(
              key: const ValueKey('qr-start'),
              controller: _start,
              onChanged: (v) => s.start = v,
              decoration: const InputDecoration(labelText: '起始流水号（10 位）')),
          const SizedBox(height: 8),
          if (s.mode == 'range')
            TextField(
                key: const ValueKey('qr-end'),
                controller: _end,
                onChanged: (v) => s.end = v,
                decoration: const InputDecoration(labelText: '结束流水号（10 位）'))
          else
            TextField(
                key: const ValueKey('qr-count'),
                controller: _count,
                onChanged: (v) => s.count = v,
                decoration: const InputDecoration(labelText: '生成数量')),
          if (s.mode == 'single')
            CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('随机尾 3 位'),
                subtitle: const Text('最多 1000 个；首个保留原箱码'),
                value: s.random,
                onChanged: (v) => setState(() => s.random = v ?? false)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
              key: const ValueKey('qr-build'),
              onPressed: _busy ? null : () => _build(),
              icon: const Icon(Icons.auto_awesome_motion, size: 18),
              label: const Text('生成预览')),
        ],
        const SizedBox(height: 16),
        if (_matched != null) ...[
          Text(_matched!.productName,
              style: Theme.of(context).textTheme.titleSmall),
          BatchCodeText(
              database: widget.database,
              productCode: _matched!.productCode,
              dateBatch: _matched!.dateBatch,
              batch: _matched!.actualBatch,
              prefix: '批号 ',
              suffix: ' · ${_matched!.dateBatch}'),
          Text('库位 ${_matchedBatch?.location ?? '--'}'),
          if (widget.onOpenBatch != null && _matchedBatch != null)
            TextButton.icon(
                onPressed: () => widget.onOpenBatch!(_matchedBatch!.id),
                icon: const Icon(Icons.inventory_2_outlined, size: 18),
                label: const Text('关联库存'))
        ] else
          const SizedBox.shrink(),
        if (s.mode == 'range') ...[
          const SizedBox(height: 16),
          Text(
              '样本 ${s.scans.length} · 稳定 ${desktopStableQrSerials(s.scans).length}'),
          for (final p in s.scans.take(12))
            ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(p.serial),
                trailing: IconButton(
                    tooltip: '移除此样本',
                    onPressed: () => setState(() => s.scans.remove(p)),
                    icon: const Icon(Icons.close, size: 18))),
          if (s.scans.isNotEmpty)
            TextButton(
                onPressed: () {
                  setState(() {
                    s.scans.clear();
                    s.start = '';
                    s.end = '';
                    _start.clear();
                    _end.clear();
                  });
                },
                child: const Text('清空样本')),
        ]
      ]));
  Widget _preview() {
    final result = s.result;
    final colors = Theme.of(context).colorScheme;
    return _card(
        'desktop-qr-preview',
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text('箱码预览',
                    style: Theme.of(context).textTheme.titleMedium)),
            if (result != null)
              Chip(label: Text('${s.index + 1} / ${result.records.length}'))
          ]),
          if (result == null)
            const Expanded(child: Center(child: Text('左侧输入箱码，在此预览和切换')))
          else ...[
            Expanded(
                child: LayoutBuilder(
                    builder: (c, b) => Center(
                            child: SingleChildScrollView(
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                              ColoredBox(
                                  color: Colors.white,
                                  child: Semantics(
                                      label:
                                          '当前箱码：${result.records[s.index].serial}',
                                      child: QrImageView(
                                          data: result.records[s.index].content,
                                          version: QrVersions.auto,
                                          size: s.size
                                              .clamp(160, b.maxWidth - 24),
                                          backgroundColor: Colors.white))),
                              const SizedBox(height: 16),
                              Text(result.records[s.index].serial,
                                  style: const TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ])),
                              const SizedBox(height: 8),
                              SelectableText(result.records[s.index].content,
                                  textAlign: TextAlign.center),
                            ]))))),
            Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                      tooltip: '上一箱',
                      onPressed: s.index > 0
                          ? () {
                              _pause();
                              setState(() => s.index--);
                            }
                          : null,
                      icon: const Icon(Icons.chevron_left)),
                  FilledButton.tonalIcon(
                      key: const ValueKey('qr-play'),
                      onPressed: _play,
                      icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                      label: Text(_playing ? '暂停' : '自动切换')),
                  IconButton(
                      tooltip: '下一箱',
                      onPressed: s.index < result.records.length - 1
                          ? () {
                              _pause();
                              setState(() => s.index++);
                            }
                          : null,
                      icon: const Icon(Icons.chevron_right)),
                  IconButton(
                      tooltip: '复制当前箱码',
                      onPressed: () => _copy(result.records[s.index].content),
                      icon: const Icon(Icons.copy_outlined)),
                  DropdownButton<double>(
                      value: s.seconds,
                      items: [0.5, 1.0, 2.0, 3.0, 5.0]
                          .map((v) =>
                              DropdownMenuItem(value: v, child: Text('$v 秒')))
                          .toList(),
                      onChanged: (v) {
                        _pause();
                        setState(() => s.seconds = v ?? 1);
                      }),
                ]),
            Slider(
                value: s.size,
                min: 160,
                max: 340,
                label: '箱码 ${s.size.round()}',
                onChanged: (v) => setState(() => s.size = v)),
            Container(
                padding: const EdgeInsets.all(8),
                color: colors.surfaceContainerLow,
                child: Text('批号 ${result.group.batch}')),
          ]
        ]));
  }

  Widget _records() {
    final q = s.query.toLowerCase();
    return _card(
        'desktop-qr-history',
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text(
                    s.mode == 'broken'
                        ? '破损记录'
                        : s.mode == 'range'
                            ? '范围历史'
                            : '预览历史',
                    style: Theme.of(context).textTheme.titleMedium)),
            IconButton(
                tooltip: '刷新箱码记录',
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 18))
          ]),
          TextField(
              controller: _query,
              onChanged: (v) => setState(() => s.query = v),
              decoration: const InputDecoration(
                  labelText: '批号 / 流水号',
                  prefixIcon: Icon(Icons.search, size: 18))),
          const SizedBox(height: 8),
          Expanded(
              child: ListView(children: [
            if (s.mode == 'single')
              for (final h in _history.where((h) =>
                  '${h.actualBatch} ${h.startSerial} ${h.endSerial}'
                      .toLowerCase()
                      .contains(q)))
                ListTile(
                    title: Text(h.actualBatch),
                    subtitle: Text(
                        '${h.startSerial} — ${h.endSerial}\n${h.generatedCount} 个 · ${desktopDate(h.createdAt)}'),
                    isThreeLine: true,
                    onTap: () => _openHistory(h),
                    trailing: IconButton(
                        tooltip: '删除预览记录',
                        onPressed: () => _delete('preview', h.id!),
                        icon: const Icon(Icons.delete_outline, size: 18))),
            if (s.mode == 'range')
              for (final h in _ranges.where((h) =>
                  '${h.actualBatch} ${h.startSerial} ${h.endSerial}'
                      .toLowerCase()
                      .contains(q)))
                ListTile(
                    title: Text(h.actualBatch),
                    subtitle: Text(
                        '${h.startSerial} — ${h.endSerial}\n${h.generatedCount} 个 · 忽略 ${h.ignoredCount}'),
                    isThreeLine: true,
                    onTap: () {
                      s.raw = h.rawAnchorContent;
                      _build(
                          history: true,
                          raw: h.rawAnchorContent,
                          from: int.tryParse(h.startSerial),
                          to: int.tryParse(h.endSerial));
                    },
                    trailing: IconButton(
                        tooltip: '删除范围记录',
                        onPressed: () => _delete('range', h.id!),
                        icon: const Icon(Icons.delete_outline, size: 18))),
            if (s.mode == 'broken')
              for (final h in _broken.where((h) =>
                  '${h.actualBatch} ${h.fullCode}'.toLowerCase().contains(q)))
                ListTile(
                    title: Text(h.actualBatch),
                    subtitle: Text('${h.day}\n${h.fullCode}'),
                    isThreeLine: true,
                    onTap: () => _copy(h.fullCode),
                    trailing: IconButton(
                        tooltip: '删除破损记录',
                        onPressed: () => _delete('broken', h.id),
                        icon: const Icon(Icons.delete_outline, size: 18))),
          ]))
        ]));
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.enter, control: true):
                _accept,
            const SingleActivator(LogicalKeyboardKey.escape): _pause
          },
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final (mode, name, icon) in [
                        ('single', '箱码生成', Icons.qr_code),
                        ('range', '范围采集', Icons.view_week_outlined),
                        ('broken', '破损登记', Icons.broken_image_outlined)
                      ])
                        ChoiceChip(
                            key: ValueKey('qr-mode-$mode'),
                            avatar: Icon(icon, size: 18),
                            label: Text(name),
                            selected: s.mode == mode,
                            onSelected: (_) => _mode(mode))
                    ]),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: DesktopFeedback(
                              message: _error!,
                              kind: DesktopFeedbackKind.error,
                              onDismiss: () => setState(() => _error = null))),
                    if (_notice != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: DesktopFeedback(
                              message: _notice!,
                              kind: DesktopFeedbackKind.success,
                              onDismiss: () => setState(() => _notice = null))),
                    const SizedBox(height: 12),
                    Expanded(
                        child: LayoutBuilder(
                            builder: (c, b) => Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      SizedBox(
                                          width: b.maxWidth >= 1200 ? 320 : 280,
                                          child: SingleChildScrollView(
                                              child: _input())),
                                      const SizedBox(width: 12),
                                      Expanded(
                                          child: s.mode == 'broken'
                                              ? _records()
                                              : _preview()),
                                      if (b.maxWidth >= 1100 &&
                                          s.mode != 'broken') ...[
                                        const SizedBox(width: 12),
                                        SizedBox(width: 280, child: _records())
                                      ]
                                    ])))
                  ])));
}
