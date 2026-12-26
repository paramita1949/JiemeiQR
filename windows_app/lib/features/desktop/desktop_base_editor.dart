import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';
import 'package:flutter/material.dart';
import 'package:drift/drift.dart' show Value;
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/product_dao.dart';
import 'package:qrscan_windows/features/base_info/base_info_scan_parser.dart';
import 'desktop_workspaces.dart';
import 'desktop_order_labels.dart';
import 'desktop_supplement_labels.dart';

/// Persistent task draft, not another copy of business data.
class DesktopBaseEditor extends StatefulWidget {
  const DesktopBaseEditor(
      {super.key,
      required this.database,
      required this.task,
      required this.onSaved,
      required this.onCancel,
      this.entry,
      this.product,
      this.labelServices,
      this.productTs = false});
  final AppDatabase database;
  final DesktopTaskContext task;
  final BaseInfoEntry? entry;
  final Product? product;
  final DesktopLabelServices? labelServices;
  final bool productTs;
  final void Function(int batchId, bool sameProduct) onSaved;
  final VoidCallback onCancel;
  @override
  State<DesktopBaseEditor> createState() => _DesktopBaseEditorState();
}

class _DesktopBaseEditorState extends State<DesktopBaseEditor> {
  final _fields = <String, TextEditingController>{};
  bool _ts = false, _saving = false, _photoBusy = false;
  List<String> _locationImages = [];
  String? _error;
  DateTime? _receivedAt;
  String get _draftKey => 'base-editor-${widget.entry?.batch.id ?? 'new'}';
  int get _generation => widget.task.databaseGeneration;
  late int _startedGeneration;
  @override
  void initState() {
    super.initState();
    _startedGeneration = _generation;
    final e = widget.entry, p = e?.product ?? widget.product;
    final raw = widget.task.drafts[_draftKey];
    final draft = raw is Map ? raw : <String, Object?>{};
    final initial = {
      'code': p?.code ?? '',
      'name': p?.name ?? '',
      'batch': e?.batch.actualBatch ?? '',
      'dateBatch': e?.batch.dateBatch ?? '',
      'pieces':
          e == null ? '' : (e.currentBoxes * e.product.piecesPerBox).toString(),
      'boxesPerBoard':
          (e?.batch.boxesPerBoard ?? p?.boxesPerBoard ?? 40).toString(),
      'boxesPerLayer':
          (e?.batch.boxesPerLayer ?? p?.boxesPerLayer)?.toString() ?? '',
      'piecesPerBox': (p?.piecesPerBox ?? 12).toString(),
      'location': e?.batch.location ?? '',
      'frozen': (e?.batch.frozenBoxes ?? 0).toString(),
      'remark': e?.batch.remark ?? ''
    };
    _receivedAt = draft['receivedAt'] is String
        ? DateTime.tryParse(draft['receivedAt'] as String)
        : e == null
            ? DateTime.now()
            : e.batch.receivedAt;
    final images = draft['locationImages'];
    _locationImages = images is List
        ? images.cast<String>().toList()
        : decodeLocationPhotos(e?.batch.locationImages);
    _ts = draft['ts'] as bool? ?? e?.batch.tsRequired ?? widget.productTs;
    for (final field in initial.entries) {
      final c = TextEditingController(
          text: draft[field.key] as String? ?? field.value);
      _fields[field.key] = c;
      c.addListener(_remember);
    }
  }

