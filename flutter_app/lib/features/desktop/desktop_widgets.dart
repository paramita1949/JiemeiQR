import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/orders/order_detail_screen.dart';
import 'desktop_data.dart';
import 'desktop_preferences.dart';

String desktopOrderStatus(OrderStatus status) => switch (status) {
      OrderStatus.pending => '待拣货',
      OrderStatus.picked => '已拣货',
      OrderStatus.done => '已出库',
    };
Widget _loading() => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()));
Widget _error(String text) =>
    Padding(padding: const EdgeInsets.all(20), child: Text(text));

class DesktopDashboard extends StatefulWidget {
  const DesktopDashboard(
      {super.key,
      required this.database,
      required this.workspace,
      required this.onOpenModule,
      required this.onNewOrder,
      this.legacyTheme,
      this.refreshToken = 0});
  final AppDatabase database;
  final DesktopWorkspace workspace;
  final ValueChanged<String> onOpenModule;
  final VoidCallback onNewOrder;
  final int refreshToken;
  final ThemeData? legacyTheme;
  @override
  State<DesktopDashboard> createState() => _DesktopDashboardState();
}

class _DesktopDashboardState extends State<DesktopDashboard> {
  late Future<DesktopOverview> _overview;
  @override
  void initState() {
    super.initState();
    _overview = DesktopData(widget.database).overview();
  }

