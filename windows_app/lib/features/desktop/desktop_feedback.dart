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
    final c = Theme.of(context).colorScheme,
        dark = Theme.of(context).brightness == Brightness.dark;
    final green = dark ? const Color(0xFFBDE8CD) : const Color(0xFF1B6040),
        greenBg = dark ? const Color(0xFF1C4535) : const Color(0xFFE3F4EA);
    return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0)
              Icon(Icons.arrow_forward,
                  size: 22,
                  color: i <= current
                      ? green
                      : i == current + 1
                          ? c.primary
                          : c.onSurfaceVariant),
            Semantics(
                label: labels[i] +
                    (i < current || complete
                        ? '，已完成'
                        : i == current
                            ? '，当前阶段'
                            : '，未开始'),
                child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                        color: i < current || complete
                            ? greenBg
                            : i == current
                                ? c.primaryContainer
                                : c.surface,
                        border: Border.all(
                            color: i < current || complete
                                ? green
                                : i == current
                                    ? c.primary
                                    : c.outlineVariant,
                            width: i == current && !complete ? 1.5 : 1),
                        borderRadius: BorderRadius.circular(6)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(
                          i < current || complete
                              ? Icons.check_circle
                              : Icons.radio_button_checked,
                          size: 20,
                          color: i < current || complete
                              ? green
                              : i == current
                                  ? c.primary
                                  : c.onSurfaceVariant),
                      const SizedBox(width: 8),
                      Text(labels[i],
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: i < current || complete
                                  ? green
                                  : i == current
                                      ? c.onPrimaryContainer
                                      : c.onSurfaceVariant))
                    ])))
          ]
        ]);
  }
}
