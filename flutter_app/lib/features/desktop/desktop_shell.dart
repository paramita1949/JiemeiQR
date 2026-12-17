import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/attendance/attendance_screen.dart';
import 'package:qrscan_flutter/features/base_info/base_info_edit_screen.dart';
import 'package:qrscan_flutter/features/calendar/outbound_calendar_screen.dart';
import 'package:qrscan_flutter/features/delivery_plan/delivery_plan_screen.dart';
import 'package:qrscan_flutter/features/inventory/inventory_detail_screen.dart';
import 'package:qrscan_flutter/features/orders/order_edit_screen.dart';
import 'package:qrscan_flutter/features/orders/order_list_screen.dart';
import 'package:qrscan_flutter/features/orders/ocr/ai_config_screen.dart';
import 'package:qrscan_flutter/features/qr/qr_entry_screen.dart';
import 'package:qrscan_flutter/features/transfer/lan_transfer_screen.dart';
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';
import 'package:qrscan_flutter/shared/utils/navigation_refresh.dart';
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
  'home': ('工作台', Icons.space_dashboard_outlined),
  'orders': ('订单', Icons.receipt_long_outlined),
  'inventory': ('库存', Icons.inventory_2_outlined),
  'calendar': ('出库日历', Icons.calendar_month_outlined),
  'delivery': ('交货计划', Icons.event_note_outlined),
  'qr': ('QR 箱码', Icons.qr_code_outlined),
  'base': ('基础信息', Icons.edit_note_outlined),
  'attendance': ('考勤', Icons.badge_outlined),
  'transfer': ('备份传输', Icons.sync_outlined),
  'ai': ('AI 设置', Icons.settings_outlined),
};

class _DesktopShellState extends State<DesktopShell> {
  DesktopPreferences? _preferences;
  DesktopWorkspace? _workspace;
  bool _ownPreferences = false, _ownWorkspace = false;
  bool _importing = false;
  String? _loadError;
  String _module = 'home';
  int _revision = 0;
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
                    Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                        child: Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('洁美 · Windows 工作台',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              const Text('本地数据库'),
                              if (dark) const Text('业务页／订单详情沿用浅色显示'),
                              OutlinedButton.icon(
                                  onPressed: _importing ? null : _appearance,
                                  icon: const Icon(Icons.palette_outlined),
                                  label: const Text('主题与显示')),
                              OutlinedButton.icon(
                                  onPressed: _importing
                                      ? null
                                      : () => _navigate('transfer'),
                                  icon: const Icon(Icons.sync),
                                  label: const Text('备份传输')),
                            ])),
                    const Divider(height: 1),
                    Expanded(
                        child: LayoutBuilder(builder: (context, constraints) {
                      final wideNav = workspace.preset == DesktopPreset.a &&
                          constraints.maxWidth >= 1024;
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
      padding: const EdgeInsets.all(12),
      child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final preset in DesktopPreset.values)
              OutlinedButton(
                  onPressed: workspace.editing ||
                          workspace.saving ||
                          workspace.locked ||
                          _importing
                      ? null
                      : () => _action(() => workspace.choosePreset(preset)),
                  child: Text(
                      '${preset == DesktopPreset.c ? 'C · 列表详情' : 'A · 侧栏概览'}${workspace.preset == preset ? ' ✓' : ''}')),
            if (workspace.editing) ...[
              FilledButton(
                  onPressed:
                      workspace.saving ? null : () => _action(workspace.save),
                  child: Text(workspace.saving ? '保存中…' : '保存布局')),
              OutlinedButton(
                  onPressed: workspace.saving ? null : _cancel,
                  child: const Text('取消编辑')),
            ] else
              OutlinedButton(
                  onPressed: workspace.locked || _importing
                      ? null
                      : workspace.beginEdit,
                  child: const Text('自定义布局')),
            TextButton(
                onPressed: workspace.saving || _importing ? null : _reset,
                child: const Text('恢复默认')),
            IconButton(
                tooltip: '刷新工作台',
                onPressed: workspace.editing || _importing
                    ? null
                    : () => setState(() => _revision++),
                icon: const Icon(Icons.refresh)),
          ]));

  Widget _body() {
    final override = widget.moduleBuilders[_module];
    if (override != null) return override(context);
    switch (_module) {
      case 'home':
        return DesktopDashboard(
            database: widget.database,
            workspace: _workspace!,
            legacyTheme: _preferences!.theme,
            refreshToken: _revision + widget.refreshToken,
            onOpenModule: _navigate,
            onNewOrder: _newOrder);
      case 'orders':
        return DesktopOrderWorkbench(
            database: widget.database,
            legacyTheme: _preferences!.theme,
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
                          'inventory' =>
                            InventoryDetailScreen(database: widget.database),
                          'calendar' =>
                            OutboundCalendarScreen(database: widget.database),
                          'delivery' =>
                            DeliveryPlanScreen(database: widget.database),
                          'qr' => QrEntryScreen(database: widget.database),
                          'base' =>
                            BaseInfoEditScreen(database: widget.database),
                          'attendance' =>
                            AttendanceScreen(database: widget.database),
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
    await pushAndRefresh(context,
        route: PageRouteBuilder<void>(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (_, a, b) => Theme(
                data: _preferences!.theme,
                child: OrderEditScreen(database: widget.database))),
        onRefresh: () => setState(() => _revision++));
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
