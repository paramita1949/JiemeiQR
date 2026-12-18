import 'desktop_status_badge.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'desktop_canvas.dart';
import 'desktop_order_detail.dart';
import 'desktop_data.dart';
import 'desktop_preferences.dart';
import 'desktop_workspaces.dart';
import 'desktop_dates.dart';
import 'desktop_operation_components.dart';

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
      this.refreshToken = 0,
      this.onExpandModule,
      this.taskContext});
  final AppDatabase database;
  final DesktopWorkspace workspace;
  final DesktopTaskContext? taskContext;
  final ValueChanged<String> onOpenModule;
  final void Function(String module, String source)? onExpandModule;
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
  Widget build(BuildContext context) => DesktopCanvas(
      workspace: widget.workspace,
      componentBuilder: (config) {
        if (['order-workbench', 'order-trend', 'month-total', 'flow-trend']
            .contains(config.type)) {
          return _body(config);
        }
        return SingleChildScrollView(child: _body(config));
      });

  void _open(String module, String source) {
    widget.workspace.selectedComponentId = source;
    if (widget.onExpandModule != null) {
      widget.onExpandModule!(module, source);
    } else {
      widget.onOpenModule(module);
    }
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
                        onPressed: () => _open('inventory', config.id),
                        child: const Text('查看库存明细')),
                  ]));
            });
      case 'order-workbench':
        return _CanvasOrderPreview(
            database: widget.database,
            range: widget.taskContext?.dateRange,
            onOpenOrder: (id) {
              widget.taskContext?.linkedOrderId = id;
              widget.taskContext?.selectedOrderId = id;
              _open('orders', config.id);
            },
            onOpen: () => _open('orders', config.id));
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
                'transfer': '备份与传输'
              }.entries)
                OutlinedButton(
                    onPressed: () => _open(entry.key, config.id),
                    child: Text(entry.value)),
            ]));
      case 'order-status':
      case 'stock-ranking':
        return DesktopOperationalComponent(
            key: ValueKey('${config.id}-${widget.refreshToken}'),
            database: widget.database,
            type: config.type,
            onOpenOrders: () => _open('orders', config.id),
            onOpenInventory: () => _open('inventory', config.id));
      case 'time-tools':
        return Padding(
            padding: const EdgeInsets.all(16),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('工作台订单日期', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              DesktopDateControl(
                  value: widget.taskContext?.dateRange,
                  label: '日期范围',
                  onChanged: (r) =>
                      setState(() => widget.taskContext?.dateRange = r)),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (label, days) in [
                  ('今天', 0),
                  ('近 7 天', 6),
                  ('近 30 天', 29)
                ])
                  ActionChip(
                      label: Text(label),
                      onPressed: () {
                        final day = desktopDay(DateTime.now());
                        setState(() => widget.taskContext?.dateRange =
                            DateTimeRange(
                                start: day.subtract(Duration(days: days)),
                                end: day));
                      })
              ]),
              const SizedBox(height: 12),
              Text('筛选本工作台订单预览与工作区；趋势卡保留其标明的独立统计口径',
                  style: Theme.of(context).textTheme.bodySmall),
            ]));
      case 'date-range':
        return DesktopDatePanel(
          value: widget.taskContext?.dateRange,
          title: '工作台时间 · 订单/出库筛选',
          onApply: (range) {
            setState(() {
              widget.taskContext?.dateRange = range;
            });
          },
        );
      case 'order-trend':
      case 'month-total':
      case 'flow-trend':
        return _DesktopChart(
            key: ValueKey('${config.id}-${widget.refreshToken}'),
            database: widget.database,
            config: config);
      default:
        final module = desktopComponentModules[config.type];
        if (module != null) {
          return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(desktopComponentIcon(config.type), size: 20),
                      const SizedBox(width: 8),
                      Flexible(
                          child: Text(config.title,
                              style: Theme.of(context).textTheme.titleMedium))
                    ]),
                    const SizedBox(height: 12),
                    const Text('在当前工作台展开操作，返回后保留组件布局。'),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                        key: ValueKey('desktop-component-open-${config.type}'),
                        onPressed: () => _open(module, config.id),
                        icon: const Icon(Icons.open_in_full, size: 18),
                        label: const Text('展开功能')),
                  ]));
        }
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
      this.legacyTheme,
      this.initialSelectedOrderId,
      this.taskContext,
      this.onOpenBatch});
  final DesktopTaskContext? taskContext;
  final ValueChanged<int>? onOpenBatch;
  final int? initialSelectedOrderId;
  final AppDatabase database;
  final VoidCallback onNewOrder;
  final VoidCallback onOpenOrderList;
  final ThemeData? legacyTheme;
  @override
  State<DesktopOrderWorkbench> createState() => _DesktopOrderWorkbenchState();
}