  @override
  void didUpdateWidget(DesktopDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database ||
        oldWidget.refreshToken != widget.refreshToken) {
      _overview = DesktopData(widget.database).overview();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.workspace,
        builder: (context, _) {
          final workspace = widget.workspace;
          return ListView(padding: const EdgeInsets.all(16), children: [
            if (workspace.warning != null) Text(workspace.warning!),
            if (workspace.editing) _library(),
            LayoutBuilder(builder: (context, constraints) {
              final available = constraints.maxWidth;
              return Wrap(spacing: 12, runSpacing: 12, children: [
                for (var i = 0; i < workspace.widgets.length; i++)
                  _card(
                      workspace.widgets[i],
                      i,
                      available < 650
                          ? available
                          : available < 1100 &&
                                  ['summary', 'order-workbench', 'flow-trend']
                                      .contains(workspace.widgets[i].type)
                              ? available
                              : available < 1100
                                  ? (available - 12) / 2
                                  : (available + 12) *
                                          workspace.widgets[i].span /
                                          12 -
                                      12),
              ]);
            }),
            if (workspace.widgets.isEmpty)
              const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('暂无组件；点击“自定义布局”添加。')),
            if (workspace.editing)
              DragTarget<String>(
                onAcceptWithDetails: (details) => _drop(details.data),
                builder: (_, candidate, rejected) => Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(22),
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: const Center(child: Text('拖到这里放在末尾，也可使用移动按钮')),
                ),
              ),
          ]);
        },
      );
  void _drop(String data, {String? before}) {
    if (data.startsWith('add:')) {
      widget.workspace.add(data.substring(4), before: before);
    }
    if (data.startsWith('move:')) {
      widget.workspace.move(data.substring(5), before: before);
    }
  }

  Widget _library() => Card(
          child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('组件库 · 拖入或点击添加；保存前不更改已保存布局'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final entry in desktopWidgetTitles.entries)
              Draggable<String>(
                data: 'add:${entry.key}',
                maxSimultaneousDrags: widget.workspace.saving ||
                        widget.workspace.widgets.any((x) => x.type == entry.key)
                    ? 0
                    : 1,
                feedback: _feedback(entry.value),
                child: OutlinedButton.icon(
                    onPressed: widget.workspace.saving ||
                            widget.workspace.widgets
                                .any((x) => x.type == entry.key)
                        ? null
                        : () => widget.workspace.add(entry.key),
                    icon: const Icon(Icons.add, size: 16),
                    label: Text(entry.value)),
              ),
          ]),
        ]),
      ));
  Widget _feedback(String title) => Material(
      elevation: 4,
      child: Padding(padding: const EdgeInsets.all(12), child: Text(title)));
  Widget _card(DesktopWidgetConfig config, int index, double width) {
    final workspace = widget.workspace;
    final title = desktopWidgetTitles[config.type] ?? '不可用组件 · ${config.type}';
    final card = SizedBox(
        width: width,
        child: Card(
            margin: EdgeInsets.zero,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                      padding: const EdgeInsets.all(10),
                      child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (workspace.editing)
                              Draggable<String>(
                                  data: 'move:${config.id}',
                                  maxSimultaneousDrags:
                                      workspace.saving ? 0 : 1,
                                  feedback: _feedback(title),
                                  child: const Tooltip(
                                      message: '拖动排序（也可使用移动按钮）',
                                      child: Icon(Icons.drag_indicator,
                                          size: 20))),
                            Text(title,
                                style: Theme.of(context).textTheme.titleSmall),
                            if (workspace.editing) ...[
                              IconButton(
                                  tooltip: '上移$title',
                                  icon:
                                      const Icon(Icons.arrow_upward, size: 18),
                                  onPressed: index == 0 || workspace.saving
                                      ? null
                                      : () => workspace.move(config.id,
                                          before:
                                              workspace.widgets[index - 1].id)),
                              IconButton(
                                  tooltip: '下移$title',
                                  icon: const Icon(Icons.arrow_downward,
                                      size: 18),
                                  onPressed: index ==
                                              workspace.widgets.length - 1 ||
                                          workspace.saving
                                      ? null
                                      : () => workspace.move(config.id,
                                          before: index + 2 <
                                                  workspace.widgets.length
                                              ? workspace.widgets[index + 2].id
                                              : null)),
                              Semantics(
                                  label: '$title宽度',
                                  child: DropdownButton<int>(
                                      value: config.span,
                                      items: [
                                        for (final span in [4, 6, 8, 12])
                                          if (config.type == 'summary'
                                              ? span == 12
                                              : config.type == 'order-workbench'
                                                  ? span >= 8
                                                  : true)
                                            DropdownMenuItem(
                                                value: span,
                                                child: Text('$span / 12'))
                                      ],
                                      onChanged: workspace.saving
                                          ? null
                                          : (value) => workspace.resize(
                                              config.id, value!))),
                              if (['order-trend', 'flow-trend']
                                  .contains(config.type))
                                Semantics(
                                    label: '$title周期',
                                    child: DropdownButton<String>(
                                        value: config.period,
                                        items: const [
                                          DropdownMenuItem(
                                              value: 'week',
                                              child: Text('7 天')),
                                          DropdownMenuItem(
                                              value: 'month',
                                              child: Text('6 个月'))
                                        ],
                                        onChanged: workspace.saving
                                            ? null
                                            : (v) => workspace.setPeriod(
                                                config.id, v!))),
                              IconButton(
                                  tooltip: '移除$title',
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: workspace.saving
                                      ? null
                                      : () => workspace.remove(config.id)),
                            ],
                          ])),
                  const Divider(height: 1),
                  if (workspace.editing)
                    Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(config.known
                            ? '布局编辑预览 · 业务数据未修改'
                            : '不支持此组件，可保留或移除。'))
                  else
                    _body(config),
                ])));
    if (!workspace.editing) return card;
    return DragTarget<String>(
        onAcceptWithDetails: (details) =>
            _drop(details.data, before: config.id),
        builder: (_, candidate, rejected) => DecoratedBox(
            decoration: BoxDecoration(
                border: candidate.isEmpty
                    ? null
                    : Border(
                        top: BorderSide(
                            width: 3,
                            color: Theme.of(context).colorScheme.primary))),
            child: card));
  }

  Widget _body(DesktopWidgetConfig config) {
    switch (config.type) {
      case 'summary':
      case 'inventory':
        return FutureBuilder<DesktopOverview>(
            future: _overview,
            builder: (context, snapshot) {
              if (snapshot.hasError) return _error('库存概览读取失败，请刷新重试。');
              if (!snapshot.hasData) return _loading();
              final data = snapshot.data!;
              return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(spacing: 24, runSpacing: 16, children: [
                    _metric('实物库存（件）', data.inventoryPieces),
                    _metric('冻结库存（箱）', data.frozenBoxes),
                    if (config.type == 'summary') ...[
                      _metric('今日订单', data.todayOrders),
                      _metric('未完成订单', data.unfinishedOrders)
                    ],
                    TextButton(
                        onPressed: () => widget.onOpenModule('inventory'),
                        child: const Text('查看库存明细')),
                  ]));
            });
      case 'order-workbench':
        return SizedBox(
            height: 650,
            child: DesktopOrderWorkbench(
                key: ValueKey('board-orders-${widget.refreshToken}'),
                database: widget.database,
                legacyTheme: widget.legacyTheme,
                onNewOrder: widget.onNewOrder,
                onOpenOrderList: () => widget.onOpenModule('order-list')));
      case 'shortcuts':
        return Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final entry in const {
                'orders': '订单工作台',
                'inventory': '库存明细',
                'calendar': '出库日历',
                'delivery': '交货计划',
                'qr': 'QR 箱码',
                'base': '基础信息',
                'attendance': '考勤',
                'transfer': '备份与传输'
              }.entries)
                OutlinedButton(
                    onPressed: () => widget.onOpenModule(entry.key),
                    child: Text(entry.value)),
            ]));
      case 'order-trend':
      case 'month-total':
      case 'flow-trend':
        return _DesktopChart(
            key: ValueKey('${config.id}-${widget.refreshToken}'),
            database: widget.database,
            config: config);
      default:
        return _error('此组件由其他版本创建，已保留配置。自定义布局中可移除或替换。');
    }
  }

  Widget _metric(String label, int value) => SizedBox(
      width: 180,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label),
        const SizedBox(height: 8),
        Text('$value', style: Theme.of(context).textTheme.headlineMedium)
      ]));
}

