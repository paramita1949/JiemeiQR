import 'package:flutter/material.dart';
import 'package:qrscan_windows/shared/utils/board_calculator.dart';

/// Natural-width navigation. Counts are information, not another row of buttons.
class DesktopOrderViewTabs extends StatelessWidget {
  const DesktopOrderViewTabs(
      {super.key,
      required this.value,
      required this.unpickedBoxes,
      required this.pickedBoxes,
      required this.hasOrder,
      required this.onChanged});
  final String value;
  final int unpickedBoxes, pickedBoxes;
  final bool hasOrder;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Wrap(spacing: 0, runSpacing: 0, children: [
      for (final e in [
        ('unpicked-view', '未拣货汇总', unpickedBoxes),
        ('picked-view', '已拣货汇总', pickedBoxes),
        ('orders', '订单详情', -1)
      ])
        Semantics(
            selected: value == e.$1,
            child: Container(
                decoration: BoxDecoration(
                    border: Border(
                        bottom: BorderSide(
                            width: 2,
                            color: value == e.$1
                                ? c.primary
                                : Colors.transparent))),
                child: TextButton(
                    key: ValueKey('desktop-right-tab-${e.$1}'),
                    onPressed: e.$1 == 'orders' && !hasOrder
                        ? null
                        : () => onChanged(e.$1),
                    style: TextButton.styleFrom(
                        minimumSize: const Size(0, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        foregroundColor:
                            value == e.$1 ? c.primary : c.onSurfaceVariant,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6))),
                    child: Text(e.$3 < 0 ? e.$2 : '${e.$2} · ${e.$3} 箱',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: value == e.$1
                                ? FontWeight.w700
                                : FontWeight.w500)))))
    ]);
  }
}

class DesktopBoxQuantity extends StatelessWidget {
  const DesktopBoxQuantity(
      {super.key,
      required this.boxes,
      required this.boxesPerBoard,
      this.pieces,
      this.large = false});
  final int boxes, boxesPerBoard;
  final int? pieces;
  final bool large;
  @override
  Widget build(BuildContext context) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('$boxes 箱',
                style: TextStyle(
                    fontSize: large ? 26 : 21,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.primary)),
            if (boxes >= (boxesPerBoard > 0 ? boxesPerBoard : 1))
              Text(
                  BoardCalculator.format(
                      boxes: boxes,
                      boxesPerBoard: boxesPerBoard > 0 ? boxesPerBoard : 1),
                  style: Theme.of(context).textTheme.bodySmall),
            if (pieces != null)
              Text('$pieces 件', style: Theme.of(context).textTheme.bodySmall)
          ]);
}

class DesktopStockRemainder extends StatelessWidget {
  const DesktopStockRemainder(
      {super.key,
      required this.actual,
      required this.reserved,
      required this.boxesPerBoard});
  final int actual, reserved, boxesPerBoard;
  @override
  Widget build(BuildContext context) {
    String fmt(int n) => BoardCalculator.format(
        boxes: n, boxesPerBoard: boxesPerBoard > 0 ? boxesPerBoard : 1);
    final c = Theme.of(context).colorScheme;
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('实际 ${fmt(actual)}',
              style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)),
          Text('预占 ${fmt(reserved)}',
              style: TextStyle(
                  fontSize: 13,
                  color: reserved < boxesPerBoard * 10
                      ? c.error
                      : c.onSurfaceVariant))
        ]);
  }
}

class DesktopBatchIdentity extends StatelessWidget {
  const DesktopBatchIdentity(
      {super.key,
      required this.batch,
      required this.date,
      required this.variants});
  final String batch, date;
  final List<String> variants;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final spans = <InlineSpan>[];
    for (var i = 0; i < batch.length; i++) {
      final differs = variants.length > 1 &&
          variants.any((v) => i >= v.length || v[i] != batch[i]);
      spans.add(TextSpan(
          text: batch[i],
          style: TextStyle(
              color: differs ? c.error : c.onSurface,
              fontWeight: differs ? FontWeight.w800 : FontWeight.w600)));
    }
    return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(children: spans),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontFamily: 'Consolas')),
          const SizedBox(height: 4),
          Text(date,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: c.onSurfaceVariant))
        ]);
  }
}

class DesktopMerchantMenu extends StatelessWidget {
  const DesktopMerchantMenu(
      {super.key,
      required this.options,
      required this.selected,
      required this.onChanged});
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<Set<String>> onChanged;
  @override
  Widget build(BuildContext context) => MenuAnchor(
      alignmentOffset: const Offset(0, 6),
      style: MenuStyle(
          alignment: AlignmentDirectional.bottomStart,
          shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)))),
      menuChildren: [
        MenuItemButton(
            onPressed: () => onChanged({}), child: const Text('全部商家')),
        for (final m in options)
          MenuItemButton(
              closeOnActivate: false,
              leadingIcon: Icon(
                  selected.contains(m)
                      ? Icons.check_box_outlined
                      : Icons.check_box_outline_blank,
                  size: 18),
              onPressed: () {
                final next = {...selected};
                next.contains(m) ? next.remove(m) : next.add(m);
                onChanged(next);
              },
              child: Text(m))
      ],
      builder: (context, controller, child) => TextButton.icon(
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          icon: const Icon(Icons.storefront_outlined, size: 18),
          label: Text(selected.isEmpty ? '商家' : '商家 · ${selected.length}'),
          style: TextButton.styleFrom(
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8))));
}
