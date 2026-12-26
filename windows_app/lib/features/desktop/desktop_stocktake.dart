import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/stocktake_dao.dart';
import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';

class DesktopStocktake extends StatefulWidget {
  const DesktopStocktake({super.key, required this.database});
  final AppDatabase database;
  @override
  State<DesktopStocktake> createState() => _DesktopStocktakeState();
}

class _DesktopStocktakeState extends State<DesktopStocktake> {
  late final StocktakeDao dao = StocktakeDao(widget.database);
  StocktakeSessionBundle? bundle;
  List<StocktakeSessionRecord> history = [];
  Map<int, String> stats = {};
  int? selected;
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  bool busy = false;
  String? error;
  String query = '';
  bool get readOnly =>
      bundle?.session.status == StocktakeSessionStatus.completed.index;
  @override
  void initState() {
    super.initState();
    _history();
  }

  Future<void> _history() async {
    try {
      final h = await dao.listRecentSessions(limit: 20);
      if (mounted) setState(() => history = h);
    } catch (_) {
      if (mounted) setState(() => error = '盘点记录读取失败');
    }
  }

  Future<void> _load(int id) async {
    final b = await dao.loadSession(id);
    final s = await dao.loadFloorStatsForSession(id);
    if (mounted) {
      setState(() {
        bundle = b;
        stats = s;
        selected = b.items.any((i) => i.id == selected)
            ? selected
            : b.items.firstOrNull?.id;
      });
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
      await _history();
    } catch (_) {
      if (mounted) setState(() => error = '保存失败，请重试；已有记录保留');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> _confirm(String title) async =>
      await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(title: Text(title), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('确认'))
              ])) ??
      false;
  Future<void> _add() async {
    if (bundle == null || readOnly) return;
    final rows = await dao.listCandidateBatches();
    if (!mounted) return;
    final id = await showDialog<int>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('添加盘点批号'),
                content: SizedBox(
                    width: 520,
                    height: 360,
                    child: ListView(children: [
                      for (final r in rows.where((r) =>
                          !bundle!.items.any((i) => i.batchId == r.batchId)))
                        ListTile(
                            title: BatchIdentity(
                                database: widget.database,
                                code: r.productCode,
                                batch: r.batchCode,
                                date: r.dateBatch,
                                name: r.productName),
                            trailing: Text('${r.currentBoxes} 箱'),
                            onTap: () => Navigator.pop(c, r.batchId))
                    ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('取消'))
                ]));
    if (id != null) {
      await _run(() async {
        await dao.addItemToSession(sessionId: bundle!.session.id, batchId: id);
        await _load(bundle!.session.id);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = bundle;
    final items = b?.items ?? <StocktakeItemRecord>[];
    final visible = items
        .where((i) =>
            '${i.productCode} ${i.batchCode} ${i.dateBatch} ${i.note ?? ''}'
                .contains(query))
        .toList();
    final item = items.where((i) => i.id == selected).firstOrNull;
    return Padding(
        padding: const EdgeInsets.all(16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text('库存盘点', style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            IconButton(
                tooltip: '关闭盘点',
                onPressed: busy ? null : () => Navigator.pop(context),
                icon: const Icon(Icons.close))
          ]),
          Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            final d = await showDatePicker(
                                context: context,
                                initialDate: month,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100));
                            if (d != null) {
                              setState(() => month = DateTime(d.year, d.month));
                            }
                          },
                    icon: const Icon(Icons.calendar_month, size: 18),
                    label: Text(
                        '${month.year}-${month.month.toString().padLeft(2, '0')}')),
                FilledButton(
                    key: const ValueKey('stocktake-create'),
                    onPressed: busy
                        ? null
                        : () => _run(() async {
                              final next =
                                  await dao.createOrLoadSession(month: month);
                              await _load(next.session.id);
                            }),
                    child: const Text('新建 / 继续盘点')),
                PopupMenuButton<int>(
                    tooltip: '历史盘点',
                    onSelected: (id) => _run(() => _load(id)),
                    itemBuilder: (_) => [
                          for (final h in history)
                            PopupMenuItem(
                                value: h.id,
                                child: Text(
                                    '${h.monthKey} · ${h.status == 0 ? '未完成' : '已完成'} · #${h.id}'))
                        ],
                    child: const Padding(
                        padding: EdgeInsets.all(8), child: Text('历史记录'))),
                if (b != null) ...[
                  Text(
                      '待盘 ${items.where((i) => i.status == 0).length} · 已盘 ${items.where((i) => i.status == 1).length} · 异常 ${items.where((i) => i.status == 2).length}'),
                  TextButton(
                      onPressed: busy
                          ? null
                          : () async {
                              final date = await showDatePicker(
                                  context: context,
                                  initialDate: b.session.createdAt,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime(2100));
                              if (date != null) {
                                await _run(() async {
                                  await dao.updateSessionDate(
                                      sessionId: b.session.id, date: date);
                                  await _load(b.session.id);
                                });
                              }
                            },
                      child: const Text('记录日期')),
                  if (readOnly)
                    OutlinedButton(
                        onPressed: busy
                            ? null
                            : () => _run(() async {
                                  await dao.reopenSession(
                                      sessionId: b.session.id);
                                  await _load(b.session.id);
                                }),
                        child: const Text('继续修改'))
                  else ...[
                    TextButton(
                        onPressed: busy ? null : _add,
                        child: const Text('添加批号')),
                    OutlinedButton(
                        key: const ValueKey('stocktake-complete'),
                        onPressed: busy
                            ? null
                            : () async {
                                if (!await _confirm('完成本次盘点？')) return;
                                await _run(() async {
                                  await dao.completeSession(
                                      sessionId: b.session.id);
                                  await _load(b.session.id);
                                });
                              },
                        child: const Text('完成盘点'))
                  ],
                  IconButton(
                      tooltip: '删除盘点记录',
                      onPressed: busy
                          ? null
                          : () async {
                              if (!await _confirm('删除本次盘点及明细？')) return;
                              await _run(() async {
                                await dao.deleteSession(b.session.id);
                                if (mounted) setState(() => bundle = null);
                              });
                            },
                      icon: const Icon(Icons.delete_outline, size: 18))
                ]
              ]),
          if (error != null)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error))),
          if (busy) const LinearProgressIndicator(),
          const SizedBox(height: 12),
          if (b != null)
            SizedBox(
                width: 400,
                child: TextField(
                    decoration: const InputDecoration(
                        labelText: '产品码、批号、日期、备注',
                        prefixIcon: Icon(Icons.search)),
                    onChanged: (v) => setState(() => query = v))),
          const SizedBox(height: 12),
          Expanded(
              child: b == null
                  ? const Center(child: Text('暂无盘点记录'))
                  : LayoutBuilder(builder: (context, bounds) {
                      final list = Card(
                          margin: EdgeInsets.zero,
                          child: ListView(children: [
                            for (final i in visible)
                              ListTile(
                                  key: ValueKey('stocktake-item-${i.id}'),
                                  selected: i.id == selected,
                                  title: BatchIdentity(
                                      database: widget.database,
                                      code: i.productCode,
                                      batch: i.batchCode,
                                      date: i.dateBatch),
                                  subtitle: Text('${i.currentBoxes} 箱 · ${[
                                    '待盘',
                                    '已盘',
                                    '异常'
                                  ][i.status]}'),
                                  onTap: () => setState(() => selected = i.id))
                          ]));
                      final detail = item == null
                          ? const SizedBox.shrink()
                          : _StocktakeItemEditor(
                              key: ValueKey(
                                  'edit-${item.id}-${item.status}-${stats[item.id]}'),
                              database: widget.database,
                              item: item,
                              raw: stats[item.id],
                              readOnly: readOnly || busy,
                              onSave: (status, note, json) => _run(() async {
                                    await dao.saveFloorStats(
                                        itemId: item.id, statsJson: json);
                                    await dao.updateItem(
                                        itemId: item.id,
                                        status: status,
                                        note: note);
                                    await _load(b.session.id);
                                    if (context.mounted) {
                                      DesktopNotice.of(context).showSnackBar(
                                          const SnackBar(
                                              content: Text('盘点已保存')));
                                    }
                                  }),
                              onDelete: () async {
                                if (!await _confirm('删除该盘点条目？')) return;
                                await _run(() async {
                                  await dao.deleteItem(item.id);
                                  await _load(b.session.id);
                                });
                              });
                      if (bounds.maxWidth >= 760) {
                        return Align(
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                                width: bounds.maxWidth.clamp(0, 776),
                                child: Row(children: [
                                  SizedBox(width: 360, child: list),
                                  const SizedBox(width: 16),
                                  Expanded(child: detail)
                                ])));
                      }
                      return Column(children: [
                        Expanded(child: list),
                        const SizedBox(height: 12),
                        Expanded(child: detail)
                      ]);
                    }))
        ]));
  }
}

