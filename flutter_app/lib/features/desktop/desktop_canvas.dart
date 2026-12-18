import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'desktop_canvas_model.dart';
import 'desktop_preferences.dart';

IconData desktopComponentIcon(String type) => switch (type) {
      'summary' || 'inventory' => Icons.inventory_2_outlined,
      'order-workbench' => Icons.receipt_long_outlined,
      'order-trend' => Icons.show_chart,
      'month-total' => Icons.bar_chart_outlined,
      'flow-trend' => Icons.swap_horiz,
      'shortcuts' => Icons.grid_view_outlined,
      _ => Icons.extension_outlined,
    };

/// Real Flutter canvas, not a WebView or an ordering Wrap.
class DesktopCanvas extends StatefulWidget {
  const DesktopCanvas(
      {super.key, required this.workspace, required this.componentBuilder});
  final DesktopWorkspace workspace;
  final Widget Function(DesktopWidgetConfig) componentBuilder;
  @override
  State<DesktopCanvas> createState() => _DesktopCanvasState();
}

class _DesktopCanvasState extends State<DesktopCanvas> {
  final _boardKey = GlobalKey();
  final _focus = FocusNode();
  String? _selected;
  String _notice = '布局已固定，点击编辑组件调整';
  double _scale = 1;
  CanvasSnap? _snap;
  List<DesktopWidgetConfig>? _before;
  Rect? _startRect;
  Offset? _startPointer;
  String? _dragId;
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _message(String value) {
    if (mounted) setState(() => _notice = value);
  }

