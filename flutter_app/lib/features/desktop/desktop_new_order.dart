import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/data/daos/order_dao.dart';
import 'package:qrscan_flutter/data/daos/product_dao.dart';
import 'package:qrscan_flutter/features/orders/ocr/configured_waybill_ocr_service.dart';
import 'package:qrscan_flutter/features/orders/ocr/waybill_photo_ocr_service.dart';
import 'package:qrscan_flutter/features/orders/ocr/waybill_ocr_matcher.dart';
import 'package:qrscan_flutter/features/orders/ocr/waybill_ocr_models.dart';
import 'package:qrscan_flutter/features/orders/ocr/waybill_ocr_review_screen.dart';
import 'package:qrscan_flutter/shared/camera/ai_document_image_picker.dart';
import 'package:qrscan_flutter/shared/camera/ai_ocr_image_preparer.dart';
import 'desktop_dates.dart';
import 'desktop_feedback.dart';
import 'desktop_workspaces.dart';

class DesktopOrderOcrDraft {
  const DesktopOrderOcrDraft(this.matched, this.imagePath, this.history);
  final MatchedWaybillOcrDraft matched;
  final String imagePath;
  final List<String> history;
}

class DesktopNewOrderWorkspace extends StatefulWidget {
  const DesktopNewOrderWorkspace(
      {super.key,
      required this.database,
      required this.task,
      required this.onCreated,
      this.onSettings,
      this.imagePicker,
      this.ocrService});
  final AppDatabase database;
  final DesktopTaskContext task;
  final ValueChanged<int> onCreated;
  final VoidCallback? onSettings;
  final Future<File?> Function(ImageSource)? imagePicker;
  final WaybillPhotoOcrService? ocrService;
  @override
  State<DesktopNewOrderWorkspace> createState() =>
      _DesktopNewOrderWorkspaceState();
}

class _DesktopNewOrderWorkspaceState extends State<DesktopNewOrderWorkspace> {
  final _number = TextEditingController(),
      _merchant = TextEditingController(),
      _note = TextEditingController();
  final _numberFocus = FocusNode(), _merchantFocus = FocusNode();
  DateTime _date = desktopDay(DateTime.now());
  int _ticket = 0;
  bool _saving = false, _recognizing = false;
  String? _error, _progress;
  List<String> _history = [];
  DesktopOrderOcrDraft? get _ocr =>
      widget.task.drafts['new-order-ocr'] as DesktopOrderOcrDraft?;
  @override
  void initState() {
    super.initState();
    final d = widget.task.drafts['new-order'] as Map<String, Object?>?;
    if (d != null) {
      _number.text = d['number'] as String? ?? '';
      _merchant.text = d['merchant'] as String? ?? '';
      _note.text = d['note'] as String? ?? '';
      _date = d['date'] as DateTime? ?? _date;
    }
    for (final c in [_number, _merchant, _note]) {
      c.addListener(_remember);
    }
    OrderDao(widget.database).recentMerchantNames().then((v) {
      if (mounted) setState(() => _history = v);
    });
  }

  void _remember() {
    widget.task.drafts['new-order'] = <String, Object?>{
      'number': _number.text,
      'merchant': _merchant.text,
      'note': _note.text,
      'date': _date
    };
  }

