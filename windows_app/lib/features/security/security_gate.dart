import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';

/// Constructs business UI only inside an unlocked vault generation.
/// Database/key cleanup and authorization are owned by the supplied session.
class SecurityGate extends StatefulWidget {
  const SecurityGate(
      {super.key,
      required this.session,
      required this.builder,
      this.acquireLicense,
      this.authorizationBlock,
      this.lifecycleWarning,
      this.loadSavedPassword,
      this.saveSavedPassword,
      this.saveRecoveryCodes,
      this.windows = false});

  final VaultSession session;
  final Widget Function(BuildContext) builder;
  final Future<void> Function(String account)? acquireLicense;

  /// Main supplies a persisted, non-sensitive denial code. A null code is not
  /// an authorization grant: setup/unlock/recover still use the real session.
  final String? Function()? authorizationBlock;

  final ValueListenable<String?>? lifecycleWarning;
  final Future<String?> Function()? loadSavedPassword;
  final Future<void> Function(String? password)? saveSavedPassword;
  final Future<void> Function(String local, String backup)? saveRecoveryCodes;

  final bool windows;

  @override
  State<SecurityGate> createState() => _SecurityGateState();
}

class _SecurityGateState extends State<SecurityGate>
    with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _account = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  final _recovery = TextEditingController();
  final _passwordFocus = FocusNode();
  StreamSubscription<void>? _changes;
  bool _busy = false;
  bool _recovering = false;
  bool _recoveryCard = false;
  bool _rememberPassword = false;
  bool _restoringPassword = false;
  bool _shielded = false;
  bool _foreground = true;
  bool _wasUnlocked = false;
  int _operation = 0;
  String? _error;
  String? _authorizationFailure;
  String? _disabledSubject;
  static const _contactMessage = '授权未通过，请检查账号或稍后重试。';

  String? _providedAuthorizationBlock() {
    if (!widget.windows) return null;
    try {
      final reason = widget.authorizationBlock?.call();
      return reason == null || reason.isEmpty ? null : reason;
    } catch (_) {
      return 'authorization_state_unavailable';
    }
  }

  String? _sessionAuthorizationCode(String? error) {
    if (error == _contactMessage) return 'authorization_denied';
    const codes = {
      'account_disabled',
      'disabled',
      'expired',
      'subject_not_approved',
      'license_online_required'
    };
    if (codes.contains(error)) return error;
    final match =
        RegExp(r'^LicenseException\(([a-z0-9_:-]+)\)$').firstMatch(error ?? '');
    final code = match?.group(1);
    return code == 'download_failed' || code == 'download_timeout'
        ? null
        : code;
  }

  String? get _authorizationReason {
    if (!widget.windows) return null;
    return _providedAuthorizationBlock() ??
        _authorizationFailure ??
        _sessionAuthorizationCode(widget.session.error);
  }

  void _rememberBlockedSubject() {
    final reason = _authorizationReason;
    if (reason == null) return;
    final subject = widget.session.subjectId;
    if (widget.session.configured && subject.isNotEmpty) {
      _account.text = subject;
    }
    if (reason == 'account_disabled' || reason == 'disabled') {
      _disabledSubject ??= subject.isNotEmpty ? subject : _account.text.trim();
    }
    if (_disabledSubject != null) _account.text = _disabledSubject!;
  }

  bool _captureAuthorizationDenial(Object error) {
    if (!widget.windows ||
        error is! LicenseException ||
        error.code == 'download_failed' ||
        error.code == 'download_timeout') {
      return false;
    }
    _authorizationFailure = error.code;
    _rememberBlockedSubject();
    return true;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attach();
  }

  void _attach() {
    final subject = widget.session.subjectId;
    _account.text = subject;
    _wasUnlocked = widget.session.isUnlocked;
    _recoveryCard = widget.session.recoveryCodeOnSetup != null;
    _rememberBlockedSubject();
    if (widget.windows && widget.session.configured) {
      unawaited(_restoreSavedPassword());
    }
    _changes = widget.session.changes.listen((_) {
      if (!mounted) return;
      final unlocked = widget.session.isUnlocked;
      if (_wasUnlocked && !unlocked) {
        _clearSecrets();
      }
      _wasUnlocked = unlocked;
      _rememberBlockedSubject();
      setState(() {});
    }, onError: (Object _, StackTrace __) {
      if (mounted) {
        setState(() {
          _shielded = true;
          _error = '安全会话异常，请重试锁定。';
        });
      }
    });
  }

  Future<void> _restoreSavedPassword() async {
    final load = widget.loadSavedPassword;
    if (load == null || _restoringPassword) return;
    final session = widget.session;
    final operation = _operation;
    final generation = session.generation;
    _restoringPassword = true;
    try {
      final password = await load();
      if (!mounted ||
          generation != session.generation ||
          operation != _operation ||
          !identical(session, widget.session) ||
          session.isUnlocked ||
          _password.text.isNotEmpty ||
          password == null ||
          password.isEmpty) {
        return;
      }
      _password.text = password;
      _rememberPassword = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            generation != session.generation ||
            operation != _operation ||
            !identical(session, widget.session) ||
            !session.configured ||
            session.isUnlocked ||
            _busy) {
          return;
        }
        unawaited(_submit(_authorizationReason));
      });
    } catch (_) {
      // A stale or unreadable DPAPI entry must leave the normal login form usable.
    } finally {
      _restoringPassword = false;
      if (mounted) setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant SecurityGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      unawaited(_changes?.cancel());
      _operation++;
      _clearSecrets();
      _busy = _recovering = _shielded = false;
      _error = null;
      _attach();
    }
    _rememberBlockedSubject();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.windows) return; // Native events own Windows locking.
    if (state == AppLifecycleState.resumed) {
      _foreground = true; // Returning to foreground never unlocks.
    } else if (_foreground) {
      _foreground = false;
      unawaited(_lock());
    }
  }

  void _clearSecrets() {
    _password.clear();
    _confirmation.clear();
    _recovery.clear();
  }

  Future<void> _lock() async {
    final session = widget.session;
    final operation = ++_operation;
    setState(() {
      _shielded = true;
      _busy = true;
      _error = null;
      _clearSecrets();
    });
    try {
      await session.lock(); // Close all native databases, not just the UI.
      if (session.isUnlocked) throw StateError('lock_incomplete');
      if (mounted && operation == _operation) _shielded = false;
    } catch (_) {
      if (mounted && operation == _operation) {
        _error = session.error ?? '资料尚未完成锁定，请重试。';
      }
    } finally {
      if (mounted && operation == _operation) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action,
      {bool setup = false}) async {
    if (_busy || !_foreground || !(_form.currentState?.validate() ?? false)) {
      return;
    }
    final session = widget.session;
    final operation = ++_operation;
    final needsRecoveryCard =
        setup || _recovering || session.recoveryCodeOnSetup != null;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted || operation != _operation) return;
      _error = session.error;
      if (session.isUnlocked && _error == null) {
        if (widget.windows && widget.saveSavedPassword != null) {
          try {
            await widget
                .saveSavedPassword!(_rememberPassword ? _password.text : null);
          } catch (_) {
            _rememberPassword = false;
            if (mounted && operation == _operation) {
              DesktopNotice.of(context).showSnackBar(
                  const SnackBar(content: Text('密码保存失败，请重新登录后重试。')));
            }
          }
        }
        if (!mounted || operation != _operation || !session.isUnlocked) return;
        if (needsRecoveryCard) {
          final local = session.recoveryCodeOnSetup;
          final backup = _backupRecoveryCode();
          if (widget.windows &&
              local != null &&
              backup != null &&
              widget.saveRecoveryCodes != null) {
            try {
              await widget.saveRecoveryCodes!(local, backup);
            } catch (_) {
              _error = '恢复码文件保存失败，请先复制并保存恢复码。';
            }
          }
          _recoveryCard = true;
        }
        if (!mounted || operation != _operation || !session.isUnlocked) return;
        _shielded = false;
        _recovering = false;
        _clearSecrets();
      }
    } catch (error) {
      if (mounted && operation == _operation) {
        // Do not echo exceptions that might contain passwords or key material.
        _error = _captureAuthorizationDenial(error)
            ? _contactMessage
            : session.error ?? '操作失败，请检查输入后重试。';
      }
    } finally {
      if (mounted && operation == _operation) {
        setState(() => _busy = false);
        if (!session.isUnlocked && _authorizationReason == null) {
          _passwordFocus.requestFocus();
        }
      }
    }
  }

  Future<void> _submit(String? authorizationAtBuild) {
    if (authorizationAtBuild != _authorizationReason) return Future.value();
    final session = widget.session;
    final generation = session.generation;
    final firstSetup = !session.configured;
    final account = firstSetup ? _account.text.trim() : session.subjectId;
    final password = _password.text;
    final recovery = _recovery.text.trim();
    final recovering = _recovering;
    return _run(() async {
      if (widget.windows && (firstSetup || _authorizationReason != null)) {
        final acquire = widget.acquireLicense;
        if (acquire == null) throw const LicenseException('license_config');
        await acquire(account);
        if (!mounted ||
            !identical(session, widget.session) ||
            generation != session.generation) {
          return;
        }
        _authorizationFailure = null;
        _disabledSubject = null;
      }
      if (firstSetup) {
        await session.setup(subject: account, password: password);
      } else if (recovering) {
        await session.recover(recovery, password);
      } else {
        await session.unlock(password);
      }
    }, setup: firstSetup);
  }

  Future<void> _copyRecoveryCodes() async {
    final local = widget.session.recoveryCodeOnSetup;
    final backup = _backupRecoveryCode();
    if (local == null || backup == null) return;
    try {
      await Clipboard.setData(
          ClipboardData(text: '本机密码恢复码：$local\n资料备份恢复码：$backup'));
      if (mounted) {
        DesktopNotice.of(context)
            .showSnackBar(const SnackBar(content: Text('恢复码已复制。')));
      }
    } catch (_) {
      if (mounted) {
        DesktopNotice.of(context)
            .showSnackBar(const SnackBar(content: Text('复制失败，请手动选择恢复码。')));
      }
    }
  }

  String? _backupRecoveryCode() {
    // A password recovery rotates the local code but keeps the backup secret.
    try {
      return widget.session.backupCodeOnSetup ?? widget.session.backupCode;
    } catch (_) {
      return null; // A restricted license/session must not expose the secret.
    }
  }

  Widget _warningBanner() {
    final warning = widget.lifecycleWarning;
    if (warning == null) return const SizedBox.shrink();
    return ValueListenableBuilder<String?>(
        valueListenable: warning,
        builder: (context, value, _) {
          if (value == null || value.isEmpty) return const SizedBox.shrink();
          return Material(
              color: Theme.of(context).colorScheme.surface,
              child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(liveRegion: true, child: Text(value))));
        });
  }

  Widget _accountInput() => _field(_account, '账号',
      readOnly: widget.session.configured || _disabledSubject != null);

  Widget _field(TextEditingController controller, String label,
      {bool secret = false,
      FocusNode? focusNode,
      bool confirm = false,
      bool readOnly = false}) {
    final authorizationAtBuild = _authorizationReason;
    final last =
        confirm || (secret && widget.session.configured && !_recovering);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        controller: controller,
        autofocus: identical(controller, _account)
            ? !widget.session.configured
            : identical(controller, _password) && widget.session.configured,
        focusNode: focusNode,
        enabled: !_busy,
        readOnly: readOnly,
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints:
            secret && !confirm ? const [AutofillHints.password] : null,
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        decoration: InputDecoration(
            labelText: label, border: const OutlineInputBorder()),
        validator: (value) {
          if (value == null ||
              value.isEmpty ||
              (!secret && value.trim().isEmpty)) {
            return '请输入$label。';
          }
          if (confirm && value != _password.text) return '两次密码不一致。';
          return null;
        },
        onFieldSubmitted: (_) {
          if (last) {
            unawaited(_submit(authorizationAtBuild));
          } else {
            FocusScope.of(context).nextFocus();
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final authorizationAtBuild = _authorizationReason;
    final blocked = authorizationAtBuild != null;
    if (session.isUnlocked &&
        !blocked &&
        !_shielded &&
        !_busy &&
        !_recoveryCard &&
        (widget.windows || _foreground) &&
        session.error == null &&
        _error == null) {
      // Reserve space outside the business subtree; never cover toolbar/table
      // controls or keep sensitive UI alive offstage during locking.
      return Column(children: [
        Expanded(
            child: KeyedSubtree(
                key: ValueKey(session.generation),
                child: widget.builder(context))),
        _warningBanner(),
      ]);
    }
    final setup = !session.configured;
    final card = !blocked && _recoveryCard && session.isUnlocked && !_shielded;
    // Never retain recovery-code copies in widget state or show them while locked.
    final localCode = card ? session.recoveryCodeOnSetup : null;
    final backupCode = card ? _backupRecoveryCode() : null;
    final codesReady = localCode != null &&
        localCode.isNotEmpty &&
        backupCode != null &&
        backupCode.isNotEmpty;
    final rawError = _error ?? session.error;
    final error = !widget.windows && _sessionAuthorizationCode(rawError) != null
        ? '资料操作失败，请重试。'
        : rawError;
    return PopScope(
      canPop: false,
      child: Scaffold(
          body: SafeArea(
              child: Center(
                  child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SizedBox(
              width: double.infinity,
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: FocusTraversalGroup(
                      child: Form(
                    key: _form,
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                              card
                                  ? '保存恢复码'
                                  : setup
                                      ? '设置密码'
                                      : _recovering
                                          ? '重置密码'
                                          : '登录',
                              style: Theme.of(context).textTheme.headlineSmall),
                          if (card) ...[
                            const SizedBox(height: 16),
                            const Text('本机密码恢复码'),
                            SelectableText(localCode ?? '恢复码暂不可用'),
                            const SizedBox(height: 12),
                            const Text('资料备份恢复码'),
                            SelectableText(backupCode ?? '恢复码暂不可用'),
                            if (!codesReady) const Text('恢复卡未完整生成，暂不能进入软件。'),
                            const SizedBox(height: 12),
                            FilledButton(
                                onPressed: !_busy && codesReady
                                    ? () {
                                        if (!session.isUnlocked) return;
                                        // Clear only the session's transient public setup slots.
                                        session.recoveryCodeOnSetup = null;
                                        session.backupCodeOnSetup = null;
                                        setState(() {
                                          _recoveryCard = false;
                                          _error = null;
                                        });
                                      }
                                    : null,
                                child: const Text('进入软件')),
                            OutlinedButton.icon(
                                onPressed: _copyRecoveryCodes,
                                icon: const Icon(Icons.copy_outlined),
                                label: const Text('一键复制恢复码')),
                          ] else ...[
                            if (widget.windows) _accountInput(),
                            if (_recovering && !setup)
                              _field(_recovery, '本机密码恢复码'),
                            _field(
                                _password, setup || _recovering ? '新密码' : '密码',
                                secret: true, focusNode: _passwordFocus),
                            if (setup || _recovering)
                              _field(_confirmation, '确认密码',
                                  secret: true, confirm: true),
                            if (widget.windows && !_recovering)
                              CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  title: const Text('记住密码'),
                                  value: _rememberPassword,
                                  onChanged: _busy
                                      ? null
                                      : (value) async {
                                          final remember = value ?? false;
                                          setState(() =>
                                              _rememberPassword = remember);
                                          if (!remember) {
                                            try {
                                              await widget.saveSavedPassword
                                                  ?.call(null);
                                            } catch (_) {}
                                          }
                                        }),
                            const SizedBox(height: 16),
                            FilledButton(
                                onPressed:
                                    _busy || (_shielded && session.isUnlocked)
                                        ? null
                                        : () => _submit(authorizationAtBuild),
                                child: Text(setup
                                    ? '设置密码'
                                    : _recovering
                                        ? '重设密码并解锁'
                                        : '登录')),
                            if (!setup)
                              TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () {
                                          setState(() {
                                            _recovering = !_recovering;
                                            _clearSecrets();
                                            _error = null;
                                            _form.currentState?.reset();
                                          });
                                          _passwordFocus.requestFocus();
                                        },
                                  child: Text(_recovering ? '返回登录' : '忘记密码？')),
                          ],
                          if (_busy)
                            const Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: LinearProgressIndicator()),
                          _warningBanner(),
                          if (error != null)
                            Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Semantics(
                                    liveRegion: true,
                                    child: Text(error,
                                        style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .error)))),
                        ]),
                  )),
                ),
              )),
        ),
      )))),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_changes?.cancel());
    _account.dispose();
    _password.dispose();
    _confirmation.dispose();
    _recovery.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }
}
