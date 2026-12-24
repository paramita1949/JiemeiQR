import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';

import 'license_controller.dart';

/// Constructs business UI only inside an unlocked vault generation.
/// Database/key cleanup and authorization are owned by the supplied session.
class SecurityGate extends StatefulWidget {
  const SecurityGate(
      {super.key,
      required this.session,
      required this.builder,
      this.acquireLicense,
      this.loadSavedPassword,
      this.saveSavedPassword,
      this.loadVaultKey,
      this.saveVaultKey,
      this.saveLocalRecoveryCode,
      this.windows = false});

  final VaultSession session;
  final Widget Function(BuildContext) builder;
  final Future<void> Function(String account)? acquireLicense;

  final Future<String?> Function()? loadSavedPassword;
  final Future<void> Function(String? password)? saveSavedPassword;
  final Future<Uint8List?> Function()? loadVaultKey;
  final Future<void> Function(VaultSession? session, bool remember)?
      saveVaultKey;
  final Future<void> Function(String local)? saveLocalRecoveryCode;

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
  bool _busy = false;
  bool _recovering = false;
  bool _recoveryCard = false;
  bool _rememberPassword = false;
  bool _restoringPassword = false;
  bool _foreground = true;
  int _operation = 0;
  String? _error;
  String? _authorizationError;

  @override
  void initState() {
    super.initState();
    if (!widget.windows) WidgetsBinding.instance.addObserver(this);
    _attach();
  }

