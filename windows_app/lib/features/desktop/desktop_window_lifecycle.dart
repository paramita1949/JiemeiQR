import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

/// Keep one instance alive for the app lifetime. Main calls initialize before
/// runApp. Window restoration never unlocks; the session owns every native DB.
class DesktopWindowLifecycle {
  DesktopWindowLifecycle(this.session, {MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('jiemei/security_window');

  final VaultSession session;
  final MethodChannel _channel;
  final ValueNotifier<String?> warning = ValueNotifier(null);
  Future<void>? _initialization;
  Future<void>? _locking;
  bool _disposed = false;

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    WidgetsFlutterBinding.ensureInitialized();
    _channel.setMethodCallHandler(_onNativeCall);
    try {
      final status =
          await _channel.invokeMapMethod<String, dynamic>('initialize');
      _updateWarning(status);
    } catch (_) {
      _channel.setMethodCallHandler(null);
      _initialization = null;
      warning.value = '窗口安全功能初始化失败，请重试；不要隐藏窗口。';
      rethrow;
    }
  }

  void _updateWarning(Map<dynamic, dynamic>? status) {
    if (_disposed) return;
    final messages = <String>[];
    if (status?['tray'] != true) messages.add('托盘不可用，窗口不会隐藏。');
    if (status?['hotkey'] != true) messages.add('Ctrl+Alt+L 注册失败，请使用托盘锁定。');
    if (status?['sessionNotifications'] != true) messages.add('系统锁屏监听不可用。');
    if (status?['idleTimer'] != true) messages.add('空闲锁定不可用。');
    warning.value = messages.isEmpty ? null : messages.join('\n');
  }

  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (_disposed) throw StateError('lifecycle_disposed');
    switch (call.method) {
      case 'lock':
      case 'exit':
        await lock();
        // Native conceals the view immediately; restore only after a locked frame.
        WidgetsBinding.instance.scheduleFrame();
        await WidgetsBinding.instance.endOfFrame;
        return true;
      case 'status':
        _updateWarning(call.arguments as Map<dynamic, dynamic>?);
        return null;
      case 'show':
        return true; // Notification only: no password or unlock here.
      default:
        throw MissingPluginException('Unknown security window notification');
    }
  }

  Future<void> lock() {
    if (_disposed) return Future.error(StateError('lifecycle_disposed'));
    return _locking ??= _lockSession();
  }

  Future<void> _lockSession() async {
    try {
      await session.lock();
      if (session.isUnlocked) throw StateError('lock_incomplete');
    } finally {
      _locking = null;
    }
  }

  Future<void> _invoke(String method) async {
    if (_disposed) throw StateError('lifecycle_disposed');
    await initialize();
    await _channel.invokeMethod<void>(method);
  }

  Future<void> minimize() => _invoke('minimize');
  Future<void> hideToTray() => _invoke('tray');
  Future<void> show() => _invoke('show');
  Future<void> exit() => _invoke('exit');

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    warning.dispose();
  }
}

/// A configured session may already have been locked by a query/expiry guard.
/// Fresh signed denial must still terminate that process; failed cleanup cannot
/// leave a hidden live app. First-activation denial keeps the contact screen.
Future<void> closeRevokedDesktopSession(
    VaultSession session, Future<void> Function() exitProcess) async {
  final shouldExit = session.configured || session.isUnlocked;
  session.error = '请授权，联系商家';
  try {
    await session.lock();
  } finally {
    if (shouldExit) await exitProcess();
  }
}
