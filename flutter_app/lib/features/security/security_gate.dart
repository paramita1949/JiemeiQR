import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

/// Constructs business UI only inside an unlocked vault generation.
/// Database/key cleanup and authorization are owned by the supplied session.
class SecurityGate extends StatefulWidget {
  const SecurityGate(
      {super.key,
      required this.session,
      required this.builder,
      this.acquireLicense,
      this.authorizationBlock,
      this.deviceHash,
      this.lifecycleWarning,
      this.approvedAccounts = const [
        'jm',
        'jm01',
        'jm02',
        'jm03',
        'jm04',
        'jm05',
        'jm06',
        'jm07',
        'jm08',
        'jm09',
        'jm10'
      ],
      this.windows = false});

  final VaultSession session;
  final Widget Function(BuildContext) builder;
  final Future<void> Function(String account)? acquireLicense;

  /// Main supplies a persisted, non-sensitive denial code. A null code is not
  /// an authorization grant: setup/unlock/recover still use the real session.
  final String? Function()? authorizationBlock;

  /// Public device request hash supplied by the license controller, never a key.
  final String? deviceHash;
  final ValueListenable<String?>? lifecycleWarning;

  /// UI choices only. Selecting an account never grants or bypasses a license.
  final List<String> approvedAccounts;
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
  bool _savedCodes = false;
  bool _shielded = false;
  bool _foreground = true;
  bool _wasUnlocked = false;
  bool _copiedDeviceHash = false;
  bool _manualAccount = false;
  int _operation = 0;
  String? _error;
  String? _authorizationFailure;
  String? _disabledSubject;
  static const _contactMessage = '请授权，联系商家';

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
    _account.text = subject.isNotEmpty || !widget.windows
        ? subject
        : widget.approvedAccounts.contains('jm')
            ? 'jm'
            : widget.approvedAccounts.isNotEmpty
                ? widget.approvedAccounts.first
                : '';
    _manualAccount = widget.windows &&
        subject.isNotEmpty &&
        !widget.approvedAccounts.contains(subject);
    _wasUnlocked = widget.session.isUnlocked;
    _recoveryCard = widget.session.recoveryCodeOnSetup != null;
    _rememberBlockedSubject();
    _changes = widget.session.changes.listen((_) {
      if (!mounted) return;
      final unlocked = widget.session.isUnlocked;
      if (_wasUnlocked && !unlocked) {
        _clearSecrets();
        _savedCodes = false;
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

  @override
  void didUpdateWidget(covariant SecurityGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      unawaited(_changes?.cancel());
      _operation++;
      _clearSecrets();
      _busy = _recovering = _savedCodes = _shielded = false;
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
      _savedCodes = false;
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
    // Also protects stale password/reset/setup callbacks retained by a prior frame.
    if (_authorizationReason != null) {
      if (mounted) setState(() => _error = _contactMessage);
      return;
    }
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
        if (needsRecoveryCard) _recoveryCard = true;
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

  Future<void> _submit() => _run(() {
        if (!widget.session.configured) {
          return widget.session
              .setup(subject: _account.text.trim(), password: _password.text);
        }
        if (_recovering) {
          return widget.session.recover(_recovery.text.trim(), _password.text);
        }
        return widget.session.unlock(_password.text);
      }, setup: !widget.session.configured);

  Future<void> _authorize() async {
    if (_busy || !_foreground || widget.acquireLicense == null) return;
    _rememberBlockedSubject();
    // Known disabled subjects cannot be replaced, even through a stale controller.
    if (_disabledSubject != null) _account.text = _disabledSubject!;
    if (_account.text.trim().isEmpty) {
      setState(() => _error = '请输入授权账号。');
      return;
    }
    final operation = ++_operation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // This callback acquires/verifies a license; it does not unlock the vault.
      await widget.acquireLicense!(_account.text.trim());
      if (mounted && operation == _operation) {
        _error = widget.session.error;
        if (_providedAuthorizationBlock() == null &&
            _sessionAuthorizationCode(widget.session.error) == null) {
          _authorizationFailure = null;
          _disabledSubject = null;
        }
      }
    } catch (error) {
      if (mounted && operation == _operation) {
        _error = _captureAuthorizationDenial(error)
            ? _contactMessage
            : widget.session.error ?? '获取授权失败，请联网后重试。';
      }
    } finally {
      if (mounted && operation == _operation) setState(() => _busy = false);
    }
  }

  Future<void> _copyDeviceHash() async {
    final hash = widget.deviceHash;
    if (hash == null || hash.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: hash));
      if (mounted) setState(() => _copiedDeviceHash = true);
    } catch (_) {
      if (mounted) setState(() => _error = '复制失败，请手动选择设备申请码。');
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

  Widget _accountInput({bool authorizationOnly = false}) {
    final setup = !widget.session.configured;
    final fixedSubject = authorizationOnly &&
        (widget.session.configured || _disabledSubject != null);
    final chooseDefault = widget.windows &&
        setup &&
        !fixedSubject &&
        !_manualAccount &&
        widget.approvedAccounts.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (chooseDefault)
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: DropdownButtonFormField<String>(
              initialValue: widget.approvedAccounts.contains(_account.text)
                  ? _account.text
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: '默认预授权账号', border: OutlineInputBorder()),
              items: widget.approvedAccounts
                  .map((account) =>
                      DropdownMenuItem(value: account, child: Text(account)))
                  .toList(),
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _account.text = value ?? ''),
              validator: (value) =>
                  value == null || value.isEmpty ? '请选择账号。' : null,
            ))
      else
        _field(_account, '账号', readOnly: fixedSubject),
      if (widget.windows) ...[
        const SizedBox(height: 8),
        if (!authorizationOnly)
          Text(widget.approvedAccounts.contains(_account.text)
              ? '默认账号为账号级授权，不限制设备数量。'
              : '已签发账号按对应授权范围使用。'),
        if (setup && !fixedSubject)
          TextButton(
              onPressed: _busy
                  ? null
                  : () {
                      setState(() {
                        _manualAccount = !_manualAccount;
                        if (!_manualAccount &&
                            widget.approvedAccounts.isNotEmpty) {
                          _account.text = widget.approvedAccounts.contains('jm')
                              ? 'jm'
                              : widget.approvedAccounts.first;
                        }
                      });
                    },
              child: Text(_manualAccount ? '选择默认账号' : '使用已签发账号')),
      ],
    ]);
  }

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
    final blocked = _authorizationReason != null;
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
        SafeArea(
            top: false,
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                          style: TextButton.styleFrom(
                              minimumSize: const Size(0, 48)),
                          onPressed: _lock,
                          icon: const Icon(Icons.lock_outline),
                          label: const Text('锁定资料')))),
            )),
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
                          if (blocked) ...[
                            Text(_contactMessage,
                                style:
                                    Theme.of(context).textTheme.headlineSmall),
                            const SizedBox(height: 12),
                            Align(
                                alignment: Alignment.center,
                                child: SizedBox(
                                  key: const ValueKey(
                                      'security-authorization-contact-image'),
                                  width: 220,
                                  height: 220,
                                  child: Image.asset('WECHAT.png',
                                      width: 220,
                                      height: 220,
                                      fit: BoxFit.contain,
                                      semanticLabel: '商家微信联系方式',
                                      errorBuilder: (_, __, ___) =>
                                          const Center(
                                              child: Text('联系图片加载失败。'))),
                                )),
                            _accountInput(authorizationOnly: true),
                            const SizedBox(height: 16),
                            FilledButton(
                                onPressed:
                                    _busy || widget.acquireLicense == null
                                        ? null
                                        : _authorize,
                                child: const Text('重新获取授权')),
                          ] else ...[
                            Text(
                                card
                                    ? '请保存恢复卡'
                                    : setup
                                        ? '设置本地密码'
                                        : _recovering
                                            ? '恢复本地密码'
                                            : '资料已锁定',
                                style:
                                    Theme.of(context).textTheme.headlineSmall),
                            const SizedBox(height: 8),
                            Text(card
                                ? '两种恢复码用途不同，请保存在本设备以外。'
                                : setup
                                    ? '密码用于解锁本机资料。'
                                    : '恢复窗口不会自动解锁资料。'),
                            if (card) ...[
                              const SizedBox(height: 16),
                              const Text('本机密码恢复码'),
                              SelectableText(localCode ?? '恢复码暂不可用'),
                              const SizedBox(height: 12),
                              const Text('资料备份恢复码'),
                              SelectableText(backupCode ?? '恢复码暂不可用'),
                              if (!codesReady) const Text('恢复卡未完整生成，暂不能进入软件。'),
                              const SizedBox(height: 12),
                              CheckboxListTile(
                                  contentPadding: EdgeInsets.zero,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  title: const Text('我已妥善保存两种恢复码'),
                                  value: _savedCodes,
                                  onChanged: _busy
                                      ? null
                                      : (value) => setState(
                                          () => _savedCodes = value ?? false)),
                              FilledButton(
                                  onPressed: !_busy && _savedCodes && codesReady
                                      ? () {
                                          if (!session.isUnlocked) return;
                                          // Clear only the session's transient public setup slots.
                                          session.recoveryCodeOnSetup = null;
                                          session.backupCodeOnSetup = null;
                                          setState(() {
                                            _recoveryCard = false;
                                            _savedCodes = false;
                                          });
                                        }
                                      : null,
                                  child: const Text('已保存，进入软件')),
                              TextButton(
                                  onPressed: _busy ? null : _lock,
                                  child: const Text('锁定资料')),
                            ] else ...[
                              if (setup || widget.windows) _accountInput(),
                              if (widget.windows &&
                                  !widget.approvedAccounts
                                      .contains(_account.text) &&
                                  (widget.deviceHash?.isNotEmpty ?? false)) ...[
                                const SizedBox(height: 12),
                                if (widget.deviceHash?.isNotEmpty ?? false) ...[
                                  Row(children: [
                                    const Expanded(child: Text('设备申请码')),
                                    IconButton(
                                        tooltip: _copiedDeviceHash
                                            ? '设备申请码已复制'
                                            : '复制设备申请码',
                                        onPressed: _copyDeviceHash,
                                        icon: const Icon(Icons.copy_outlined)),
                                  ]),
                                  SelectableText(widget.deviceHash!),
                                ],
                              ],
                              if (_recovering && !setup)
                                _field(_recovery, '本机密码恢复码'),
                              _field(_password,
                                  setup || _recovering ? '新密码' : '本地密码',
                                  secret: true, focusNode: _passwordFocus),
                              if (setup || _recovering)
                                _field(_confirmation, '确认密码',
                                    secret: true, confirm: true),
                              const SizedBox(height: 16),
                              FilledButton(
                                  onPressed:
                                      _busy || (_shielded && session.isUnlocked)
                                          ? null
                                          : _submit,
                                  child: Text(setup
                                      ? '设置密码'
                                      : _recovering
                                          ? '重设密码并解锁'
                                          : '解锁')),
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
                                    child:
                                        Text(_recovering ? '返回密码解锁' : '忘记密码？')),
                              if (widget.windows)
                                OutlinedButton(
                                    onPressed:
                                        _busy || widget.acquireLicense == null
                                            ? null
                                            : _authorize,
                                    child: const Text('从 GitHub 获取授权')),
                              if (_shielded)
                                TextButton(
                                    onPressed: _busy ? null : _lock,
                                    child: const Text('重试锁定')),
                            ],
                          ],
                          if (_busy)
                            const Padding(
                                padding: EdgeInsets.only(top: 12),
                                child: LinearProgressIndicator()),
                          _warningBanner(),
                          if (error != null &&
                              (!blocked || error != _contactMessage))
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
