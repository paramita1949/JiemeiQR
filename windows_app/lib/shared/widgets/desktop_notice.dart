import 'dart:async';
import 'package:flutter/material.dart';

/// Small desktop notice; compatibility accepts existing message/action objects
/// but never asks ScaffoldMessenger to show a mobile bottom Snackbar.
class DesktopNotice {
  DesktopNotice._(this.context);
  final BuildContext context;
  static final _active = Expando<OverlayEntry>();
  static final _timers = Expando<Timer>();
  static DesktopNotice of(BuildContext context) => DesktopNotice._(context);
  void clearSnackBars() => hideCurrentSnackBar();
  void removeCurrentSnackBar() => hideCurrentSnackBar();
  void hideCurrentSnackBar() {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _timers[overlay]?.cancel();
    _timers[overlay] = null;
    _active[overlay]?.remove();
    _active[overlay] = null;
  }

  void showSnackBar(SnackBar message) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    hideCurrentSnackBar();
    late final OverlayEntry entry;
    void close() {
      if (_active[overlay] == entry) {
        _timers[overlay]?.cancel();
        _timers[overlay] = null;
        if (entry.mounted) entry.remove();
        _active[overlay] = null;
      }
    }

    entry = OverlayEntry(builder: (ctx) {
      final colors = Theme.of(ctx).colorScheme;
      return Positioned(
          top: 16,
          right: 16,
          child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(ctx).width < 380
                      ? MediaQuery.sizeOf(ctx).width - 32
                      : 340),
              child: Material(
                  key: const ValueKey('desktop-notice'),
                  elevation: 4,
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                            child: Semantics(
                                liveRegion: true,
                                child: DefaultTextStyle(
                                    style: TextStyle(
                                        color: colors.onSurface, fontSize: 14),
                                    child: message.content))),
                        if (message.action != null)
                          TextButton(
                              onPressed: () {
                                close();
                                message.action!.onPressed();
                              },
                              child: Text(message.action!.label)),
                        IconButton(
                            tooltip: '关闭提示',
                            visualDensity: VisualDensity.compact,
                            onPressed: close,
                            icon: const Icon(Icons.close, size: 16))
                      ])))));
    });
    _active[overlay] = entry;
    entry.addListener(() {
      if (!entry.mounted && _active[overlay] == entry) {
        _timers[overlay]?.cancel();
        _timers[overlay] = null;
        _active[overlay] = null;
      }
    });
    overlay.insert(entry);
    _timers[overlay] = Timer(
        message.duration > const Duration(seconds: 8)
            ? const Duration(seconds: 8)
            : message.duration,
        close);
  }
}
