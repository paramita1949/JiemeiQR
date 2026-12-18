import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/base_info/base_info_edit_screen.dart';
import 'package:qrscan_flutter/features/calendar/outbound_calendar_screen.dart';
import 'package:qrscan_flutter/features/delivery_plan/delivery_plan_screen.dart';
import 'desktop_order_detail.dart';
import 'desktop_inventory.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
import 'package:qrscan_flutter/features/orders/ocr/ai_config_screen.dart';
import 'package:qrscan_flutter/features/qr/qr_entry_screen.dart';
import 'package:qrscan_flutter/features/transfer/lan_transfer_screen.dart';
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';
import 'desktop_preferences.dart';
import 'desktop_widgets.dart';

export 'desktop_preferences.dart';

/// Parent owns database replacement and the MaterialApp theme notifier.
/// No Platform check here: the supplied database makes this widget testable.
class DesktopShell extends StatefulWidget {
  const DesktopShell(
      {super.key,
      required this.database,
      required this.onPrepareImport,
      required this.onImportCompleted,
      this.preferences,
      this.workspace,
      this.refreshToken = 0,
      this.databasePath,
      this.moduleBuilders = const {}});

  final AppDatabase database;
  final Future<void> Function() onPrepareImport;
  final Future<void> Function({bool seedIfEmpty}) onImportCompleted;
  final DesktopPreferences? preferences;
  final DesktopWorkspace? workspace;
  final int refreshToken;

  /// Optional absolute SQLite path; defaults to appDocumentsDirectory().
  final String? databasePath;

  /// Optional lightweight module overrides for embedding/testing.
  final Map<String, WidgetBuilder> moduleBuilders;
  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

const _modules = <String, (String, IconData)>{
  'home': ('我的画布', Icons.dashboard_customize_outlined),
  'orders': ('订单工作区', Icons.receipt_long_outlined),
  'inventory': ('库存', Icons.inventory_2_outlined),
  'calendar': ('出库日历', Icons.calendar_month_outlined),
  'delivery': ('交货计划', Icons.event_note_outlined),
  'qr': ('QR 箱码', Icons.qr_code_outlined),
  'base': ('基础信息', Icons.edit_note_outlined),
  'transfer': ('备份传输', Icons.sync_outlined),
  'ai': ('AI 设置', Icons.settings_outlined),
};

class _DesktopShellState extends State<DesktopShell> {
  DesktopPreferences? _preferences;
  DesktopWorkspace? _workspace;
  bool _ownPreferences = false, _ownWorkspace = false;
  bool _importing = false;
  String? _loadError;
  String _module = 'orders';
  int _revision = 0;
  int? _newOrderId;
  Future<String>? _databasePath;

  @override
  void initState() {
    super.initState();
    _path();
    unawaited(_load());
  }

  void _path() => _databasePath = null;
  Future<String> _resolvePath() => _databasePath ??= widget.databasePath != null
      ? Future.value(widget.databasePath!)
      : appDocumentsDirectory()
          .then((directory) => '${directory.path}/jiemei.sqlite');
  Future<void> _load() async {
    try {
      final preferences = widget.preferences ?? await DesktopPreferences.load();
      final workspace = widget.workspace ??
          await DesktopWorkspace.load(store: preferences.store);
      if (!mounted) {
        if (widget.preferences == null) preferences.dispose();
        if (widget.workspace == null) workspace.dispose();
        return;
      }
      setState(() {
        _preferences = preferences;
        _workspace = workspace;
        _ownPreferences = widget.preferences == null;
        _ownWorkspace = widget.workspace == null;
        _loadError = null;
      });
    } catch (_) {
      if (mounted) setState(() => _loadError = '工作台设置无法加载，请重试。');
    }
  }

  @override
  void didUpdateWidget(DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.databasePath != widget.databasePath) _path();
    if (oldWidget.preferences != widget.preferences &&
        widget.preferences != null) {
      if (_ownPreferences) _preferences?.dispose();
      _preferences = widget.preferences;
      _ownPreferences = false;
    }
    if (oldWidget.workspace != widget.workspace && widget.workspace != null) {
      if (_ownWorkspace) _workspace?.dispose();
      _workspace = widget.workspace;
      _ownWorkspace = false;
    }
  }

