import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/order_dao.dart';

/// Option management uses the same persisted list as the phone. Order selection
/// is returned to the caller; cancelling never changes the order header.
Future<String?> showDesktopScannerManager(
        BuildContext context, AppDatabase database, String selected) =>
    showDialog<String>(
        context: context,
        builder: (_) =>
            _ScannerManager(database: database, selected: selected));

class _ScannerManager extends StatefulWidget {
  const _ScannerManager({required this.database, required this.selected});
  final AppDatabase database;
  final String selected;
  @override
  State<_ScannerManager> createState() => _ScannerManagerState();
}

class _ScannerManagerState extends State<_ScannerManager> {
  List<String> _options = [];
  late String _selected;
  bool _busy = true;
  String? _error;
  OrderDao get _dao => OrderDao(widget.database);
  @override
  void initState() {
    super.initState();
    _selected = widget.selected.trim();
    _run(() async {});
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      final options = await _dao.scannerGunOptions();
      if (mounted) setState(() => _options = options);
    } catch (_) {
      if (mounted) setState(() => _error = '扫码枪管理失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([String? old]) async {
    var label = old ?? '';
    final value = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
                title: Text(old == null ? '新增扫码枪' : '编辑扫码枪'),
                content: SizedBox(
                    width: 320,
                    child: TextFormField(
                        key: const ValueKey('desktop-scanner-label'),
                        initialValue: label,
                        autofocus: true,
                        decoration: const InputDecoration(labelText: '扫码枪名称'),
                        onChanged: (v) => label = v,
                        onFieldSubmitted: (v) {
                          if (v.trim().isNotEmpty) {
                            Navigator.pop(context, v.trim());
                          }
                        })),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () {
                        if (label.trim().isNotEmpty) {
                          Navigator.pop(context, label.trim());
                        }
                      },
                      child: const Text('保存名称'))
                ]));
    if (!mounted || value == null || value == old) return;
    if (value == '__scanner_gun_defaults_initialized__' ||
        _options.contains(value)) {
      setState(() => _error = '扫码枪名称已存在或不可使用');
      return;
    }
    await _run(() async {
      await widget.database.transaction(() async {
        await _dao.addScannerGunOption(value);
        if (old != null) await _dao.deleteScannerGunOption(old);
      });
      if (mounted) {
        setState(() {
          if (old == null || _selected == old) _selected = value;
        });
      }
    });
  }

  Future<void> _delete(String label) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                title: const Text('删除扫码枪'),
                content: Text('确认删除“$label”？仅移除可选项，不改写其他订单已保存的扫码枪。'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('确认删除'))
                ]));
    if (!mounted || confirmed != true) return;
    await _run(() async {
      await _dao.deleteScannerGunOption(label);
      if (mounted && _selected == label) setState(() => _selected = '');
    });
  }

  @override
  Widget build(BuildContext context) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
          width: 480,
          height: math.min(520, MediaQuery.sizeOf(context).height - 64),
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      const Expanded(
                          child: Text('扫码枪管理',
                              style: TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w700))),
                      IconButton(
                          tooltip: '新增扫码枪',
                          onPressed: _busy ? null : _edit,
                          icon: const Icon(Icons.add))
                    ]),
                    if (_error != null)
                      Text(_error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    if (_selected.isNotEmpty && !_options.contains(_selected))
                      Text('当前订单：$_selected（不在可选列表）'),
                    Expanded(
                        child: _busy
                            ? const Center(child: CircularProgressIndicator())
                            : ListView(children: [
                                for (final option in _options)
                                  ListTile(
                                      key: ValueKey(
                                          'desktop-scanner-option-$option'),
                                      selected: _selected == option,
                                      selectedTileColor: Theme.of(context)
                                          .colorScheme
                                          .primaryContainer,
                                      title: Text(option),
                                      onTap: () => setState(() => _selected =
                                          _selected == option ? '' : option),
                                      trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                                tooltip: '编辑扫码枪 $option',
                                                onPressed: () => _edit(option),
                                                icon: const Icon(
                                                    Icons.edit_outlined)),
                                            IconButton(
                                                tooltip: '删除扫码枪 $option',
                                                onPressed: () =>
                                                    _delete(option),
                                                icon: const Icon(
                                                    Icons.delete_outline))
                                          ]))
                              ])),
                    Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          TextButton(
                              key: const ValueKey('desktop-scanner-clear'),
                              onPressed: _busy
                                  ? null
                                  : () => setState(() => _selected = ''),
                              child: const Text('清除选择')),
                          TextButton(
                              onPressed:
                                  _busy ? null : () => Navigator.pop(context),
                              child: const Text('取消')),
                          FilledButton(
                              key: const ValueKey('desktop-scanner-use'),
                              onPressed: _busy
                                  ? null
                                  : () => Navigator.pop(context, _selected),
                              child: const Text('使用'))
                        ])
                  ]))));
}