  void _attach() {
    final subject = widget.session.subjectId;
    _account.text = subject;
    _recoveryCard = widget.session.recoveryCodeOnSetup != null;
    if (widget.windows && widget.session.configured) {
      unawaited(_restoreSavedPassword());
    }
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
          !session.configured ||
          session.isUnlocked ||
          _busy ||
          _recovering ||
          _password.text.isNotEmpty ||
          password == null ||
          password.isEmpty) {
        return;
      }
      _password.text = password;
      _rememberPassword = true;
      // Restoring credentials only fills the login form. The operator must
      // explicitly click 登录 before authorization or database access starts.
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
      _operation++;
      _clearSecrets();
      _busy = _recovering = false;
      _error = null;
      _attach();
    }
  }

  void _clearSecrets() {
    _password.clear();
    _confirmation.clear();
    _recovery.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.windows) return;
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
    } else if (_foreground) {
      _foreground = false;
      unawaited(_lockAndroidSession());
    }
  }

  Future<void> _lockAndroidSession() async {
    final session = widget.session;
    await session.lock();
    if (mounted && !widget.windows) setState(() {});
  }

  Future<void> _run(Future<void> Function() action,
      {bool setup = false, bool automatic = false}) async {
    if (_busy || (!automatic && !(_form.currentState?.validate() ?? false))) {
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
        final saveKey = widget.saveVaultKey;
        if (saveKey != null) {
          try {
            await saveKey(session, _rememberPassword);
          } catch (_) {
            _rememberPassword = false;
            try {
              await saveKey(session, false);
            } catch (_) {}
            if (mounted && operation == _operation) {
              DesktopNotice.of(context).showSnackBar(
                  const SnackBar(content: Text('登录成功，密钥文件保存失败；下次需手动登录。')));
            }
          }
        }
        if (!automatic && widget.windows && widget.saveSavedPassword != null) {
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
          if (widget.windows &&
              local != null &&
              widget.saveLocalRecoveryCode != null) {
            try {
              await widget.saveLocalRecoveryCode!(local);
            } catch (_) {
              _error = '恢复码文件保存失败，请先复制并保存恢复码。';
            }
          }
          _recoveryCard = true;
        }
        if (!mounted || operation != _operation || !session.isUnlocked) return;
        _recovering = false;
        _clearSecrets();
      }
    } catch (error) {
      if (mounted && operation == _operation) {
        // Do not echo exceptions that might contain passwords or key material.
        _error = _authorizationError ?? session.error ?? '登录失败，请检查账号、密码或网络后重试。';
      }
    } finally {
      if (mounted && operation == _operation) {
        setState(() => _busy = false);
        if (!session.isUnlocked) {
          _passwordFocus.requestFocus();
        }
      }
    }
  }

  Future<void> _submit({bool automatic = false}) {
    final session = widget.session;
    final generation = session.generation;
    final firstSetup = !session.configured;
    final account = firstSetup ? _account.text.trim() : session.subjectId;
    final password = _password.text;
    final recovery = _recovery.text.trim();
    final recovering = _recovering;
    if (automatic &&
        (firstSetup || recovering || account.isEmpty || password.isEmpty)) {
      return Future.value();
    }
    Uint8List? savedKey;
    Object? savedKeyError;
    StackTrace? savedKeyStack;
    Future<Uint8List?>? savedKeyRead;
    return _run(() async {
      if (widget.windows && !firstSetup && !recovering) {
        final loadKey = widget.loadVaultKey;
        if (loadKey != null) {
          // The DPAPI key read is local and independent of signed-license
          // validation. Start both together, but do not use the key until the
          // license check has succeeded.
          savedKeyRead = loadKey().then((key) => key,
              onError: (Object error, StackTrace stack) {
            savedKeyError = error;
            savedKeyStack = stack;
            return null;
          });
        }
      }
      if (widget.windows) {
        final acquire = widget.acquireLicense;
        if (acquire == null) throw const LicenseException('license_config');
        try {
          await acquire(account);
          _authorizationError = null;
        } on LicenseException catch (error) {
          _authorizationError = LicenseController.userMessage(error);
          rethrow;
        }
        if (savedKeyRead != null) {
          savedKey = await savedKeyRead;
          if (savedKeyError != null) {
            Error.throwWithStackTrace(savedKeyError!, savedKeyStack!);
          }
        }
        if (!mounted ||
            !identical(session, widget.session) ||
            generation != session.generation) {
          return;
        }
      }
      if (firstSetup) {
        await session.setup(subject: account, password: password);
      } else if (recovering) {
        await session.recover(recovery, password);
      } else {
        final vaultKey = savedKey ?? await widget.loadVaultKey?.call();
        if (vaultKey != null) {
          try {
            await session.unlockWithMasterKey(vaultKey);
          } on Object {
            await widget.saveVaultKey?.call(null, false);
            await session.unlock(password);
          }
        } else {
          await session.unlock(password);
        }
      }
    }, setup: firstSetup, automatic: automatic);
  }

  Future<void> _copyLocalRecoveryCode() async {
    final local = widget.session.recoveryCodeOnSetup;
    if (local == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: '本机密码恢复码：$local'));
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

  Widget _accountInput() =>
      _field(_account, '账号', readOnly: widget.session.configured);

  Widget _field(TextEditingController controller, String label,
      {bool secret = false,
      FocusNode? focusNode,
      bool confirm = false,
      bool readOnly = false}) {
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
            unawaited(_submit());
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
    const blocked = false;
    if (session.isUnlocked &&
        !blocked &&
        !_busy &&
        !_recoveryCard &&
        session.error == null &&
        _error == null) {
      return Column(children: [
        Expanded(
            child: KeyedSubtree(
                key: ValueKey(session.generation),
                child: widget.builder(context))),
      ]);
    }
    final setup = !session.configured;
    final card = !blocked && _recoveryCard && session.isUnlocked;
    final localCode = card ? session.recoveryCodeOnSetup : null;
    final codesReady = localCode != null && localCode.isNotEmpty;
    final rawError = _error ?? session.error;
    final error = rawError;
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
                                onPressed: _copyLocalRecoveryCode,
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
                                            try {
                                              await widget.saveVaultKey
                                                  ?.call(null, false);
                                            } catch (_) {}
                                          }
                                        }),
                            const SizedBox(height: 16),
                            FilledButton(
                                onPressed: _busy ? null : () => _submit(),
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
    if (!widget.windows) WidgetsBinding.instance.removeObserver(this);
    _account.dispose();
    _password.dispose();
    _confirmation.dispose();
    _recovery.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }
}