  @override
  void dispose() {
    if (_ownPreferences) _preferences?.dispose();
    if (_ownWorkspace) _workspace?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_preferences == null || _workspace == null) {
      return Scaffold(
          body: Center(
              child: _loadError == null
                  ? const CircularProgressIndicator()
                  : TextButton(onPressed: _load, child: Text(_loadError!))));
    }
    final preferences = _preferences!, workspace = _workspace!;
    return ListenableBuilder(
        listenable: Listenable.merge([preferences, workspace]),
        builder: (context, _) {
          final dark = preferences.themeMode == ThemeMode.dark ||
              preferences.themeMode == ThemeMode.system &&
                  MediaQuery.platformBrightnessOf(context) == Brightness.dark;
          return Theme(
              data: dark ? preferences.darkTheme : preferences.theme,
              child: Builder(
                builder: (context) => PopScope(
                  canPop: !workspace.dirty && !_importing,
                  onPopInvokedWithResult: (didPop, result) {
                    if (!didPop && !_importing) unawaited(_leave());
                  },
                  child: Scaffold(
                      body: SafeArea(
                          child: Column(children: [
                    SizedBox(
                        height: 68,
                        child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Row(children: [
                              Icon(Icons.inventory_2_outlined,
                                  color: Theme.of(context).colorScheme.primary),
                              const SizedBox(width: 12),
                              const Text('洁美',
                                  style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w600)),
                              const SizedBox(width: 24),
                              Expanded(
                                  child: Text(_modules[_module]?.$1 ?? '订单详情',
                                      style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600))),
                              if (_module != 'home' && _module != 'orders')
                                const Padding(
                                    padding: EdgeInsets.only(right: 12),
                                    child: Text('第一版 · 此业务页保留原流程',
                                        style: TextStyle(fontSize: 12))),
                              IconButton(
                                  tooltip: '主题与显示',
                                  onPressed: _importing ? null : _appearance,
                                  icon: const Icon(Icons.palette_outlined)),
                              IconButton(
                                  tooltip: '备份传输',
                                  onPressed: _importing
                                      ? null
                                      : () => _navigate('transfer'),
                                  icon: const Icon(Icons.cloud_sync_outlined)),
                            ]))),
                    const Divider(height: 1),
                    Expanded(
                        child: LayoutBuilder(builder: (context, constraints) {
                      final wideNav = constraints.maxWidth >= 1100;
                      return Row(children: [
                        SizedBox(
                            width: wideNav ? 186 : 76,
                            child: _navigation(wideNav)),
                        const VerticalDivider(width: 1),
                        Expanded(
                            child: Column(children: [
                          if (_module == 'home') _toolbar(workspace),
                          Expanded(
                              child: _importing && _module != 'transfer'
                                  ? const Center(child: Text('正在更换数据库…'))
                                  : KeyedSubtree(
                                      key: _module == 'transfer'
                                          ? const ValueKey('desktop-transfer')
                                          : ValueKey(
                                              '$_module-${identityHashCode(widget.database)}-${widget.refreshToken}-$_revision'),
                                      child: _body())),
                        ])),
                      ]);
                    })),
                  ]))),
                ),
              ));
        });
  }

  Widget _navigation(bool wide) =>
      ListView(padding: const EdgeInsets.symmetric(vertical: 10), children: [
        for (final entry in _modules.entries)
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Tooltip(
                  message: entry.value.$1,
                  child: TextButton(
                    key: ValueKey('desktop-nav-${entry.key}'),
                    style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 12),
                        backgroundColor: _module == entry.key
                            ? Theme.of(context).colorScheme.primaryContainer
                            : null),
                    onPressed: _importing || _workspace!.saving
                        ? null
                        : () => _navigate(entry.key),
                    child: wide
                        ? Row(children: [
                            Icon(entry.value.$2, size: 20),
                            const SizedBox(width: 10),
                            Expanded(child: Text(entry.value.$1))
                          ])
                        : Column(children: [
                            Icon(entry.value.$2, size: 20),
                            const SizedBox(height: 5),
                            Text(entry.value.$1,
                                style: const TextStyle(fontSize: 10))
                          ]),
                  ))),
      ]);

  Widget _toolbar(DesktopWorkspace workspace) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(children: [
        OutlinedButton.icon(
            key: const ValueKey('desktop-edit-components'),
            onPressed: workspace.saving || workspace.locked || _importing
                ? null
                : workspace.beginEdit,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('编辑组件')),
        const SizedBox(width: 8),
        FilledButton.icon(
            key: const ValueKey('desktop-lock-layout'),
            onPressed: !workspace.editing || workspace.saving
                ? null
                : () => _action(workspace.save),
            icon: const Icon(Icons.lock_outline, size: 18),
            label: Text(workspace.saving ? '保存中…' : '锁定布局')),
        const Spacer(),
        PopupMenuButton<String>(
            tooltip: '更多布局操作',
            onSelected: (v) {
              if (v == 'reset') {
                _reset();
              } else if (v == 'cancel') {
                _cancel();
              } else if (v == 'undo') {
                workspace.undo();
              } else if (v == 'redo') {
                workspace.redo();
              } else {
                _action(() => workspace.choosePreset(
                    v == 'a' ? DesktopPreset.a : DesktopPreset.c));
              }
            },
            itemBuilder: (_) => [
                  PopupMenuItem(
                      value: 'undo',
                      enabled: workspace.canUndo,
                      child: const Text('撤销')),
                  PopupMenuItem(
                      value: 'redo',
                      enabled: workspace.canRedo,
                      child: const Text('重做')),
                  PopupMenuItem(
                      value: 'cancel',
                      enabled: workspace.editing && !workspace.saving,
                      child: const Text('放弃未保存布局')),
                  PopupMenuItem(
                      value: 'c',
                      enabled: !workspace.editing && !workspace.locked,
                      child: const Text('C 业务优先模板')),
                  PopupMenuItem(
                      value: 'a',
                      enabled: !workspace.editing && !workspace.locked,
                      child: const Text('A 概览模板')),
                  PopupMenuItem(
                      value: 'reset',
                      enabled: !workspace.saving,
                      child: const Text('恢复当前模板（需确认）'))
                ]),
      ]));

  Widget _body() {
    final override = widget.moduleBuilders[_module];
    if (override != null) return override(context);
    switch (_module) {
      case 'home':
        return DesktopDashboard(
            database: widget.database,
            workspace: _workspace!,
            legacyTheme: Theme.of(context),
            refreshToken: _revision + widget.refreshToken,
            onOpenModule: _navigate,
            onNewOrder: _newOrder);
      case 'inventory':
        return DesktopInventory(database: widget.database);
      case 'orders':
        return DesktopOrderWorkbench(
            initialSelectedOrderId: _newOrderId,
            database: widget.database,
            legacyTheme: Theme.of(context),
            onNewOrder: _newOrder,
            onOpenOrderList: () => _navigate('order-list'));
      case 'transfer':
        return FutureBuilder<String>(
            future: _resolvePath(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                    child: Text('数据目录不可用，请检查 JIEMEI_DATA_DIR。'));
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              return Theme(
                  data: _preferences!.theme,
                  child: LanTransferScreen(
                      databasePath: snapshot.data!,
                      onPrepareImport: _prepareImport,
                      onImportCompleted: _completeImport));
            });
      default:
        return Theme(
            data: _preferences!.theme,
            child: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                    transitionDuration: Duration.zero,
                    reverseTransitionDuration: Duration.zero,
                    pageBuilder: (_, animation, secondary) => switch (_module) {
                          'order-list' =>
                            OrderListScreen(database: widget.database),
                          'calendar' =>
                            OutboundCalendarScreen(database: widget.database),
                          'delivery' =>
                            DeliveryPlanScreen(database: widget.database),
                          'qr' => QrEntryScreen(database: widget.database),
                          'base' =>
                            BaseInfoEditScreen(database: widget.database),
                          'ai' => const AiConfigScreen(),
                          _ => const Center(child: Text('模块不可用')),
                        })));
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) =>
              AlertDialog(title: Text(title), content: Text(message), actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('保留')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('确认')),
              ])) ??
      false;
  Future<bool> _leave() async {
    if (_workspace!.saving || _importing) return false;
    if (_workspace!.dirty &&
        !await _confirm('放弃未保存布局？', '仅放弃本次布局编辑，业务数据和主题保持不变。')) {
      return false;
    }
    if (!mounted) return false;
    _workspace!.cancel();
    return true;
  }

  Future<void> _navigate(String module) async {
    if (module == _module || !await _leave() || !mounted) return;
    setState(() {
      _module = module;
      _revision++;
    });
  }

  Future<void> _cancel() async {
    await _leave();
  }

  Future<void> _reset() async {
    if (await _confirm('恢复当前预设默认布局？', '会替换当前预设的布局和未保存编辑，不修改其他预设、主题或业务数据。') &&
        mounted) {
      await _action(() => _workspace!.reset(confirmed: true));
    }
  }

  Future<void> _action(Future<void> Function() action) async {
    try {
      await action();
      if (mounted) _snack('设置已保存');
    } catch (_) {
      if (mounted) _snack('保存失败，请检查数据目录权限后重试；未保存的布局仍保留在编辑区。');
    }
  }

  void _snack(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _newOrder() async {
    final id = await showDesktopOrderEditor(context, widget.database);
    if (id != null && mounted) {
      setState(() {
        _module = 'orders';
        _newOrderId = id;
        _revision++;
      });
    }
  }

  Future<void> _prepareImport() async {
    if (_importing) throw StateError('数据库正在更换');
    // Transfer is the sole mounted module and has no database consumers.
    setState(() => _importing = true);
    await WidgetsBinding.instance.endOfFrame;
    try {
      await widget.onPrepareImport();
    } catch (_) {
      if (mounted) setState(() => _importing = false);
      rethrow;
    }
  }

  Future<void> _completeImport({bool seedIfEmpty = false}) async {
    await widget.onImportCompleted(seedIfEmpty: seedIfEmpty);
    if (mounted) {
      setState(() {
        _importing = false;
        _revision++;
      });
    }
  }

  Future<void> _appearance() async {
    final preferences = _preferences!;
    await showDialog<void>(
        context: context,
        builder: (context) => ListenableBuilder(
            listenable: preferences,
            builder: (context, _) => AlertDialog(
                  title: const Text('主题与显示'),
                  content: SizedBox(
                      width: 400,
                      child: SingleChildScrollView(
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            const Text('外观独立保存，不影响卡片布局或业务数据。'),
                            if (preferences.loadWarning != null)
                              Text(preferences.loadWarning!),
                            Wrap(spacing: 8, children: [
                              for (final choice in DesktopThemeChoice.values)
                                ChoiceChip(
                                    label: Text(switch (choice) {
                                      DesktopThemeChoice.blue => '清朗蓝',
                                      DesktopThemeChoice.jade => '青瓷绿',
                                      DesktopThemeChoice.dark => '深色',
                                      DesktopThemeChoice.system => '跟随系统'
                                    }),
                                    selected: preferences.choice == choice,
                                    onSelected: preferences.saving
                                        ? null
                                        : (_) => _action(() => preferences
                                            .setAppearance(choice: choice)))
                            ]),
                            const SizedBox(height: 12),
                            Wrap(spacing: 8, children: [
                              for (final density in DesktopDensity.values)
                                ChoiceChip(
                                    label: Text(
                                        density == DesktopDensity.compact
                                            ? '紧凑'
                                            : '舒适'),
                                    selected: preferences.density == density,
                                    onSelected: preferences.saving
                                        ? null
                                        : (_) => _action(() => preferences
                                            .setAppearance(density: density)))
                            ]),
                          ]))),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('关闭'))
                  ],
                )));
  }
}
