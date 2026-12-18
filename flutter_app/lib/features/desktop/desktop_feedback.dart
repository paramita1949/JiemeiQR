import 'package:flutter/material.dart';

enum DesktopFeedbackKind { success, warning, error, progress }

/// Task-local feedback: persistent, keyboard reachable, not color alone.
class DesktopFeedback extends StatelessWidget {
  const DesktopFeedback(
      {super.key,
      required this.message,
      required this.kind,
      this.onDismiss,
      this.actionLabel,
      this.onAction});
  final String message;
  final DesktopFeedbackKind kind;
  final VoidCallback? onDismiss, onAction;
  final String? actionLabel;
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final dark = color.brightness == Brightness.dark;
    final (icon, bg, fg) = switch (kind) {
      DesktopFeedbackKind.error => (
          Icons.error_outline,
          color.errorContainer,
          color.onErrorContainer
        ),
      DesktopFeedbackKind.warning => (
          Icons.warning_amber_outlined,
          dark ? const Color(0xFF49391F) : const Color(0xFFFFF4DA),
          dark ? const Color(0xFFF5DCAD) : const Color(0xFF765016)
        ),
      DesktopFeedbackKind.success => (
          Icons.check_circle_outline,
          color.secondaryContainer,
          color.onSecondaryContainer
        ),
      DesktopFeedbackKind.progress => (
          Icons.hourglass_top,
          color.primaryContainer,
          color.onPrimaryContainer
        ),
    };
    return Semantics(
        liveRegion: true,
        child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
                color: bg, borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Icon(icon, color: fg, size: 20),
              const SizedBox(width: 12),
              Expanded(child: Text(message, style: TextStyle(color: fg))),
              if (onAction != null && actionLabel != null)
                TextButton(
                    onPressed: onAction,
                    child: Text(actionLabel!, style: TextStyle(color: fg))),
              if (onDismiss != null)
                IconButton(
                    tooltip: '收起提示',
                    onPressed: onDismiss,
                    icon: Icon(Icons.close, color: fg, size: 18))
            ])));
  }
}

/// These stages represent observed task state, not a timed animation.
class DesktopTaskSteps extends StatelessWidget {
  const DesktopTaskSteps(
      {super.key,
      required this.labels,
      required this.current,
      this.complete = false});
  final List<String> labels;
  final int current;
  final bool complete;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(spacing: 12, runSpacing: 8, children: [
      for (var i = 0; i < labels.length; i++)
        Semantics(
            label: labels[i] +
                (i < current || complete
                    ? '，已完成'
                    : i == current
                        ? '，当前阶段'
                        : '，未开始'),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(
                  i < current || complete
                      ? Icons.check_circle
                      : i == current
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                  size: 18,
                  color:
                      i <= current ? colors.primary : colors.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(labels[i],
                  style: TextStyle(
                      color: i == current
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                      fontWeight:
                          i == current ? FontWeight.w600 : FontWeight.w400)),
            ])),
    ]);
  }
}
