import 'package:flutter/material.dart';
import 'package:qrscan_flutter/data/app_database.dart';

class DesktopStatusBadge extends StatelessWidget {
  const DesktopStatusBadge({super.key, required this.status});
  final OrderStatus status;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (label, icon, lightBg, lightFg, darkBg, darkFg) = switch (status) {
      OrderStatus.pending => (
          '待拣货',
          Icons.pending_actions,
          const Color(0xFFFFF3D6),
          const Color(0xFF75500E),
          const Color(0xFF4A391A),
          const Color(0xFFF6DCA6)
        ),
      OrderStatus.picked => (
          '已拣货',
          Icons.checklist,
          const Color(0xFFE8F0FF),
          const Color(0xFF234F9B),
          const Color(0xFF203D63),
          const Color(0xFFC8DEFF)
        ),
      OrderStatus.done => (
          '已出库',
          Icons.check_circle_outline,
          const Color(0xFFE3F4EA),
          const Color(0xFF1B6040),
          const Color(0xFF1C4535),
          const Color(0xFFBDE8CD)
        )
    };
    return Semantics(
        label: '订单阶段：$label',
        child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: dark ? darkBg : lightBg,
                borderRadius: BorderRadius.circular(8)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16, color: dark ? darkFg : lightFg),
              const SizedBox(width: 4),
              Flexible(
                  child: Text(label,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: dark ? darkFg : lightFg)))
            ])));
  }
}