/// C workbench: one real detail screen beside a virtualized, watched list.
class DesktopOrderWorkbench extends StatefulWidget {
  const DesktopOrderWorkbench(
      {super.key,
      required this.database,
      required this.onNewOrder,
      required this.onOpenOrderList,
      this.legacyTheme});
  final AppDatabase database;
  final VoidCallback onNewOrder;
  final VoidCallback onOpenOrderList;
  final ThemeData? legacyTheme;
  @override
  State<DesktopOrderWorkbench> createState() => _DesktopOrderWorkbenchState();
}

class _DesktopOrderWorkbenchState extends State<DesktopOrderWorkbench> {
  final _search = TextEditingController();
  StreamSubscription<List<DesktopOrderRow>>? _subscription;
  Timer? _debounce;
  List<DesktopOrderRow> _rows = [];
  OrderStatus? _status;
  int? _selected;
  int _offset = 0, _generation = 0, _detailRevision = 0;
  bool _loading = true, _failed = false;
  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(DesktopOrderWorkbench oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database) {
      _selected = null;
      _offset = 0;
      _detailRevision++;
      _watch();
    }
  }

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    _subscription?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _watch() {
    final generation = ++_generation;
    _subscription?.cancel();
    _loading = true;
    _failed = false;
    _subscription = DesktopData(widget.database)
        .watchOrders(search: _search.text, status: _status, offset: _offset)
        .listen((rows) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _rows = rows;
        _loading = false;
        if (!rows.any((row) => row.id == _selected)) {
          _selected = rows.firstOrNull?.id;
        }
      });
    }, onError: (Object error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                      width: 220,
                      child: TextField(
                          controller: _search,
                          decoration: const InputDecoration(
                              labelText: '运单号／商家',
                              prefixIcon: Icon(Icons.search),
                              isDense: true),
                          onChanged: (_) {
                            _debounce?.cancel();
                            _debounce =
                                Timer(const Duration(milliseconds: 250), () {
                              if (mounted) {
                                setState(() {
                                  _offset = 0;
                                  _watch();
                                });
                              }
                            });
                          })),
                  DropdownButton<OrderStatus?>(
                      value: _status,
                      hint: const Text('全部状态'),
                      items: [
                        const DropdownMenuItem(
                            value: null, child: Text('全部状态')),
                        for (final status in OrderStatus.values)
                          DropdownMenuItem(
                              value: status,
                              child: Text(desktopOrderStatus(status)))
                      ],
                      onChanged: (v) => setState(() {
                            _status = v;
                            _offset = 0;
                            _watch();
                          })),
                  FilledButton.icon(
                      onPressed: widget.onNewOrder,
                      icon: const Icon(Icons.add),
                      label: const Text('新增订单')),
                  TextButton(
                      onPressed: widget.onOpenOrderList,
                      child: const Text('完整订单列表')),
                  IconButton(
                      tooltip: '刷新订单与详情',
                      icon: const Icon(Icons.refresh),
                      onPressed: () => setState(() {
                            _detailRevision++;
                            _watch();
                          })),
                ])),
        Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _failed
                    ? _error('订单读取失败，请点击刷新重试。')
                    : LayoutBuilder(builder: (context, constraints) {
                        final list = _list();
                        final selected = _selected;
                        final detail = selected == null
                            ? const Center(child: Text('暂无订单，新增订单或调整筛选。'))
                            : Navigator(
                                key: ValueKey(
                                    'detail-${identityHashCode(widget.database)}-$_selected-$_detailRevision'),
                                // Isolate existing pop-on-delete from the application navigator.
                                onGenerateRoute: (_) => PageRouteBuilder<void>(
                                    transitionDuration: Duration.zero,
                                    reverseTransitionDuration: Duration.zero,
                                    pageBuilder: (_, animation, secondary) =>
                                        Theme(
                                            data:
                                                widget.legacyTheme ??
                                                    ThemeData.light(
                                                        useMaterial3: true),
                                            child: OrderDetailScreen(
                                                database: widget.database,
                                                orderId: selected,
                                                onFinished: (deleted) =>
                                                    _onOrderFinished(
                                                        selected, deleted)))));
                        if (constraints.maxWidth < 720) {
                          return Column(children: [
                            SizedBox(height: 170, child: list),
                            const Divider(height: 1),
                            Expanded(child: detail)
                          ]);
                        }
                        return Row(children: [
                          SizedBox(width: 270, child: list),
                          const VerticalDivider(width: 1),
                          Expanded(child: detail)
                        ]);
                      })),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(children: [
              Text('第 ${_offset ~/ 50 + 1} 页 · ${_rows.length} 条'),
              const Spacer(),
              IconButton(
                  tooltip: '上一页',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _offset == 0 || _loading
                      ? null
                      : () => setState(() {
                            _offset -= 50;
                            _watch();
                          })),
              IconButton(
                  tooltip: '下一页',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _rows.length < 50 || _loading
                      ? null
                      : () => setState(() {
                            _offset += 50;
                            _watch();
                          })),
            ])),
      ]);
  void _onOrderFinished(int orderId, bool deleted) {
    // A watched deletion may already have selected the next row. Do not
    // accidentally clear that new selection when the old callback completes.
    if (!mounted || _selected != orderId) {
      return;
    }
    setState(() {
      if (deleted) {
        _selected = _rows.where((row) => row.id != orderId).firstOrNull?.id;
      }
      _detailRevision++;
    });
  }

  Widget _list() => ListView.builder(
      itemCount: _rows.length,
      itemBuilder: (context, i) {
        final row = _rows[i];
        return ListTile(
            key: ValueKey('desktop-order-${row.id}'),
            selected: row.id == _selected,
            selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
            title: Text('${row.urgent ? '加急 · ' : ''}${row.waybill}',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
                '${row.merchant} · ${row.date.month}/${row.date.day} · '
                '${desktopOrderStatus(row.status)} · ${row.boxes} 箱',
                maxLines: 3,
                overflow: TextOverflow.ellipsis),
            onTap: () => setState(() {
                  _selected = row.id;
                }));
      });
}

