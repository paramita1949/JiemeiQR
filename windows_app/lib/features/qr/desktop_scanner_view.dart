import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// USB keyboard-wedge scanners submit on Enter, just like manual/pasted input.
/// No camera/plugin controller is constructed on this route.
class DesktopScannerView extends StatefulWidget {
  const DesktopScannerView({
    super.key,
    this.title = '扫描箱贴二维码',
    this.validateResult,
    this.showEndScanAction = false,
    this.endScanResult,
    this.startFromGallery = false,
  });

  final String title;
  final bool Function(String value)? validateResult;
  final bool showEndScanAction;
  final String? endScanResult;
  final bool startFromGallery;

  @override
  State<DesktopScannerView> createState() => _DesktopScannerViewState();
}

class _DesktopScannerViewState extends State<DesktopScannerView> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  String? _error;
  bool _handled = false;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (_handled) return;
    final value = _input.text.trim();
    if (value.isEmpty || widget.validateResult?.call(value) == false) {
      setState(() => _error = value.isEmpty ? '请输入扫码内容' : '格式不匹配，请重新扫描或输入');
      _input.selection =
          TextSelection(baseOffset: 0, extentOffset: _input.text.length);
      _focus.requestFocus();
      return;
    }
    _handled = true;
    Navigator.of(context).pop(value);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || _handled) return;
    _input.text = data?.text ?? '';
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title), actions: [
          if (widget.showEndScanAction)
            TextButton(
              onPressed: () => Navigator.of(context).pop(widget.endScanResult),
              child: const Text('结束扫描'),
            ),
        ]),
        body: Center(
            child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('请使用 USB 扫码枪扫描，回车确认；也可粘贴或手动输入。'),
              const SizedBox(height: 16),
              TextField(
                key: const Key('desktopScannerInput'),
                controller: _input,
                focusNode: _focus,
                autofocus: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                    labelText: '扫码内容',
                    errorText: _error,
                    border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 8, children: [
                OutlinedButton.icon(
                    onPressed: _paste,
                    icon: const Icon(Icons.content_paste),
                    label: const Text('粘贴')),
                FilledButton(onPressed: _submit, child: const Text('确认')),
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消')),
              ]),
              const SizedBox(height: 16),
              Text(widget.startFromGallery
                  ? 'Windows 暂不支持二维码图片识别，请改用扫码枪或输入。'
                  : 'Windows 暂不支持相机及二维码图片识别。'),
            ]),
          ),
        )),
      );
}