/// Inline order selection. Management remains separate from selecting a gun.
class DesktopScannerDropdown extends StatefulWidget {
  const DesktopScannerDropdown(
      {super.key,
      required this.database,
      required this.selected,
      required this.onChanged,
      this.enabled = true});
  final AppDatabase database;
  final String selected;
  final ValueChanged<String> onChanged;
  final bool enabled;
  @override
  State<DesktopScannerDropdown> createState() => _DesktopScannerDropdownState();
}

class _DesktopScannerDropdownState extends State<DesktopScannerDropdown> {
  late Future<List<String>> options;
  final menu = MenuController();
  bool managing = false, busy = false;
  String? editing, deleting, error;
  String draft = '';
  @override
  void initState() {
    super.initState();
    options = OrderDao(widget.database).scannerGunOptions();
  }

  Future<void> save(List<String> values) async {
    final name = draft.trim(), old = editing;
    if (name.isEmpty ||
        name == '__scanner_gun_defaults_initialized__' ||
        values.contains(name) && name != old) {
      setState(() => error = '名称为空、重复或不可使用');
      return;
    }
    setState(() => busy = true);
    try {
      final dao = OrderDao(widget.database);
      await widget.database.transaction(() async {
        await dao.addScannerGunOption(name);
        if (old != null && old.isNotEmpty && old != name) {
          await dao.deleteScannerGunOption(old);
        }
      });
      if (!mounted) return;
      setState(() {
        options = dao.scannerGunOptions();
        editing = null;
        error = null;
      });
      if (old == widget.selected) widget.onChanged(name);
    } catch (_) {
      if (mounted) setState(() => error = '保存失败，输入已保留');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(String name) async {
    setState(() => busy = true);
    try {
      await OrderDao(widget.database).deleteScannerGunOption(name);
      if (!mounted) return;
      setState(() {
        options = OrderDao(widget.database).scannerGunOptions();
        deleting = null;
      });
      if (widget.selected == name) widget.onChanged('');
    } catch (_) {
      if (mounted) setState(() => error = '删除失败，请重试');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<String>>(
      future: options,
      builder: (context, snapshot) {
        final values = <String>{
          ...?snapshot.data,
          if (widget.selected.isNotEmpty) widget.selected
        }.toList();
        final colors = Theme.of(context).colorScheme;
        final textStyle = Theme.of(context).textTheme.labelLarge!;
        double measure(String text) {
          final painter = TextPainter(
              text: TextSpan(text: text, style: textStyle),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context))
            ..layout();
          final width = painter.width;
          painter.dispose();
          return width;
        }

        final contentWidth =
            values.fold<double>(0, (width, v) => math.max(width, measure(v))) +
                32;
        final selectionWidth = contentWidth.clamp(96.0, 272.0);
        final managementWidth = math.max(
            selectionWidth + 80,
            editing != null
                ? 248.0
                : deleting != null
                    ? 232.0
                    : 176.0);
        final iconStyle = IconButton.styleFrom(
            minimumSize: const Size(40, 40),
            padding: const EdgeInsets.all(8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap);
        return MenuAnchor(
            controller: menu,
            style: MenuStyle(
                shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)))),
            menuChildren: [
              SizedBox(
                  key: const ValueKey('desktop-scanner-panel'),
                  width: math.min(managing ? managementWidth : selectionWidth,
                      MediaQuery.sizeOf(context).width - 40),
                  child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (managing)
                          Align(
                              alignment: Alignment.centerRight,
                              child: IconButton(
                                  tooltip: '新增扫码枪',
                                  style: iconStyle,
                                  onPressed: busy
                                      ? null
                                      : () => setState(() {
                                            editing = '';
                                            draft = '';
                                            error = null;
                                          }),
                                  icon: const Icon(Icons.add, size: 18))),
                        if (snapshot.hasError)
                          TextButton(
                              onPressed: () => setState(() => options =
                                  OrderDao(widget.database)
                                      .scannerGunOptions()),
                              child: const Text('读取失败，重试')),
                        if (editing != null)
                          Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                  color: colors.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(10)),
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextFormField(
                                        key: const ValueKey(
                                            'desktop-scanner-label'),
                                        initialValue: draft,
                                        autofocus: true,
                                        decoration: const InputDecoration(
                                            labelText: '扫码枪名称'),
                                        onChanged: (v) => draft = v,
                                        onFieldSubmitted: (_) => save(values)),
                                    Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: [
                                          TextButton(
                                              onPressed: busy
                                                  ? null
                                                  : () => setState(
                                                      () => editing = null),
                                              child: const Text('取消')),
                                          TextButton(
                                              onPressed: busy
                                                  ? null
                                                  : () => save(values),
                                              child: const Text('保存名称'))
                                        ])
                                  ])),
                        if (error != null)
                          Text(error!, style: TextStyle(color: colors.error)),
                        ConstrainedBox(
                            constraints: BoxConstraints(
                                maxHeight: math.min(managing ? 400 : 320,
                                    MediaQuery.sizeOf(context).height * (managing ? .6 : .4))),
                            child: SingleChildScrollView(
                                primary: false,
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (final value in values)
                                        Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                      child: TextButton(
                                                          key: ValueKey(
                                                              'desktop-scanner-option-$value'),
                                                          onPressed: busy
                                                              ? null
                                                              : () {
                                                                  widget
                                                                      .onChanged(
                                                                          value);
                                                                  menu.close();
                                                                },
                                                          style: TextButton.styleFrom(
                                                              alignment: Alignment
                                                                  .center,
                                                              foregroundColor:
                                                                  widget.selected == value
                                                                      ? colors
                                                                          .primary
                                                                      : colors
                                                                          .onSurface,
                                                              backgroundColor:
                                                                  widget.selected == value
                                                                      ? colors
                                                                          .primaryContainer
                                                                      : null,
                                                              minimumSize: const Size(
                                                                  0, 32),
                                                              padding: const EdgeInsets.symmetric(
                                                                  horizontal:
                                                                      8)),
                                                          child: Tooltip(
                                                              message: value,
                                                              child: Text(value,
                                                                  textAlign: TextAlign.center,
                                                                  semanticsLabel: widget.selected == value ? '$value, 已选择' : value,
                                                                  style: TextStyle(fontWeight: widget.selected == value ? FontWeight.w700 : FontWeight.w500),
                                                                  maxLines: 1,
                                                                  overflow: TextOverflow.ellipsis)))),
                                                  if (managing) ...[
                                                    IconButton(
                                                        tooltip: '编辑扫码枪 $value',
                                                        style: iconStyle,
                                                        onPressed: busy
                                                            ? null
                                                            : () =>
                                                                setState(() {
                                                                  editing =
                                                                      value;
                                                                  draft = value;
                                                                  error = null;
                                                                }),
                                                        icon: const Icon(
                                                            Icons.edit_outlined,
                                                            size: 17)),
                                                    IconButton(
                                                        tooltip: '删除扫码枪 $value',
                                                        style: iconStyle,
                                                        onPressed: busy
                                                            ? null
                                                            : () => setState(
                                                                () => deleting =
                                                                    value),
                                                        icon: const Icon(
                                                            Icons
                                                                .delete_outline,
                                                            size: 17))
                                                  ]
                                                ],
                                              ),
                                              if (deleting == value)
                                                Wrap(
                                                    alignment:
                                                        WrapAlignment.end,
                                                    crossAxisAlignment:
                                                        WrapCrossAlignment
                                                            .center,
                                                    spacing: 8,
                                                    children: [
                                                      const Text('仅移除可选项'),
                                                      TextButton(
                                                          onPressed: busy
                                                              ? null
                                                              : () => setState(
                                                                  () =>
                                                                      deleting =
                                                                          null),
                                                          child:
                                                              const Text('取消')),
                                                      TextButton(
                                                          onPressed: busy
                                                              ? null
                                                              : () =>
                                                                  remove(value),
                                                          style: TextButton
                                                              .styleFrom(
                                                                  foregroundColor:
                                                                      colors
                                                                          .error),
                                                          child: const Text(
                                                              '确认删除'))
                                                    ]),
                                            ])
                                    ]))),
                        const Divider(height: 16),
                        Row(children: [
                          IconButton(
                              tooltip: '清除选择',
                              style: iconStyle,
                              onPressed: busy
                                  ? null
                                  : () {
                                      widget.onChanged('');
                                      menu.close();
                                    },
                              icon: const Icon(Icons.restart_alt, size: 20)),
                          const Spacer(),
                          IconButton(
                              tooltip: managing ? '完成管理' : '管理扫码枪',
                              style: iconStyle,
                              onPressed: busy
                                  ? null
                                  : () => setState(() {
                                        managing = !managing;
                                        editing = null;
                                        deleting = null;
                                      }),
                              icon: Icon(
                                  managing ? Icons.check : Icons.edit_outlined,
                                  size: 20))
                        ]),
                      ])))
            ],
            builder: (context, controller, child) => TextButton.icon(
                key: const ValueKey('desktop-scanner-menu'),
                style: TextButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    backgroundColor: colors.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10))),
                onPressed: widget.enabled &&
                        snapshot.connectionState != ConnectionState.waiting
                    ? () {
                        controller.isOpen
                            ? controller.close()
                            : controller.open();
                      }
                    : null,
                icon: const Icon(Icons.qr_code_scanner, size: 18),
                label: Row(mainAxisSize: MainAxisSize.min, children: [
                  ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(
                          widget.selected.isEmpty ? '扫码枪' : widget.selected,
                          overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  const Icon(Icons.expand_more, size: 16)
                ])));
      });
}