  void _remember() {
    if (_generation != _startedGeneration) return;
    widget.task.drafts[_draftKey] = {
      for (final e in _fields.entries) e.key: e.value.text,
      'receivedAt': _receivedAt?.toIso8601String(),
      'locationImages': List<String>.of(_locationImages),
      'ts': _ts
    };
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _text(String name) => _fields[name]!.text.trim();
  Future<bool> _confirmDuplicate(String batch) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  title: const Text('重复批号提醒'),
                  content: Text('批号 $batch 已存在。是否按原规则继续保存？'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('继续保存'))
                  ])) ??
      false;
  Future<void> _save(bool same) async {
    if (_photoBusy) return;
    final pieces = int.tryParse(_text('pieces')),
        unit = int.tryParse(_text('piecesPerBox')),
        board = int.tryParse(_text('boxesPerBoard')),
        frozen = int.tryParse(_text('frozen'));
    if (['code', 'name', 'batch', 'dateBatch'].any((f) => _text(f).isEmpty) ||
        pieces == null ||
        unit == null ||
        board == null ||
        frozen == null ||
        pieces <= 0 ||
        unit <= 0 ||
        board <= 0 ||
        frozen < 0 ||
        pieces % unit != 0) {
      setState(() => _error = '填写产品、批号与日期批号；数量须为整箱正数，规格为正整数，冻结非负');
      return;
    }
    final layer = int.tryParse(_text('boxesPerLayer'));
    if (_text('boxesPerLayer').isNotEmpty &&
        (layer == null || layer <= 0 || layer > board)) {
      setState(() => _error = '每层箱数须为正整数，且不大于每板箱数');
      return;
    }
    widget.task.businessSaving = true;
    setState(() {
      _saving = true;
      _error = null;
    });
    final dao = ProductDao(widget.database);
    try {
      final duplicates = await (widget.database.select(widget.database.batches)
            ..where((b) => b.actualBatch.equals(_text('batch')))
            ..limit(2))
          .get();
      if (duplicates.any((b) => b.id != widget.entry?.batch.id) &&
          !await _confirmDuplicate(_text('batch'))) {
        return;
      }
      if (!mounted || _generation != _startedGeneration) return;
      final id = await widget.database.transaction(() async {
        if (widget.entry != null) {
          await dao.updateBaseInfoEntry(
              batchId: widget.entry!.batch.id,
              code: _text('code'),
              name: _text('name'),
              actualBatch: _text('batch'),
              dateBatch: _text('dateBatch'),
              currentBoxes: pieces ~/ unit,
              receivedAt: Value(_receivedAt),
              frozenBoxes: frozen,
              boxesPerBoard: board,
              boxesPerLayer: Value(layer),
              piecesPerBox: unit,
              tsRequired: _ts,
              location: _text('location').isEmpty ? null : _text('location'),
              locationImages: _locationImages,
              remark: _text('remark').isEmpty ? null : _text('remark'));
          return widget.entry!.batch.id;
        }
        final product = await dao.createProduct(
            code: _text('code'),
            name: _text('name'),
            boxesPerBoard: board,
            boxesPerLayer: Value(layer),
            piecesPerBox: unit);
        return dao.createBatch(
            productId: product,
            actualBatch: _text('batch'),
            dateBatch: _text('dateBatch'),
            initialBoxes: pieces ~/ unit,
            receivedAt: _receivedAt,
            frozenBoxes: frozen,
            boxesPerBoard: board,
            boxesPerLayer: Value(layer),
            tsRequired: _ts,
            location: _text('location').isEmpty ? null : _text('location'),
            locationImages: _locationImages,
            remark: _text('remark').isEmpty ? null : _text('remark'));
      });
      widget.task.drafts.remove(_draftKey);
      if (mounted) widget.onSaved(id, same);
    } on ProductCodeAlreadyExistsException {
      if (mounted) setState(() => _error = '产品编号重复，请修正；未保存');
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，数量或规格无效，输入仍保留；请核对后重试');
    } finally {
      widget.task.businessSaving = false;
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _summary() => ListenableBuilder(
      listenable: Listenable.merge([
        _fields['pieces']!,
        _fields['piecesPerBox']!,
        _fields['boxesPerBoard']!,
        _fields['boxesPerLayer']!
      ]),
      builder: (context, _) {
        final pieces = int.tryParse(_text('pieces')) ?? 0,
            unit = int.tryParse(_text('piecesPerBox')) ?? 0,
            board = int.tryParse(_text('boxesPerBoard')) ?? 0;
        final boxes = unit > 0 ? pieces ~/ unit : 0;
        return Container(
            padding: const EdgeInsets.all(12),
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Text(unit > 0 && board > 0
                ? '数量换算：${BoardCalculator.formatQuantity(boxes: boxes, boxesPerBoard: board, boxesPerLayer: int.tryParse(_text('boxesPerLayer')))} · ${pieces % unit} 件余数'
                : '填写规格后自动换算板箱'));
      });
  Widget _input(String field, String label, {bool number = false}) => TextField(
      key: ValueKey('base-$field'),
      controller: _fields[field],
      enabled: !_saving,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(labelText: label));
  Widget _pair(Widget a, Widget b) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        Expanded(child: a),
        const SizedBox(width: 12),
        Expanded(child: b)
      ]));
  @override
  Widget build(BuildContext context) => Card(
      key: const ValueKey('desktop-base-editor'),
      margin: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Expanded(
                  child: Text(widget.entry == null ? '新增成品资料' : '编辑批号资料',
                      style: Theme.of(context).textTheme.titleMedium)),
              if (widget.entry != null)
                IconButton(
                    key: const ValueKey('base-supplement-print'),
                    tooltip: '补码打印',
                    onPressed: _saving || _photoBusy
                        ? null
                        : () => showDesktopSupplementLabels(context,
                            productCode: _text('code'),
                            actualBatch: _text('batch'),
                            dateBatch: _text('dateBatch'),
                            services: widget.labelServices),
                    icon: const Icon(Icons.print_outlined)),
              TextButton(
                  onPressed: _saving || _photoBusy
                      ? null
                      : () {
                          widget.task.drafts.remove(_draftKey);
                          widget.onCancel();
                        },
                  child: const Text('取消'))
            ])),
        const Divider(height: 1),
        Expanded(
            child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _pair(_input('code', '产品编号'), _input('name', '产品名称')),
                      _pair(_input('batch', '批号'),
                          _input('dateBatch', '日期批号（编码，不是日期）')),
                      OutlinedButton(
                          key: const ValueKey('base-receivedAt'),
                          onPressed: _saving
                              ? null
                              : () async {
                                  final date = await showDatePicker(
                                      context: context,
                                      initialDate:
                                          _receivedAt ?? DateTime.now(),
                                      firstDate: DateTime(1900),
                                      lastDate: DateTime(2100, 12, 31));
                                  if (date != null && mounted) {
                                    setState(() => _receivedAt = date);
                                    _remember();
                                  }
                                },
                          child: Text(
                              '入库日期：${_receivedAt == null ? '未填写' : _receivedAt!.toIso8601String().substring(0, 10)}')),
                      const SizedBox(height: 12),
                      _pair(_input('pieces', '实物数量（件）', number: true),
                          _input('frozen', '冻结箱数', number: true)),
                      _pair(_input('boxesPerBoard', '每板箱数', number: true),
                          _input('piecesPerBox', '每箱件数', number: true)),
                      _input('boxesPerLayer', '每层箱数（可留空）', number: true),
                      const SizedBox(height: 12),
                      _summary(),
                      const SizedBox(height: 12),
                      _input('location', '库位'),
                      LocationPhotos(
                          images: _locationImages,
                          enabled: !_saving,
                          onBusyChanged: (busy) =>
                              setState(() => _photoBusy = busy),
                          onChanged: (images) {
                            setState(() => _locationImages = images);
                            _remember();
                          }),
                      const SizedBox(height: 12),
                      _input('remark', '成品备注'),
                      CheckboxListTile(
                          value: _ts,
                          onChanged: _saving
                              ? null
                              : (v) {
                                  setState(() => _ts = v ?? false);
                                  _remember();
                                },
                          title: const Text('TS要求'),
                          subtitle: const Text('开启时按原规则同步同产品批号'),
                          contentPadding: EdgeInsets.zero),
                      TextField(
                          key: const ValueKey('base-scan-input'),
                          decoration: const InputDecoration(
                              labelText: '粘贴或扫码枪输入箱码，回车提取'),
                          onSubmitted: (v) {
                            final result = BaseInfoScanParser.extract(v);
                            if (result == null) {
                              setState(() => _error = '箱码无法提取，原输入未替换');
                              return;
                            }
                            _fields['batch']!.text = result.batch;
                            if (result.productCode != null) {
                              _fields['code']!.text = result.productCode!;
                            }
                          }),
                      const SizedBox(height: 12),
                      const SizedBox.shrink(),
                      if (_error != null)
                        Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Semantics(
                                liveRegion: true,
                                child: Text(_error!,
                                    style: TextStyle(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error)))),
                    ]))),
        Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.entry == null)
                    OutlinedButton(
                        onPressed:
                            _saving || _photoBusy ? null : () => _save(false),
                        child: const Text('保存并新增产品')),
                  FilledButton(
                      key: const ValueKey('base-save'),
                      onPressed:
                          _saving || _photoBusy ? null : () => _save(true),
                      child: Text(_saving
                          ? '保存中…'
                          : widget.entry == null
                              ? '保存并继续同产品'
                              : '保存资料')),
                ])),
      ]));
}