class _DesktopChart extends StatefulWidget {
  const _DesktopChart(
      {super.key, required this.database, required this.config});
  final AppDatabase database;
  final DesktopWidgetConfig config;
  @override
  State<_DesktopChart> createState() => _DesktopChartState();
}

class _DesktopChartState extends State<_DesktopChart> {
  late Future<List<DesktopChartPoint>> _future;
  bool get _flow => widget.config.type == 'flow-trend';
  bool get _monthly =>
      widget.config.type == 'month-total' || widget.config.period == 'month';
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_DesktopChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.database != widget.database ||
        oldWidget.config.period != widget.config.period) {
      _load();
    }
  }

  void _load() => _future = DesktopData(widget.database)
      .chart(monthly: _monthly, count: _monthly ? 6 : 7);
  @override
  Widget build(BuildContext context) => FutureBuilder<List<DesktopChartPoint>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _error('统计读取失败，请刷新重试。');
        if (!snapshot.hasData) return _loading();
        final points = snapshot.data!;
        final first = points.map((x) => _flow ? x.inbound : x.orders).toList();
        final second = _flow ? points.map((x) => x.outbound).toList() : <int>[];
        return Padding(
            padding: const EdgeInsets.all(12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_flow
                  ? '入库／出库数量（箱），不含财务金额'
                  : _monthly
                      ? '最近 6 个月订单数（按订单日期）'
                      : '最近 7 天订单数（按订单日期）'),
              const SizedBox(height: 12),
              Semantics(
                  label: '数量趋势图，详细数值见下方表格',
                  child: SizedBox(
                      height: 140,
                      width: double.infinity,
                      child: CustomPaint(
                          painter: _ChartPainter(
                              first,
                              second,
                              Theme.of(context).colorScheme.primary,
                              Theme.of(context).colorScheme.tertiary,
                              Theme.of(context).colorScheme.outlineVariant)))),
              if (_flow) const Text('主色：入库 · 辅色：出库'),
              ExpansionTile(
                  title: const Text('查看数据与统计口径'),
                  tilePadding: EdgeInsets.zero,
                  children: [
                    const Text('空日期显示 0。入库含初始／调整入库；出库含订单／调拨／损耗出库。'),
                    for (final p in points)
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(children: [
                            Expanded(child: Text(p.label)),
                            Text(_flow
                                ? '入 ${p.inbound} / 出 ${p.outbound} 箱'
                                : '${p.orders} 单')
                          ])),
                  ]),
            ]));
      });
}

class _ChartPainter extends CustomPainter {
  _ChartPainter(
      this.first, this.second, this.primary, this.secondary, this.grid);
  final List<int> first, second;
  final Color primary, secondary, grid;
  @override
  void paint(Canvas canvas, Size size) {
    final maximum = math.max(1, [...first, ...second].fold<int>(0, math.max));
    const top = 12.0;
    final height = size.height - 24;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = top + height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    void series(List<int> values, Color color) {
      if (values.isEmpty) return;
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final x = 8 + (size.width - 16) * i / math.max(1, values.length - 1);
        final y = top + height * (1 - values[i] / maximum);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        canvas.drawCircle(Offset(x, y), 3, Paint()..color = color);
      }
      canvas.drawPath(path, paint);
    }

    series(first, primary);
    series(second, secondary);
  }

  @override
  bool shouldRepaint(_ChartPainter oldDelegate) => true;
}
