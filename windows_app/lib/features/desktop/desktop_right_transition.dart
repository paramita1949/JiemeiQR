import 'package:flutter/material.dart';

/// Only opacity changes; all three child states remain mounted in their stack.
class DesktopRightTransition extends StatefulWidget {
  const DesktopRightTransition(
      {super.key, required this.mode, required this.child});
  final String mode;
  final Widget child;
  @override
  State<DesktopRightTransition> createState() => _DesktopRightTransitionState();
}

class _DesktopRightTransitionState extends State<DesktopRightTransition>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 160), value: 1);
  @override
  void didUpdateWidget(DesktopRightTransition old) {
    super.didUpdateWidget(old);
    if (old.mode != widget.mode) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1;
      } else {
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _controller, child: widget.child);
}