  void _add(String type, {Offset? position}) {
    try {
      widget.workspace.addAt(type, position: position);
      _message('组件已添加，拖动标题摆放；锁定布局自动保存');
    } catch (_) {
      _message('画布空间不足，请移除不用的组件后再添加');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.workspace,
      builder: (context, _) {
        final w = widget.workspace, colors = Theme.of(context).colorScheme;
        return Focus(
            focusNode: _focus,
            onKeyEvent: _key,
            child: Column(children: [
              Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  color: colors.surfaceContainerLow,
                  child: Row(children: [
                    Expanded(
                        child: Semantics(
                            liveRegion: true,
                            child: Text(
                                w.warning ??
                                    (w.editing ? _notice : '布局已锁定 · 组件位置固定'),
                                style: Theme.of(context).textTheme.bodySmall))),
                    if (w.editing)
                      Text(w.dirty ? '尚未锁定保存' : '可自由调整',
                          style: TextStyle(color: colors.primary, fontSize: 12))
                  ])),
              Expanded(child: LayoutBuilder(builder: (context, c) {
                final showLibrary = w.editing;
                final libraryWidth = c.maxWidth >= 900 ? 200.0 : 160.0;
                return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showLibrary)
                        SizedBox(width: libraryWidth, child: _library()),
                      Expanded(
                          child: LayoutBuilder(builder: (context, viewport) {
                        final height = w.canvasHeight;
                        final widthScale =
                            (viewport.maxWidth - 32) / DesktopGeometry.width;
                        final heightScale = (viewport.maxHeight - 32) / height;
                        // Default board fits one desktop viewport; large custom boards may scroll.
                        _scale = (height <= 1000 && widthScale > heightScale
                                ? heightScale
                                : widthScale)
                            .clamp(.65, 1.25)
                            .toDouble();
                        return ColoredBox(
                            color: colors.surfaceContainerLow,
                            child: SingleChildScrollView(
                                child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: SizedBox(
                                            width:
                                                DesktopGeometry.width * _scale,
                                            height: height * _scale,
                                            child: FittedBox(
                                                alignment: Alignment.topLeft,
                                                fit: BoxFit.fill,
                                                child: SizedBox(
                                                    width:
                                                        DesktopGeometry.width,
                                                    height: height,
                                                    child: DragTarget<String>(
                                                        onAcceptWithDetails:
                                                            (d) {
                                                          final box = _boardKey
                                                                  .currentContext
                                                                  ?.findRenderObject()
                                                              as RenderBox?;
                                                          _add(d.data,
                                                              position: box
                                                                  ?.globalToLocal(
                                                                      d.offset));
                                                        },
                                                        builder: (context,
                                                                candidates,
                                                                rejected) =>
                                                            Stack(
                                                                key: _boardKey,
                                                                children: [
                                                                  Positioned.fill(
                                                                      child: CustomPaint(
                                                                          painter: _GridPainter(
                                                                              colors.outlineVariant,
                                                                              colors.surface,
                                                                              w.editing))),
                                                                  for (final config
                                                                      in w
                                                                          .widgets)
                                                                    _card(
                                                                        config),
                                                                  if (_snap?.x !=
                                                                      null)
                                                                    Positioned(
                                                                        left: _snap!
                                                                            .x,
                                                                        top: 0,
                                                                        bottom:
                                                                            0,
                                                                        child: Container(
                                                                            width:
                                                                                1,
                                                                            color:
                                                                                colors.primary)),
                                                                  if (_snap?.y !=
                                                                      null)
                                                                    Positioned(
                                                                        left: 0,
                                                                        right:
                                                                            0,
                                                                        top: _snap!
                                                                            .y,
                                                                        child: Container(
                                                                            height:
                                                                                1,
                                                                            color:
                                                                                colors.primary)),
                                                                  if (candidates
                                                                      .isNotEmpty)
                                                                    Positioned.fill(
                                                                        child: IgnorePointer(
                                                                            child:
                                                                                DecoratedBox(decoration: BoxDecoration(border: Border.all(color: colors.primary, width: 3))))),
                                                                  if (w.widgets
                                                                      .isEmpty)
                                                                    const Positioned(
                                                                        left:
                                                                            24,
                                                                        top: 24,
                                                                        child: Text(
                                                                            '画布暂无组件，点击编辑组件并添加')),
                                                                ])))))))));
                      })),
                    ]);
              }))
            ]));
      });
  Widget _library() => Material(
      color: Theme.of(context).colorScheme.surface,
      child: ListView(padding: const EdgeInsets.all(12), children: [
        const Text('组件库',
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
        const SizedBox(height: 8),
        const Text('点 ＋ 添加，或拖入画布\n每张卡可单独编辑和锁定', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 16),
        for (final entry in desktopWidgetTitles.entries)
          Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Draggable<String>(
                  data: entry.key,
                  feedback: Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(entry.value))),
                  child: Container(
                      decoration: BoxDecoration(
                          border: Border.all(
                              color:
                                  Theme.of(context).colorScheme.outlineVariant),
                          borderRadius: BorderRadius.circular(8)),
                      child: Column(children: [
                        Container(
                            height: 56,
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLow,
                            child: Center(
                                child: Icon(desktopComponentIcon(entry.key),
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary))),
                        Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Row(children: [
                              Expanded(
                                  child: Text(entry.value,
                                      style: const TextStyle(fontSize: 12))),
                              IconButton(
                                  key: ValueKey('canvas-add-${entry.key}'),
                                  tooltip: '添加${entry.value}',
                                  onPressed: widget.workspace.saving
                                      ? null
                                      : () => _add(entry.key),
                                  icon: const Icon(Icons.add, size: 18))
                            ]))
                      ])))),
        const Text('Ctrl+Z 撤销 / Ctrl+Shift+Z 重做\n方向键微调，Shift加快',
            style: TextStyle(fontSize: 12)),
      ]));
  Widget _card(DesktopWidgetConfig c) {
    final w = widget.workspace,
        r = w.geometry(c),
        colors = Theme.of(context).colorScheme,
        selected = _selected == c.id;
    return Positioned.fromRect(
        key: ValueKey('canvas-position-${c.id}'),
        rect: r,
        child: Semantics(
            label: c.title + (c.positionLocked ? '，已锁定' : ''),
            child: Material(
                key: ValueKey('canvas-card-${c.id}'),
                color: colors.surface,
                elevation: selected ? 2 : 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(
                        color:
                            selected ? colors.primary : colors.outlineVariant,
                        width: selected ? 2 : 1)),
                clipBehavior: Clip.antiAlias,
                child: Stack(children: [
                  Column(children: [
                    GestureDetector(
                        key: ValueKey('canvas-handle-${c.id}'),
                        behavior: HitTestBehavior.opaque,
                        dragStartBehavior: DragStartBehavior.down,
                        onTap: () => setState(() {
                              _selected = c.id;
                              _focus.requestFocus();
                            }),
                        onPanStart: w.editing && !c.positionLocked && !w.saving
                            ? (d) => _begin(c, d.globalPosition)
                            : null,
                        onPanUpdate: w.editing && !c.positionLocked && !w.saving
                            ? (d) => _update(c, d.globalPosition)
                            : null,
                        onPanEnd: w.editing && !c.positionLocked && !w.saving
                            ? (d) => _end()
                            : null,
                        onPanCancel: _cancel,
                        child: Container(
                            height: 48,
                            padding: const EdgeInsets.only(left: 12, right: 4),
                            decoration: BoxDecoration(
                                border: Border(
                                    bottom: BorderSide(
                                        color: colors.outlineVariant))),
                            child: Row(children: [
                              Icon(desktopComponentIcon(c.type),
                                  size: 18, color: colors.primary),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: Text(c.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600))),
                              if (w.editing) ...[
                                _icon(c, 'edit', '编辑', Icons.edit_outlined,
                                    () => _edit(c)),
                                _icon(
                                    c,
                                    'lock',
                                    c.positionLocked ? '解锁' : '锁定',
                                    c.positionLocked
                                        ? Icons.lock
                                        : Icons.lock_open,
                                    () => w.togglePositionLock(c.id)),
                                _icon(
                                    c,
                                    'delete',
                                    '删除',
                                    Icons.close,
                                    c.positionLocked
                                        ? null
                                        : () {
                                            w.remove(c.id);
                                            _message('组件已删除，可撤销；业务数据未删除');
                                          }),
                              ] else if (c.positionLocked)
                                const Padding(
                                    padding: EdgeInsets.all(8),
                                    child: Icon(Icons.lock_outline, size: 16)),
                            ]))),
                    Expanded(
                        child: AbsorbPointer(
                            absorbing: w.editing,
                            child: ExcludeFocus(
                                excluding: w.editing,
                                child: widget.componentBuilder(c)))),
                  ]),
                  if (w.editing && selected && !c.positionLocked)
                    Positioned(
                        right: 0,
                        bottom: 0,
                        child: GestureDetector(
                            key: ValueKey('canvas-resize-${c.id}'),
                            behavior: HitTestBehavior.opaque,
                            dragStartBehavior: DragStartBehavior.down,
                            onPanStart: (d) => _begin(c, d.globalPosition),
                            onPanUpdate: (d) =>
                                _update(c, d.globalPosition, resizing: true),
                            onPanEnd: (_) => _end(),
                            onPanCancel: _cancel,
                            child: Tooltip(
                                message: '拖动调整大小',
                                child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(Icons.open_in_full,
                                        size: 18, color: colors.primary))))),
                ]))));
  }

  Widget _icon(DesktopWidgetConfig c, String key, String label, IconData icon,
          VoidCallback? action) =>
      SizedBox(
          width: 32,
          height: 36,
          child: IconButton(
              key: ValueKey('canvas-$key-${c.id}'),
              tooltip: label + c.title,
              onPressed: widget.workspace.saving ? null : action,
              padding: EdgeInsets.zero,
              icon: Icon(icon, size: 16)));
  void _begin(DesktopWidgetConfig c, Offset pointer) {
    _focus.requestFocus();
    setState(() {
      _selected = c.id;
      _dragId = c.id;
      _before = List.of(widget.workspace.widgets);
      _startRect = widget.workspace.geometry(c);
      _startPointer = pointer;
    });
  }

  void _update(DesktopWidgetConfig c, Offset pointer, {bool resizing = false}) {
    if (_startPointer == null || _dragId != c.id) return;
    final delta = (pointer - _startPointer!) / _scale, r = _startRect!;
    final raw = resizing
        ? Rect.fromLTWH(r.left, r.top, r.width + delta.dx, r.height + delta.dy)
        : r.shift(delta);
    final snap = DesktopGeometry.snap(
        raw,
        c.type,
        widget.workspace.widgets
            .where((o) => o.id != c.id)
            .map(widget.workspace.geometry),
        scale: _scale,
        bypass: HardwareKeyboard.instance.isShiftPressed,
        resizing: resizing);
    widget.workspace.place(c.id, snap.rect, allowCollision: true);
    setState(() {
      _snap = snap;
      _notice = snap.x != null || snap.y != null ? '已吸附对齐，松开完成' : '正在自由调整，松开完成';
    });
  }

  void _end() {
    final before = _before, id = _dragId;
    if (before == null || id == null) return;
    final w = widget.workspace,
        c = w.widgets.where((c) => c.id == id).firstOrNull;
    if (c != null) {
      final r = w.geometry(c);
      if (w.widgets.any(
          (o) => o.id != id && DesktopGeometry.overlaps(r, w.geometry(o)))) {
        w.restoreGesture(before);
        _notice = '发生重叠，已回退；请移动到空白处';
      } else {
        w.remember(before);
        _notice = '已调整，点击锁定布局保存';
      }
    }
    setState(() {
      _before = null;
      _dragId = null;
      _startPointer = null;
      _snap = null;
    });
  }

  void _cancel() {
    if (_before != null) widget.workspace.restoreGesture(_before!);
    if (mounted) {
      setState(() {
        _before = null;
        _dragId = null;
        _startPointer = null;
        _snap = null;
      });
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !widget.workspace.editing) {
      return KeyEventResult.ignored;
    }
    final w = widget.workspace, key = event.logicalKey;
    if (HardwareKeyboard.instance.isControlPressed &&
        key == LogicalKeyboardKey.keyZ) {
      HardwareKeyboard.instance.isShiftPressed ? w.redo() : w.undo();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _cancel();
      return KeyEventResult.handled;
    }
    final c = w.widgets.where((c) => c.id == _selected).firstOrNull;
    if (c == null || c.positionLocked) return KeyEventResult.ignored;
    final step = HardwareKeyboard.instance.isShiftPressed ? 8.0 : 1.0;
    final delta = key == LogicalKeyboardKey.arrowLeft
        ? Offset(-step, 0)
        : key == LogicalKeyboardKey.arrowRight
            ? Offset(step, 0)
            : key == LogicalKeyboardKey.arrowUp
                ? Offset(0, -step)
                : key == LogicalKeyboardKey.arrowDown
                    ? Offset(0, step)
                    : null;
    if (delta == null) return KeyEventResult.ignored;
    final before = List.of(w.widgets);
    if (w.place(c.id, w.geometry(c).shift(delta))) {
      w.remember(before);
    } else {
      _message('该方向空间不足，位置未改变');
    }
    return KeyEventResult.handled;
  }

  Future<void> _edit(DesktopWidgetConfig c) async {
    final title = TextEditingController(text: c.title);
    var period = c.period, wide = false;
    String? error;
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                    title: const Text('编辑组件'),
                    content: SizedBox(
                        width: 360,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          TextField(
                              controller: title,
                              maxLength: 40,
                              decoration:
                                  const InputDecoration(labelText: '组件标题')),
                          if (['order-trend', 'month-total', 'flow-trend']
                              .contains(c.type))
                            DropdownButtonFormField<String>(
                                initialValue: period,
                                decoration:
                                    const InputDecoration(labelText: '统计范围'),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'week', child: Text('近7天')),
                                  DropdownMenuItem(
                                      value: 'month', child: Text('近6个月'))
                                ],
                                onChanged: (v) => period = v ?? period),
                          if (!c.positionLocked)
                            CheckboxListTile(
                                value: wide,
                                onChanged: (v) =>
                                    update(() => wide = v ?? false),
                                title: const Text('加宽组件'),
                                contentPadding: EdgeInsets.zero),
                          if (error != null)
                            Text(error!,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                          const Text('位置直接拖动，无需填写坐标。锁定只固定位置和大小。',
                              style: TextStyle(fontSize: 12)),
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () {
                            if (title.text.trim().isEmpty) {
                              update(() => error = '请填写组件标题');
                              return;
                            }
                            if (!widget.workspace.configure(c.id,
                                title: title.text,
                                period: period,
                                wide: wide)) {
                              update(() => error = '空间不足，请先移动组件再加宽');
                              return;
                            }
                            Navigator.pop(context);
                          },
                          child: const Text('应用修改'))
                    ])));
    // Dispose after the dialog has unmounted its editable subtree.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    title.dispose();
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter(this.line, this.surface, this.editing);
  final Color line, surface;
  final bool editing;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = surface);
    if (!editing) return;
    final p = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 8) {
      for (double y = 0; y < size.height; y += 8) {
        canvas.drawCircle(Offset(x, y), .6, p);
      }
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) =>
      old.line != line || old.surface != surface || old.editing != editing;
}
