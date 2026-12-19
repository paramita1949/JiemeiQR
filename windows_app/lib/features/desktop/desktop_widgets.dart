import 'desktop_status_badge.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';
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
        return DesktopDateControl(
            compact: widget.workspace.geometry(config).height < 540,
            value: widget.taskContext?.dateRange,
            label: '订单日期',
            onChanged: (range) =>
                setState(() => widget.taskContext?.dateRange = range));
      case 'date-range':
        return DesktopDatePanel(
          compact: widget.workspace.geometry(config).height < 540,
          value: widget.taskContext?.dateRange,
          title: '日期范围',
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
  bool _showFilters = false;
  DesktopOrderSort _sort = DesktopOrderSort.unfinishedNewest;
  DesktopOrderRule _rule = DesktopOrderRule.all;
  bool _createdDate = true,
      _urgentOnly = false,
      _exceptionOnly = false,
      _pickedOnly = false;
  DateTimeRange? _range;
  @override
  void initState() {
    super.initState();
    final task = widget.taskContext;
    _contextGeneration = task?.databaseGeneration ?? 0;
    _view = task?.orderView ?? 'orders';
    _sort = DesktopOrderSort.values[task?.orderSort ?? 0];
    _rule = DesktopOrderRule.values[task?.orderRule ?? 0];
    _createdDate = task?.orderCreatedDate ?? true;
    _range = task?.linkedBatchId != null ? null : task?.dateRange;
    _urgentOnly = task?.urgentOnly ?? false;
    _exceptionOnly = task?.exceptionOnly ?? false;
    _pickedOnly = task?.pickedOnly ?? false;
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
    task.orderSort = _sort.index;
    task.orderRule = _rule.index;
    task.orderCreatedDate = _createdDate;
    if (task.linkedOrderId == null && task.linkedBatchId == null) {
      task.dateRange = _range;
    }
    task.urgentOnly = _urgentOnly;
    task.exceptionOnly = _exceptionOnly;
    task.pickedOnly = _pickedOnly;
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
            sort: _sort,
            rule: _rule,
            createdDate: _createdDate,
            status: _status,
            offset: _offset,
            range: _range,
            urgentOnly: _urgentOnly,
            exceptionOnly: _exceptionOnly,
            pickedOnly: _pickedOnly,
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
      builder: (context, viewport) =>
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(children: [
                  const Expanded(
                      child: Text('订单信息',
                          key: ValueKey('desktop-order-heading'),
                          style: TextStyle(
                              fontSize: 26, fontWeight: FontWeight.w700))),
                  IconButton(
                      tooltip: '刷新订单与详情',
                      icon: const Icon(Icons.refresh, size: 20),
                      onPressed: () => setState(() {
                            _detailRevision++;
                            _watch();
                          })),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                      onPressed: widget.onNewOrder,
                      icon: const Icon(Icons.add, size: 20),
                      label: const Text('新建订单')),
                ])),
            Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: _queryStrip(viewport.maxWidth)),
            if (_showFilters)
              Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final entry in [
                          ('加急', _urgentOnly),
                          ('异常', _exceptionOnly),
                          ('含已拣商品', _pickedOnly)
                        ])
                          FilterChip(
                              label: Text(entry.$1),
                              selected: entry.$2,
                              onSelected: (v) => setState(() {
                                    if (entry.$1 == '加急') {
                                      _urgentOnly = v;
                                    } else if (entry.$1 == '异常') {
                                      _exceptionOnly = v;
                                    } else {
                                      _pickedOnly = v;
                                    }
                                    _offset = 0;
                                    _watch();
                                  })),
                        SizedBox(
                            width: 180,
                            child: DropdownButtonFormField<DesktopOrderRule>(
                                initialValue: _rule,
                                decoration:
                                    const InputDecoration(labelText: '商品条件'),
                                items: [
                                  for (final v in DesktopOrderRule.values)
                                    DropdownMenuItem(
                                        value: v, child: Text(v.label))
                                ],
                                onChanged: (v) => setState(() {
                                      _rule = v!;
                                      _offset = 0;
                                      _watch();
                                    }))),
                        SizedBox(
                            width: 160,
                            child: DropdownButtonFormField<bool>(
                                initialValue: _createdDate,
                                decoration:
                                    const InputDecoration(labelText: '查询日期'),
                                items: const [
                                  DropdownMenuItem(
                                      value: true, child: Text('创建日期')),
                                  DropdownMenuItem(
                                      value: false, child: Text('运单日期'))
                                ],
                                onChanged: (v) => setState(() {
                                      _createdDate = v!;
                                      _offset = 0;
                                      _watch();
                                    }))),
                        DesktopDateControl(
                            value: _range,
                            label: _createdDate ? '创建日期' : '运单日期',
                            onChanged: (r) => setState(() {
                                  _range = r;
                                  _offset = 0;
                                  _watch();
                                })),
                      ])),
            if (_activeFilterCount > 0)
              Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Row(children: [
                    Expanded(
                        child: Text(_filterSummary,
                            style: Theme.of(context).textTheme.bodySmall)),
                    TextButton(
                        onPressed: () => setState(() {
                              _status = null;
                              _range = null;
                              _rule = DesktopOrderRule.all;
                              _urgentOnly =
                                  _exceptionOnly = _pickedOnly = false;
                              _search.clear();
                              _offset = 0;
                              _watch();
                            }),
                        child: const Text('清空筛选'))
                  ])),
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                    child: _workArea())),
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                child: Row(children: [
                  Text('第 ${_offset ~/ 50 + 1} 页',
                      style: Theme.of(context).textTheme.bodySmall),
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
                              }))
                ])),
          ]));

  Widget _queryStrip(double width) => Container(
      key: const ValueKey('desktop-order-query-strip'),
      child: Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
                width: width >= 1100
                    ? math.min(440, width - 620)
                    : math.max(220, math.min(340, width - 40)),
                child: TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                        hintText: '搜索商家、运单号、产品号、批号',
                        prefixIcon: Icon(Icons.search, size: 20),
                        isDense: true),
                    onChanged: (_) {
                      _offset = 0;
                      _rememberContext();
                      _debounce?.cancel();
                      _debounce = Timer(const Duration(milliseconds: 200), () {
                        if (mounted) setState(_watch);
                      });
                    })),
            SegmentedButton<int>(
                key: const ValueKey('desktop-order-status-segments'),
                showSelectedIcon: false,
                style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    padding: WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 12, vertical: 10))),
                segments: const [
                  ButtonSegment(value: -1, label: Text('全部')),
                  ButtonSegment(value: 0, label: Text('待拣货')),
                  ButtonSegment(value: 1, label: Text('已拣货')),
                  ButtonSegment(value: 2, label: Text('已出库'))
                ],
                selected: {_status?.index ?? -1},
                onSelectionChanged: (s) => setState(() {
                      _status =
                          s.first == -1 ? null : OrderStatus.values[s.first];
                      _offset = 0;
                      _watch();
                    })),
            PopupMenuButton<String>(
                tooltip: '商品汇总',
                initialValue: _view,
                onSelected: (v) => setState(() {
                      _view = v;
                      _rememberContext();
                    }),
                itemBuilder: (_) => const [
                      PopupMenuItem(value: 'orders', child: Text('运单列表')),
                      PopupMenuItem(value: 'restock', child: Text('待补货汇总')),
                      PopupMenuItem(value: 'picked-view', child: Text('已拣汇总'))
                    ],
                icon: const Icon(Icons.view_list_outlined, size: 20)),
            if (widget.taskContext?.linkedOrderId != null ||
                widget.taskContext?.linkedBatchId != null)
              InputChip(
                  key: const ValueKey('desktop-order-scope'),
                  label: Text(widget.taskContext?.linkedOrderId != null
                      ? '当前运单'
                      : '同批号运单'),
                  deleteButtonTooltipMessage: '取消关联筛选',
                  onDeleted: () => setState(() {
                        widget.taskContext?.linkedOrderId = null;
                        widget.taskContext?.linkedBatchId = null;
                        _offset = 0;
                        _watch();
                      })),
            OutlinedButton.icon(
                key: const ValueKey('desktop-order-more-filters'),
                onPressed: () => setState(() => _showFilters = !_showFilters),
                icon: Icon(_showFilters ? Icons.expand_less : Icons.tune,
                    size: 18),
                label: Text(_activeFilterCount == 0
                    ? '筛选'
                    : '筛选 ($_activeFilterCount)')),
          ]));

  Widget _workArea() {
    final colors = Theme.of(context).colorScheme;
    final list = Container(
        decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(8)),
        child: Column(children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(children: [
                Text('${_rows.length} 单',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                Expanded(
                    child: PopupMenuButton<DesktopOrderSort>(
                        key: const ValueKey('desktop-list-sort'),
                        tooltip: '订单排序',
                        initialValue: _sort,
                        onSelected: (s) => setState(() {
                              _sort = s;
                              _offset = 0;
                              _watch();
                            }),
                        itemBuilder: (_) => [
                              for (final s in DesktopOrderSort.values)
                                CheckedPopupMenuItem(
                                    value: s,
                                    checked: s == _sort,
                                    child: Text(s.label))
                            ],
                        child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  const Icon(Icons.sort, size: 18),
                                  const SizedBox(width: 6),
                                  Flexible(
                                      child: Text(_sort.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style:
                                              const TextStyle(fontSize: 14))),
                                  const Icon(Icons.expand_more, size: 18)
                                ]))))
              ])),
          const Divider(height: 1),
          Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _failed
                      ? _error('订单读取失败，请刷新重试')
                      : _rows.isEmpty
                          ? const Center(child: Text('没有符合条件的订单'))
                          : _list()),
        ]));
    final selected = _selected;
    final detail = _view != 'orders'
        ? _aggregates()
        : selected == null
            ? const Center(child: Text('请选择订单，或调整查询条件'))
            : DesktopOrderDetail(
                key: ValueKey('native-detail-$_selected-$_detailRevision'),
                database: widget.database,
                onOpenBatch: widget.onOpenBatch,
                task: widget.taskContext,
                orderId: selected,
                onFinished: (deleted) => _onOrderFinished(selected, deleted));
    return LayoutBuilder(builder: (context, c) {
      if (c.maxWidth < 820) {
        return Column(children: [
          SizedBox(height: c.maxHeight < 500 ? 150 : 230, child: list),
          const SizedBox(height: 12),
          Expanded(child: detail)
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: c.maxWidth >= 1250 ? 328 : 300, child: list),
        const SizedBox(width: 16),
        Expanded(child: detail)
      ]);
    });
  }

  int get _activeFilterCount =>
      (_status == null ? 0 : 1) +
      (_range == null ? 0 : 1) +
      (_urgentOnly ? 1 : 0) +
      (_exceptionOnly ? 1 : 0) +
      (_pickedOnly ? 1 : 0) +
      (_rule == DesktopOrderRule.all ? 0 : 1);
  String get _filterSummary => [
        if (_status != null) desktopOrderStatus(_status!),
        if (_range != null)
          (_createdDate ? '创建日期 ' : '运单日期 ') + desktopRangeText(_range),
        if (_urgentOnly) '加急',
        if (_exceptionOnly) '异常',
        if (_pickedOnly) '含已拣商品',
        if (_rule != DesktopOrderRule.all) _rule.label
      ].join(' · ');

  Widget _aggregates() => FutureBuilder<List<OrderRestockAggregate>>(
      future: OrderDao(widget.database).orderRestockAggregates(
          status: _status,
          dateRange: widget.taskContext?.dateRange,
          urgentOnly: _urgentOnly,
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
                  child: Text(_view == 'picked-view' ? '已拣未完成商品' : '待补货商品')),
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
      padding: const EdgeInsets.all(8),
      itemCount: _rows.length,
      itemBuilder: (context, i) {
        final row = _rows[i],
            selected = row.id == _selected,
            colors = Theme.of(context).colorScheme;
        return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
                color: selected ? colors.primaryContainer : colors.surface,
                shape: RoundedRectangleBorder(
                    side: BorderSide(
                        color:
                            selected ? colors.primary : colors.outlineVariant,
                        width: selected ? 1.5 : 1),
                    borderRadius: BorderRadius.circular(6)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                    key: ValueKey('desktop-order-${row.id}'),
                    onTap: () => setState(() {
                          _selected = row.id;
                          _rememberContext();
                        }),
                    child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(row.merchant,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 18,
                                      height: 1.25,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 6),
                              Row(children: [
                                Expanded(
                                    child: Text(row.waybill,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontFamily: 'Consolas',
                                            fontSize: 17,
                                            fontWeight: FontWeight.w600))),
                                if (row.urgent)
                                  Icon(Icons.priority_high,
                                      size: 18, color: colors.error)
                              ]),
                              const SizedBox(height: 6),
                              Text('创建 ${_createdText(row.createdAt)}',
                                  style: TextStyle(
                                      fontSize: 14,
                                      color: colors.onSurfaceVariant)),
                              const SizedBox(height: 8),
                              Row(children: [
                                DesktopStatusBadge(status: row.status),
                                const Spacer(),
                                Text('${row.boxes} 箱',
                                    style: TextStyle(
                                        fontSize: 14,
                                        color: colors.onSurfaceVariant))
                              ]),
                            ])))));
      });
  String _createdText(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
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
                        tooltip: '统计明细',
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (c) => AlertDialog(
                                    title: const Text('统计明细'),
                                    content: SizedBox(
                                        width: 480,
                                        height: 320,
                                        child: ListView(children: [
                                          Text(_flow
                                              ? '按库存流水日期；入库含初始/调整，出库含订单/调拨/损耗。'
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
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(children: [
              Expanded(
                  child: Text('最近运单',
                      style: Theme.of(context).textTheme.bodySmall)),
              TextButton.icon(
                  onPressed: widget.onOpen,
                  icon: const Icon(Icons.arrow_forward, size: 16),
                  label: const Text('查看全部')),
            ])),
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _columns(
                const Text('运单号'),
                const Text('商家'),
                const Text('状态'),
                const Text('箱数', textAlign: TextAlign.right))),
        const Divider(height: 1),
        Expanded(
            child: StreamBuilder<List<DesktopOrderRow>>(
                stream: _stream,
                builder: (context, s) {
                  if (s.hasError) return _error('订单读取失败');
                  if (!s.hasData) return _loading();
                  final rows = s.data!;
                  return ListView(children: [
                    for (final r in rows)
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
                                      horizontal: 16),
                                  child: _columns(
                                      Text(r.waybill,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      Text(r.merchant,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      DesktopStatusBadge(status: r.status),
                                      Text(r.boxes.toString(),
                                          textAlign: TextAlign.right))))),
                    if (rows.isEmpty)
                      const Padding(
                          padding: EdgeInsets.all(16), child: Text('暂无订单')),
                  ]);
                })),
      ]);

  Widget _columns(
          Widget waybill, Widget merchant, Widget status, Widget boxes) =>
      Row(children: [
        Expanded(flex: 3, child: waybill),
        const SizedBox(width: 12),
        Expanded(flex: 3, child: merchant),
        const SizedBox(width: 12),
        SizedBox(width: 88, child: status),
        const SizedBox(width: 12),
        SizedBox(width: 48, child: boxes),
      ]);
}