class _DesktopOrderWorkbenchState extends State<DesktopOrderWorkbench> {
  final _search = TextEditingController();
  int _contextGeneration = 0;
  StreamSubscription<List<DesktopOrderRow>>? _subscription;
  Timer? _debounce;
  List<DesktopOrderRow> _rows = [];
  OrderStatus? _status;
  int? _selected;
  int _offset = 0, _generation = 0, _detailRevision = 0;
  bool _loading = true, _failed = false;
  String _view = 'orders';
  @override
  void initState() {
    super.initState();
    final task = widget.taskContext;
    _contextGeneration = task?.databaseGeneration ?? 0;
    _view = task?.orderView ?? 'orders';
    _search.text = task?.orderQuery ?? '';
    _status = task?.orderStatus == null
        ? null
        : OrderStatus.values[task!.orderStatus!];
    _offset = task?.orderOffset ?? 0;
    _selected = widget.initialSelectedOrderId ?? task?.selectedOrderId;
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
    _rememberContext();
    _generation++;
    _debounce?.cancel();
    _subscription?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _rememberContext() {
    final task = widget.taskContext;
    if (task == null || task.databaseGeneration != _contextGeneration) return;
    task.orderView = _view;
    task.orderQuery = _search.text;
    task.orderStatus = _status?.index;
    task.orderOffset = _offset;
    task.selectedOrderId = _selected;
  }

  void _watch() {
    _rememberContext();
    final generation = ++_generation;
    _subscription?.cancel();
    _loading = true;
    _failed = false;
    _subscription = DesktopData(widget.database)
        .watchOrders(
            search: _search.text,
            status: _status,
            offset: _offset,
            range: widget.taskContext?.dateRange,
            urgentOnly: widget.taskContext?.urgentOnly ?? false,
            exceptionOnly: widget.taskContext?.exceptionOnly ?? false,
            pickedOnly: widget.taskContext?.pickedOnly ?? false,
            batchId: widget.taskContext?.linkedBatchId,
            orderId: widget.taskContext?.linkedOrderId)
        .listen((rows) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _rows = rows;
        _loading = false;
        if (!rows.any((row) => row.id == _selected)) {
          _selected = rows.firstOrNull?.id;
        }
        _rememberContext();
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
  Widget build(BuildContext context) => LayoutBuilder(
      builder: (context, viewport) => Column(children: [
            Card(
                margin: const EdgeInsets.all(12),
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                              width: viewport.maxWidth >= 900 ? 240 : 180,
                              child: TextField(
                                  controller: _search,
                                  decoration: const InputDecoration(
                                      labelText: '运单／商家／产品／批号',
                                      prefixIcon: Icon(Icons.search),
                                      isDense: true),
                                  onChanged: (_) {
                                    _offset = 0;
                                    _rememberContext();
                                    _debounce?.cancel();
                                    _debounce = Timer(
                                        const Duration(milliseconds: 250), () {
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
                          DesktopDateControl(
                              value: widget.taskContext?.dateRange,
                              onChanged: (range) => setState(() {
                                    widget.taskContext?.dateRange = range;
                                    _offset = 0;
                                    _watch();
                                  })),
                          if (viewport.maxWidth >= 900)
                            for (final entry in [
                              ('加急', widget.taskContext?.urgentOnly ?? false),
                              (
                                '异常',
                                widget.taskContext?.exceptionOnly ?? false
                              ),
                              ('已拣商品', widget.taskContext?.pickedOnly ?? false)
                            ])
                              FilterChip(
                                  label: Text(entry.$1),
                                  selected: entry.$2,
                                  onSelected: (value) => setState(() {
                                        if (entry.$1 == '加急') {
                                          widget.taskContext?.urgentOnly =
                                              value;
                                        } else if (entry.$1 == '异常') {
                                          widget.taskContext?.exceptionOnly =
                                              value;
                                        } else {
                                          widget.taskContext?.pickedOnly =
                                              value;
                                        }
                                        _offset = 0;
                                        _watch();
                                      })),
                          if (widget.taskContext?.linkedOrderId != null ||
                              widget.taskContext?.linkedBatchId != null)
                            InputChip(
                                label: const Text('关联对象'),
                                onDeleted: () => setState(() {
                                      widget.taskContext?.linkedOrderId = null;
                                      widget.taskContext?.linkedBatchId = null;
                                      _watch();
                                    })),
                          if (viewport.maxWidth < 900)
                            PopupMenuButton<String>(
                                tooltip: '订单筛选与视图',
                                icon: const Icon(Icons.filter_alt_outlined),
                                onSelected: (value) => setState(() {
                                      if (value == 'urgent') {
                                        widget.taskContext?.urgentOnly =
                                            !(widget.taskContext?.urgentOnly ??
                                                false);
                                      }
                                      if (value == 'exception') {
                                        widget.taskContext?.exceptionOnly =
                                            !(widget.taskContext
                                                    ?.exceptionOnly ??
                                                false);
                                      }
                                      if (value == 'picked') {
                                        widget.taskContext?.pickedOnly =
                                            !(widget.taskContext?.pickedOnly ??
                                                false);
                                      }
                                      if (value == 'orders' ||
                                          value == 'restock' ||
                                          value == 'picked-view') {
                                        _view = value;
                                      }
                                      _watch();
                                    }),
                                itemBuilder: (_) => [
                                      CheckedPopupMenuItem(
                                          value: 'urgent',
                                          checked:
                                              widget.taskContext?.urgentOnly ??
                                                  false,
                                          child: const Text('仅加急')),
                                      CheckedPopupMenuItem(
                                          value: 'exception',
                                          checked: widget
                                                  .taskContext?.exceptionOnly ??
                                              false,
                                          child: const Text('仅异常')),
                                      CheckedPopupMenuItem(
                                          value: 'picked',
                                          checked:
                                              widget.taskContext?.pickedOnly ??
                                                  false,
                                          child: const Text('含已拣商品')),
                                      const PopupMenuItem(
                                          value: 'orders', child: Text('运单列表')),
                                      const PopupMenuItem(
                                          value: 'restock',
                                          child: Text('待补货汇总')),
                                      const PopupMenuItem(
                                          value: 'picked-view',
                                          child: Text('已拣汇总')),
                                    ]),
                          if (viewport.maxWidth >= 900)
                            FilledButton.icon(
                                onPressed: widget.onNewOrder,
                                icon: const Icon(Icons.add),
                                label: const Text('新建运单'))
                          else
                            IconButton(
                                tooltip: '新建运单',
                                onPressed: widget.onNewOrder,
                                icon: const Icon(Icons.add)),
                          IconButton(
                              tooltip: '刷新订单与详情',
                              icon: const Icon(Icons.refresh),
                              onPressed: () => setState(() {
                                    _detailRevision++;
                                    _watch();
                                  })),
                        ]))),
            if (viewport.maxWidth >= 1000)
              Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(children: [
                    SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                              value: 'orders',
                              label: Text('运单列表'),
                              icon: Icon(Icons.receipt_long_outlined)),
                          ButtonSegment(value: 'restock', label: Text('待补货汇总')),
                          ButtonSegment(
                              value: 'picked-view', label: Text('已拣汇总'))
                        ],
                        selected: {
                          _view
                        },
                        onSelectionChanged: (values) =>
                            setState(() => _view = values.first)),
                    const SizedBox(width: 16),
                    Expanded(
                        child: Text('按时间与业务状态查询 · 商品和批号可关联库存',
                            style: Theme.of(context).textTheme.bodySmall))
                  ])),
            Expanded(
                child: _view != 'orders'
                    ? _aggregates()
                    : _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _failed
                            ? _error('订单读取失败，请点击刷新重试。')
                            : LayoutBuilder(builder: (context, constraints) {
                                final list = _list();
                                final selected = _selected;
                                final detail = selected == null
                                    ? const Center(
                                        child: Text('暂无订单，新增订单或调整筛选。'))
                                    : DesktopOrderDetail(
                                        key: ValueKey(
                                            'native-detail-$selected-$_detailRevision'),
                                        database: widget.database,
                                        onOpenBatch: widget.onOpenBatch,
                                        task: widget.taskContext,
                                        orderId: selected,
                                        onFinished: (deleted) =>
                                            _onOrderFinished(
                                                selected, deleted));
                                if (constraints.maxWidth < 600) {
                                  return Column(children: [
                                    SizedBox(height: 170, child: list),
                                    const Divider(height: 1),
                                    Expanded(child: detail)
                                  ]);
                                }
                                return Row(children: [
                                  SizedBox(
                                      width: constraints.maxWidth >= 1100
                                          ? 288
                                          : 220,
                                      child: list),
                                  const VerticalDivider(width: 1),
                                  Expanded(child: detail)
                                ]);
                              })),
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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
          ]));
  Widget _aggregates() => FutureBuilder<List<OrderRestockAggregate>>(
      future: OrderDao(widget.database).orderRestockAggregates(
          status: _status,
          dateRange: widget.taskContext?.dateRange,
          urgentOnly: widget.taskContext?.urgentOnly ?? false,
          pickedOnly: _view == 'picked-view',
          unfinishedOnly: true),
      builder: (context, s) {
        if (s.hasError) return _error('汇总读取失败，请重试');
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final rows = s.data!
            .where((r) => [
                  r.productCode,
                  r.actualBatch,
                  r.dateBatch,
                  r.location ?? ''
                ].join(' ').contains(_search.text.trim()))
            .toList();
        return Card(
            margin: const EdgeInsets.all(12),
            child: Column(children: [
              Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_view == 'picked-view'
                      ? '已拣未完成商品汇总 · 沿用原库存算法'
                      : '未拣商品待补货汇总 · 沿用原库存算法')),
              const Divider(height: 1),
              Expanded(
                  child: ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final r = rows[i];
                        return ListTile(
                            title: Text(
                                '${r.productCode} · ${r.actualBatch} / ${r.dateBatch}'),
                            subtitle: Text(
                                '库位 ${r.location ?? '未填写'} · 需求 ${r.totalBoxes} 箱 · 实物 ${r.actualInventoryBoxes} 箱 · 预留后可用 ${r.availableAfterReserveBoxes} 箱'),
                            trailing: const Icon(Icons.arrow_forward),
                            onTap: widget.onOpenBatch == null
                                ? null
                                : () => widget.onOpenBatch!(r.batchId));
                      })),
            ]));
      });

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
        final selected = row.id == _selected,
            colors = Theme.of(context).colorScheme;
        return Material(
            color: selected ? colors.primaryContainer : colors.surface,
            child: InkWell(
                key: ValueKey('desktop-order-${row.id}'),
                onTap: () => setState(() {
                      _selected = row.id;
                      _rememberContext();
                    }),
                child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                        border: Border(
                            left: BorderSide(
                                color: selected
                                    ? colors.primary
                                    : Colors.transparent,
                                width: 3),
                            bottom: BorderSide(color: colors.outlineVariant))),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(
                                child: Text(row.waybill,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600))),
                            Text(desktopOrderStatus(row.status),
                                style: TextStyle(
                                    fontSize: 12, color: colors.primary))
                          ]),
                          const SizedBox(height: 8),
                          Text(row.merchant,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 8),
                          Row(children: [
                            Text('${row.date.month}/${row.date.day}',
                                style: const TextStyle(fontSize: 12)),
                            const Spacer(),
                            Text('${row.boxes} 箱',
                                style: const TextStyle(fontSize: 12)),
                            if (row.urgent)
                              const Padding(
                                  padding: EdgeInsets.only(left: 6),
                                  child: Icon(Icons.priority_high, size: 16))
                          ]),
                        ]))));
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
        final sum = first.fold<int>(0, (n, v) => n + v),
            out = second.fold<int>(0, (n, v) => n + v);
        return Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                        child: Text(
                            _flow
                                ? '入库 / 出库（箱）'
                                : _monthly
                                    ? '最近 6 个月 · 订单量'
                                    : '最近 7 天 · 订单量',
                            style: Theme.of(context).textTheme.bodySmall)),
                    IconButton(
                        tooltip: '查看数据与统计口径',
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (c) => AlertDialog(
                                    title: const Text('统计数据与口径'),
                                    content: SizedBox(
                                        width: 480,
                                        height: 320,
                                        child: ListView(children: [
                                          Text(_flow
                                              ? '按库存流水日期；入库含初始/调整，出库含订单/调拨/损耗。不含财务金额。'
                                              : '按订单日期统计订单数；没有数据的日期显示 0。'),
                                          const SizedBox(height: 12),
                                          for (final p in points)
                                            ListTile(
                                                dense: true,
                                                title: Text(p.label),
                                                trailing: Text(_flow
                                                    ? '入 ${p.inbound} / 出 ${p.outbound} 箱'
                                                    : '${p.orders} 单'))
                                        ])),
                                    actions: [
                                      TextButton(
                                          onPressed: () => Navigator.pop(c),
                                          child: const Text('关闭'))
                                    ])),
                        icon: const Icon(Icons.info_outline, size: 18))
                  ]),
                  Wrap(spacing: 16, children: [
                    Text(_flow ? '入库 $sum 箱' : '合计 $sum 单',
                        style: Theme.of(context).textTheme.titleMedium),
                    if (_flow) Text('出库 $out 箱'),
                    Text('峰值 ${first.fold<int>(0, math.max)}',
                        style: Theme.of(context).textTheme.bodySmall)
                  ]),
                  const SizedBox(height: 8),
                  Expanded(
                      child: Semantics(
                          label: '数量趋势图，详细数值可从查看数据按钮读取',
                          child: CustomPaint(
                              painter: _ChartPainter(
                                  first,
                                  second,
                                  Theme.of(context).colorScheme.primary,
                                  Theme.of(context).colorScheme.tertiary,
                                  Theme.of(context)
                                      .colorScheme
                                      .outlineVariant)))),
                  const SizedBox(height: 4),
                  if (points.isNotEmpty)
                    Row(children: [
                      Expanded(
                          child: Text(points.first.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(points.last.label,
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall))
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

class _CanvasOrderPreview extends StatefulWidget {
  const _CanvasOrderPreview(
      {required this.database,
      required this.onOpen,
      this.range,
      this.onOpenOrder});
  final DateTimeRange? range;
  final ValueChanged<int>? onOpenOrder;
  final AppDatabase database;
  final VoidCallback onOpen;
  @override
  State<_CanvasOrderPreview> createState() => _CanvasOrderPreviewState();
}

class _CanvasOrderPreviewState extends State<_CanvasOrderPreview> {
  late Stream<List<DesktopOrderRow>> _stream;
  @override
  void initState() {
    super.initState();
    _stream =
        DesktopData(widget.database).watchOrders(limit: 6, range: widget.range);
  }

  @override
  void didUpdateWidget(_CanvasOrderPreview old) {
    super.didUpdateWidget(old);
    if (old.database != widget.database || old.range != widget.range) {
      _stream = DesktopData(widget.database)
          .watchOrders(limit: 6, range: widget.range);
    }
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(children: [
              const Expanded(
                  child: Text('最近运单 · 预览', style: TextStyle(fontSize: 12))),
              TextButton.icon(
                  onPressed: widget.onOpen,
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('进入订单工作区'))
            ])),
        Expanded(
            child: StreamBuilder<List<DesktopOrderRow>>(
                stream: _stream,
                builder: (context, s) {
                  if (s.hasError) return _error('订单读取失败');
                  if (!s.hasData) return _loading();
                  final rows = s.data!;
                  return LayoutBuilder(builder: (context, c) {
                    final count =
                        (c.maxHeight / 44).floor().clamp(0, rows.length);
                    return Column(children: [
                      for (final r in rows.take(count))
                        SizedBox(
                            height: 44,
                            child: InkWell(
                                onTap: () {
                                  if (widget.onOpenOrder != null) {
                                    widget.onOpenOrder!(r.id);
                                  } else {
                                    widget.onOpen();
                                  }
                                },
                                child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    child: Row(children: [
                                      Expanded(
                                          flex: 3,
                                          child: Text(r.waybill,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis)),
                                      Expanded(
                                          flex: 3,
                                          child: Text(r.merchant,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis)),
                                      Expanded(
                                          flex: 2,
                                          child: DesktopStatusBadge(
                                              status: r.status)),
                                      Text('${r.boxes} 箱')
                                    ])))),
                      if (rows.isEmpty) const Text('暂无订单')
                    ]);
                  });
                })),
      ]);
}
