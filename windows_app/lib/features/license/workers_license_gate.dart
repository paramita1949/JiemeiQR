import 'package:flutter/material.dart';

import 'workers_license_client.dart';

/// Keeps the existing warehouse screens behind the Workers activation gate.
class WorkersLicenseGate extends StatefulWidget {
  const WorkersLicenseGate({
    required this.client,
    required this.child,
    super.key,
  });

  final WorkersLicenseClient client;
  final Widget child;

  @override
  State<WorkersLicenseGate> createState() => _WorkersLicenseGateState();
}

class _WorkersLicenseGateState extends State<WorkersLicenseGate> {
  final _key = TextEditingController();
  WorkersLicenseState? _license;
  String? _message;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    try {
      final license = await widget.client.loadAndRefresh();
      if (mounted) setState(() => _license = license);
    } on WorkersLicenseException catch (error) {
      if (mounted) setState(() => _message = _localized(error.code));
    } on Object {
      if (mounted) setState(() => _message = '授权失效，请联系微信');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activate() async {
    final key = _key.text.trim();
    if (key.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final license = await widget.client.activate(key);
      if (!mounted) return;
      _key.clear();
      setState(() => _license = license);
    } on WorkersLicenseException catch (error) {
      if (mounted) setState(() => _message = _localized(error.code));
    } on Object {
      if (mounted) setState(() => _message = '未能激活，请联系微信');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showContact() => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('联系微信'),
          scrollable: true,
          content: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Image.asset(
              'WECHAT.png',
              width: 220,
              height: 220,
              fit: BoxFit.contain,
              semanticLabel: '微信联系二维码',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final license = _license;
    if (license != null) return widget.child;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colors.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '洁美管家',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _key,
                      autofocus: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: '授权码',
                        hintText: '请输入授权码',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _activate(),
                    ),
                    if (_message != null) ...[
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _message!,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colors.error),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy ? null : _activate,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      child: Text(_busy ? '正在验证…' : '激活并继续'),
                    ),
                    const SizedBox(height: 4),
                    Center(
                      child: TextButton(
                        onPressed: _showContact,
                        child: const Text('联系微信'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String? _localized(String code) => switch (code) {
        'activation_required' => null,
        'license_not_found' || 'product_mismatch' => '请检查授权码后重试',
        'activation_limit_reached' => '设备数量已达上限，请联系微信',
        'network' || 'server_error' || 'rate_limited' => '暂时无法验证，请稍后重试',
        _ => '授权失效，请联系微信',
      };
}