  @override
  void dispose() {
    _ticket++;
    for (final c in [_number, _merchant, _note]) {
      c.dispose();
    }
    _numberFocus.dispose();
    _merchantFocus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _recognizing) return;
    if (_number.text.trim().isEmpty) {
      setState(() => _error = '请填写运单号');
      _numberFocus.requestFocus();
      return;
    }
    if (_merchant.text.trim().isEmpty) {
      setState(() => _error = '请填写商家');
      _merchantFocus.requestFocus();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    widget.task.businessSaving = true;
    try {
      final id = await OrderDao(widget.database).createOrder(
          waybillNo: _number.text.trim(),
          merchantName: _merchant.text.trim(),
          orderDate: _date,
          remark: _note.text.trim());
      widget.task.drafts.remove('new-order');
      if (mounted) widget.onCreated(id);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败：核对运单号是否重复。当前输入已保留，可重试');
    } finally {
      widget.task.businessSaving = false;
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _recognize() async {
    if (_saving || _recognizing) return;
    final ticket = ++_ticket, generation = widget.task.databaseGeneration;
    bool valid() =>
        mounted &&
        ticket == _ticket &&
        generation == widget.task.databaseGeneration;
    setState(() {
      _recognizing = true;
      _error = null;
      _progress = '选择订单图片…';
    });
    try {
      final image = await (widget.imagePicker ??
          pickAiDocumentImage)(ImageSource.gallery);
      if (!valid() || image == null) return;
      setState(() => _progress = '准备订单图片…');
      final prepared = await const AiOcrImagePreparer().prepare(image);
      WaybillOcrDraft draft;
      try {
        if (!valid()) return;
        draft = await (widget.ocrService ?? const ConfiguredWaybillOcrService())
            .recognize(prepared.file, merchantHistoryNames: _history,
                onProgress: (message) {
          if (valid()) setState(() => _progress = message);
        });
      } finally {
        await prepared.dispose();
      }
      if (!valid()) return;
      setState(() => _progress = '匹配产品、批号与可用库存…');
      final matched =
          await WaybillOcrMatcher(ProductDao(widget.database)).match(draft);
      if (!valid()) return;
      setState(() => widget.task.drafts['new-order-ocr'] =
          DesktopOrderOcrDraft(matched, image.path, _history));
    } catch (_) {
      if (valid()) setState(() => _error = '识别未完成，请检查网络和识别配置后重试；尚未写入订单');
    } finally {
      if (mounted && ticket == _ticket) {
        setState(() {
          _recognizing = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _discardOcr() async {
    if (_saving) return;
    final yes = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                    title: const Text('放弃识别复核？'),
                    content: const Text('尚未录入订单，仅清除当前识别草稿。手工订单草稿保持不变。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('继续复核')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('放弃草稿'))
                    ])) ??
        false;
    if (yes && mounted) {
      setState(() {
        widget.task.drafts.remove('new-order-ocr');
        widget.task.drafts.remove('order-ocr-review-input');
      });
    }
  }

  Future<void> _ocrSaved(String merchant) async {
    final draft = _ocr!;
    final raw = draft.matched.source.waybillNo.trim();
    final normalized = raw.replaceFirst(RegExp(r'^0+'), '');
    final rows = await (widget.database.select(widget.database.orders)
          ..where(
              (o) => o.waybillNo.equals(normalized.isEmpty ? '0' : normalized)))
        .get();
    widget.task.drafts.remove('new-order-ocr');
    widget.task.drafts.remove('order-ocr-review-input');
    if (mounted && rows.isNotEmpty) widget.onCreated(rows.last.id);
  }

  @override
  Widget build(BuildContext context) {
    final ocr = _ocr;
    if (ocr != null) {
      return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            Row(children: [
              TextButton.icon(
                  onPressed: widget.task.businessSaving ? null : _discardOcr,
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('返回手工录入')),
              const Spacer(),
              Text('识别完成 · 复核后录入', style: Theme.of(context).textTheme.bodySmall)
            ]),
            const SizedBox(height: 8),
            Expanded(
                child: WaybillOcrReviewScreen(
                    desktop: true,
                    database: widget.database,
                    task: widget.task,
                    orderDao: OrderDao(widget.database),
                    matched: ocr.matched,
                    merchantHistoryNames: ocr.history,
                    sourceImagePath: ocr.imagePath,
                    onSaved: _ocrSaved))
          ]));
    }
    final form = Card(
        key: const ValueKey('desktop-new-order'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const Icon(Icons.receipt_long_outlined),
                    const SizedBox(width: 12),
                    Text('新建订单', style: Theme.of(context).textTheme.titleLarge)
                  ]),
                  const SizedBox(height: 16),
                  const DesktopTaskSteps(
                      labels: ['填写订单', '添加商品', '拣货出库'], current: 0),
                  const SizedBox(height: 24),
                  TextField(
                      key: const ValueKey('new-order-number'),
                      controller: _number,
                      focusNode: _numberFocus,
                      autofocus: true,
                      decoration: const InputDecoration(
                          labelText: '运单号', prefixIcon: Icon(Icons.tag))),
                  const SizedBox(height: 16),
                  TextField(
                      key: const ValueKey('new-order-merchant'),
                      controller: _merchant,
                      focusNode: _merchantFocus,
                      decoration: const InputDecoration(
                          labelText: '商家',
                          prefixIcon: Icon(Icons.storefront_outlined))),
                  if (_history.isNotEmpty)
                    Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: _history
                                .take(6)
                                .map((h) => ActionChip(
                                    label: Text(h),
                                    onPressed: () => _merchant.text = h))
                                .toList())),
                  const SizedBox(height: 16),
                  DesktopDateControl(
                      value: DateTimeRange(start: _date, end: _date),
                      label: '运单日期',
                      onChanged: (r) {
                        if (r != null) {
                          setState(() => _date = r.start);
                          _remember();
                        }
                      }),
                  const SizedBox(height: 16),
                  TextField(
                      controller: _note,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: '备注（可选）')),
                  const SizedBox(height: 16),
                  if (_error != null)
                    DesktopFeedback(
                        message: _error!, kind: DesktopFeedbackKind.error),
                  const SizedBox(height: 16),
                  Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.icon(
                          key: const ValueKey('new-order-save'),
                          onPressed: _saving || _recognizing ? null : _save,
                          icon: Icon(
                              _saving
                                  ? Icons.hourglass_top
                                  : Icons.arrow_forward,
                              size: 18),
                          label: Text(_saving ? '创建中…' : '创建并添加商品'))),
                ])));
    final tools = Card(
        key: const ValueKey('desktop-new-order-context'),
        margin: EdgeInsets.zero,
        child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('从图片录入', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  const Text('选择订单截图，在同屏对照原图、校验候选批号及库存，确认后录入。'),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                      key: const ValueKey('new-order-ocr'),
                      onPressed: _saving || _recognizing ? null : _recognize,
                      icon: const Icon(Icons.add_photo_alternate_outlined,
                          size: 18),
                      label: const Text('选择订单图片')),
                  if (widget.onSettings != null)
                    TextButton.icon(
                        onPressed: _recognizing ? null : widget.onSettings,
                        icon: const Icon(Icons.tune, size: 18),
                        label: const Text('识别配置')),
                  if (_recognizing)
                    DesktopFeedback(
                        message: _progress ?? '识别中…',
                        kind: DesktopFeedbackKind.progress,
                        actionLabel: '取消',
                        onAction: () {
                          _ticket++;
                          setState(() {
                            _recognizing = false;
                            _progress = null;
                          });
                        }),
                  const SizedBox(height: 24),
                  const Divider(),
                  const SizedBox(height: 16),
                  Text('操作顺序', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  const Text(
                      '1  创建订单，不扣库存\n2  添加产品并核对批号\n3  拣货完成后确认出库\n\n未保存输入会保留在当前工作台，切换标签再回来可继续。'),
                ])));
    return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save
        },
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: LayoutBuilder(
                builder: (c, b) => SingleChildScrollView(
                    child: b.maxWidth >= 850
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                SizedBox(width: 480, child: form),
                                const SizedBox(width: 16),
                                Expanded(
                                    child: Align(
                                        alignment: Alignment.topLeft,
                                        child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                                maxWidth: 480),
                                            child: tools)))
                              ])
                        : Column(children: [
                            form,
                            const SizedBox(height: 16),
                            tools
                          ])))));
  }
}