class _StocktakeItemEditor extends StatefulWidget {
  const _StocktakeItemEditor(
      {super.key,
      required this.database,
      required this.item,
      required this.readOnly,
      required this.raw,
      required this.onSave,
      required this.onDelete});
  final AppDatabase database;
  final StocktakeItemRecord item;
  final bool readOnly;
  final String? raw;
  final Future<void> Function(StocktakeItemStatus, String, String) onSave;
  final VoidCallback onDelete;
  @override
  State<_StocktakeItemEditor> createState() => _StocktakeItemEditorState();
}

class _StocktakeItemEditorState extends State<_StocktakeItemEditor> {
  late int status = widget.item.status;
  late final note = TextEditingController(text: widget.item.note);
  final shortage = TextEditingController();
  final boards = [for (var i = 0; i < 4; i++) TextEditingController()];
  final boxes = [for (var i = 0; i < 4; i++) TextEditingController()];
  String? error;
  @override
  void initState() {
    super.initState();
    try {
      final data = jsonDecode(widget.raw ?? '{}');
      final entries = data is List ? data : data['entries'] ?? [];
      if (data is Map) shortage.text = '${data['issueShortageBoxes'] ?? 0}';
      for (final e in entries) {
        final f = (e['floor'] as int) - 1;
        if (f >= 0 && f < 4) {
          boards[f].text = '${e['boards'] ?? 0}';
          boxes[f].text = '${e['boxes'] ?? 0}';
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final c in [note, shortage, ...boards, ...boxes]) {
      c.dispose();
    }
    super.dispose();
  }

  int get count => List.generate(
      4,
      (i) =>
          (int.tryParse(boards[i].text) ?? 0) * widget.item.boxesPerBoard +
          (int.tryParse(boxes[i].text) ?? 0)).fold(0, (a, b) => a + b);
  Future<void> save() async {
    final entries = <Map<String, int>>[];
    for (var i = 0; i < 4; i++) {
      final b = int.tryParse(boards[i].text.isEmpty ? '0' : boards[i].text),
          x = int.tryParse(boxes[i].text.isEmpty ? '0' : boxes[i].text);
      if (b == null ||
          x == null ||
          b < 0 ||
          x < 0 ||
          b > 1000000000 ||
          x > 1000000000) {
        setState(() => error = '板数、箱数须为非负整数');
        return;
      }
      entries.add({'floor': i + 1, 'boards': b, 'boxes': x});
    }
    final missing = int.tryParse(shortage.text.isEmpty ? '0' : shortage.text);
    if (missing == null || missing < 0) {
      setState(() => error = '缺箱数须为非负整数');
      return;
    }
    await widget.onSave(StocktakeItemStatus.values[status], note.text,
        jsonEncode({'entries': entries, 'issueShortageBoxes': missing}));
  }

  @override
  Widget build(BuildContext context) => Card(
      margin: EdgeInsets.zero,
      child: SingleChildScrollView(
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    BatchIdentity(
                        database: widget.database,
                        code: widget.item.productCode,
                        batch: widget.item.batchCode,
                        date: widget.item.dateBatch),
                    const SizedBox(height: 12),
                    Text(
                        '账面 ${widget.item.currentBoxes} 箱 · 已统计 $count 箱 · 差额 ${count - widget.item.currentBoxes} 箱',
                        key: const ValueKey('stocktake-count')),
                    Text(
                        '账面点数：${BoardCalculator.format(boxes: widget.item.currentBoxes, boxesPerBoard: widget.item.boxesPerBoard, boxesPerLayer: widget.item.boxesPerLayer)}'),
                    Text(
                        '已统计：${BoardCalculator.format(boxes: count, boxesPerBoard: widget.item.boxesPerBoard, boxesPerLayer: widget.item.boxesPerLayer)}'),
                    const SizedBox(height: 12),
                    SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 0, label: Text('待盘')),
                          ButtonSegment(value: 1, label: Text('已盘')),
                          ButtonSegment(value: 2, label: Text('异常'))
                        ],
                        selected: {
                          status
                        },
                        onSelectionChanged: widget.readOnly
                            ? null
                            : (v) => setState(() => status = v.first)),
                    const SizedBox(height: 16),
                    for (var i = 0; i < 4; i++)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(children: [
                            Text('${i + 1}楼'),
                            const SizedBox(width: 12),
                            Expanded(
                                child: TextField(
                                    key: ValueKey('stocktake-boards-${i + 1}'),
                                    controller: boards[i],
                                    enabled: !widget.readOnly,
                                    decoration:
                                        const InputDecoration(labelText: '板数'),
                                    onChanged: (_) => setState(() {}))),
                            const SizedBox(width: 12),
                            Expanded(
                                child: TextField(
                                    key: ValueKey('stocktake-boxes-${i + 1}'),
                                    controller: boxes[i],
                                    enabled: !widget.readOnly,
                                    decoration:
                                        const InputDecoration(labelText: '箱数'),
                                    onChanged: (_) => setState(() {})))
                          ])),
                    if (status == 2)
                      TextField(
                          controller: shortage,
                          enabled: !widget.readOnly,
                          decoration: const InputDecoration(labelText: '缺箱数')),
                    const SizedBox(height: 12),
                    TextField(
                        controller: note,
                        enabled: !widget.readOnly,
                        decoration: const InputDecoration(labelText: '盘点备注')),
                    if (error != null) Text(error!),
                    const SizedBox(height: 16),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      IconButton(
                          tooltip: '删除条目',
                          onPressed: widget.readOnly ? null : widget.onDelete,
                          icon: const Icon(Icons.delete_outline)),
                      const SizedBox(width: 12),
                      FilledButton(
                          key: const ValueKey('stocktake-save'),
                          onPressed: widget.readOnly ? null : save,
                          child: const Text('保存盘点'))
                    ])
                  ]))));
}
