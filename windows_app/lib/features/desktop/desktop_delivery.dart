import 'package:qrscan_windows/shared/widgets/batch_identity.dart';
import 'dart:async';
import 'dart:io';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/data/daos/delivery_plan_dao.dart';
import 'package:qrscan_windows/features/delivery_plan/delivery_plan_ocr_models.dart';
import 'package:qrscan_windows/features/delivery_plan/delivery_plan_ocr_service.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';
import 'package:qrscan_windows/features/orders/ocr/windows_clipboard_image.dart';
import 'package:qrscan_windows/shared/camera/ai_document_image_picker.dart';
import 'package:qrscan_windows/shared/camera/ai_ocr_image_preparer.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_windows/shared/utils/board_calculator.dart';
import 'desktop_dates.dart';
import 'desktop_feedback.dart';
import 'desktop_workspaces.dart';

/// Session draft belongs to one named workspace. Never saved with canvas layouts.
class DesktopPlanDraft {
  const DesktopPlanDraft(this.draft, this.imagePath);
  final DeliveryPlanOcrDraft draft;
  final String imagePath;
}

typedef _DeliveryModel = ({String provider, String model, String label});

class _SelectedDeliveryModelStore extends FileAiConfigStore {
  const _SelectedDeliveryModelStore(this.source, this.selection);
  final FileAiConfigStore source;
  final _DeliveryModel? selection;

  @override
  Future<AiOcrConfig> load() async {
    final config = await source.load();
    final selected = selection;
    if (selected == null) return config;
    return config.copyWith(
      provider: selected.provider,
      geminiModel: selected.provider == AiOcrConfig.defaultProvider
          ? selected.model
          : null,
      modelscopeModel: selected.provider == AiOcrConfig.modelscopeProvider
          ? selected.model
          : null,
      paddleOcrModel: selected.provider == AiOcrConfig.paddleOcrProvider
          ? selected.model
          : null,
    );
  }
}

class DesktopDeliveryWorkspace extends StatefulWidget {
  const DesktopDeliveryWorkspace(
      {super.key,
      required this.database,
      required this.task,
      this.ocrService,
      this.imagePicker,
      this.imagePreparer = const AiOcrImagePreparer(),
      this.readClipboardImage = readWindowsClipboardImage,
      this.configStore = const FileAiConfigStore(),
      this.imageSourceDirectoryProvider,
      this.onOpenSettings});
  final AppDatabase database;
  final DesktopTaskContext task;
  final DeliveryPlanPhotoOcrService? ocrService;
  final Future<File?> Function(ImageSource)? imagePicker;
  final AiOcrImagePreparer imagePreparer;
  final Future<Uint8List?> Function() readClipboardImage;
  final FileAiConfigStore configStore;
  final Future<Directory> Function()? imageSourceDirectoryProvider;
  final VoidCallback? onOpenSettings;
  @override
  State<DesktopDeliveryWorkspace> createState() =>
      _DesktopDeliveryWorkspaceState();
}

class _DesktopDeliveryWorkspaceState extends State<DesktopDeliveryWorkspace> {
  (String, VaultSession?, int?)? _sourceImageKey;
  Future<Uint8List>? _sourceImageBytes;

  Widget _sourceImage(String path) {
    final session = VaultSession.active;
    final generation = session?.generation;
    final key = (path, session, generation);
    if (_sourceImageKey != key) {
      _sourceImageKey = key;
      _sourceImageBytes = SecurityFiles.readBytes(File(path));
    }
    Widget unavailable() => const Padding(
        padding: EdgeInsets.all(16), child: Text('原图已移动或不可用。已保存记录不受影响。'));
    return FutureBuilder<Uint8List>(
      key: ValueKey(key),
      future: _sourceImageBytes,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        final bytes = snapshot.data;
        if (snapshot.hasError ||
            bytes == null ||
            !identical(session, VaultSession.active) ||
            generation != session?.generation ||
            session?.isUnlocked == false) {
          return unavailable();
        }
        return Image.memory(bytes,
            fit: BoxFit.contain, errorBuilder: (_, __, ___) => unavailable());
      },
    );
  }

  static const _draftKey = 'delivery-plan-review';
  late final DeliveryPlanDao _dao;
  late final TextEditingController _query;
  final _searchFocus = FocusNode();
  final Map<int, String> _searchIndex = {};
  late Future<List<DeliveryPlanRecordSummary>> _records;
  Future<DeliveryPlanRecordDetail?>? _detail;
  Future<AiOcrConfig>? _loadingConfig;
  _DeliveryModel? _selectedModel;
  Uint8List? _imageBytes;
  File? _pickedImage;
  bool _readingImage = false;
  int _ticket = 0;
  int _recordTicket = 0;
  bool _recognizing = false, _saving = false, _sourceTab = false;
  String? _progress, _error, _notice;
  DesktopPlanDraft? get _draft =>
      widget.task.drafts[_draftKey] as DesktopPlanDraft?;
  bool _alive(int ticket, int generation) =>
      mounted &&
      ticket == _ticket &&
      generation == widget.task.databaseGeneration;
  @override
  void initState() {
    super.initState();
    _dao = DeliveryPlanDao(widget.database);
    _query = TextEditingController(text: widget.task.deliveryQuery);
    _records = _loadRecords();
    _loadingConfig = widget.configStore.load();
    final savedModel = widget.task.drafts['delivery-plan-model'];
    if (savedModel is Map) {
      _selectedModel = (
        provider: savedModel['provider'] as String? ?? '',
        model: savedModel['model'] as String? ?? '',
        label: savedModel['label'] as String? ?? ''
      );
    }
    final id = widget.task.deliveryRecordId;
    if (id != null) _detail = _dao.recordDetail(id);
  }

  @override
  void dispose() {
    _ticket++;
    _query.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<List<DeliveryPlanRecordSummary>> _loadRecords() async {
    final ticket = ++_recordTicket, generation = widget.task.databaseGeneration;
    final index = <int, String>{};
    final records = await _dao.recordSummaries();
    final items =
        await widget.database.select(widget.database.deliveryPlanItems).get();
    for (final item in items) {
      index.update(
          item.recordId,
          (old) =>
              '$old ${item.productCode} ${item.productName} ${item.actualBatch} ${item.dateBatch} ${item.location}',
          ifAbsent: () =>
              '${item.productCode} ${item.productName} ${item.actualBatch} ${item.dateBatch} ${item.location}');
    }
    if (mounted &&
        ticket == _recordTicket &&
        generation == widget.task.databaseGeneration) {
      _searchIndex
        ..clear()
        ..addAll(index);
    }
    return records;
  }

  void _reload() => _records = _loadRecords();

  List<_DeliveryModel> _availableModels(AiOcrConfig config) => [
        if (config.hasGeminiKey)
          for (final model in {
            config.geminiModel,
            ...config.geminiModelPresets
          })
            (provider: AiOcrConfig.defaultProvider, model: model, label: model),
        if (config.hasModelScopeCredential)
          for (final model in {
            config.modelscopeModel,
            ...config.modelScopeModelPresets
          }.where((model) => model.isNotEmpty))
            (
              provider: AiOcrConfig.modelscopeProvider,
              model: model,
              label: '魔搭 · $model'
            ),
        if (config.hasPaddleOcrCredential)
          for (final model in {
            config.paddleOcrModel,
            ...config.paddleOcrModelPresets
          })
            (
              provider: AiOcrConfig.paddleOcrProvider,
              model: model,
              label: model
            ),
      ];

  Future<void> _readImage({bool fromClipboard = false}) async {
    if (_recognizing || _saving || _readingImage) return;
    setState(() {
      _readingImage = true;
      _error = null;
    });
    try {
      final session = VaultSession.active;
      final generation = session?.generation;
      final clipboard = await widget.readClipboardImage();
      File? picked;
      if (clipboard == null && fromClipboard) {
        setState(() => _error = '剪贴板没有图片，请复制截图后重试');
        return;
      }
      if (clipboard == null) {
        picked = await (widget.imagePicker ??
            pickAiDocumentImage)(ImageSource.gallery);
        if (picked == null) return;
      }
      final bytes = clipboard ?? await SecurityFiles.readBytes(picked!);
      if (!identical(session, VaultSession.active) ||
          generation != session?.generation ||
          session?.isUnlocked == false) {
        return;
      }
      if (bytes.isEmpty) throw StateError('Empty image');
      setState(() {
        _imageBytes = bytes;
        _pickedImage = picked;
        _error = null;
        _notice = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = '未能读取图片，请重新复制或选择图片');
    } finally {
      if (mounted) setState(() => _readingImage = false);
    }
  }

  Future<String> _persistClipboardImage(Uint8List bytes) async {
    final directory =
        await (widget.imageSourceDirectoryProvider ?? appDocumentsDirectory)();
    final sourceDirectory =
        Directory(p.join(directory.path, 'delivery_plan_sources'));
    await sourceDirectory.create(recursive: true);
    final file = File(p.join(sourceDirectory.path,
        'delivery-${DateTime.now().microsecondsSinceEpoch}.jpg'));
    await SecurityFiles.writeBytes(file, bytes);
    return file.path;
  }

  Future<void> _choose(int id) async {
    if (_saving || _recognizing) return;
    if (_draft != null && !await _discard() || !mounted) return;
    setState(() {
      widget.task.deliveryRecordId = id;
      _detail = _dao.recordDetail(id);
      _error = null;
      _notice = null;
      _sourceTab = false;
    });
  }

  Future<bool> _discard() async {
    if (_draft == null) return true;
    final yes = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                    title: const Text('放弃本次复核？'),
                    content: const Text('尚未生成记录。只清除当前工作台的识别草稿，'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('继续复核')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('放弃草稿'))
                    ])) ??
        false;
    if (yes && mounted) setState(() => widget.task.drafts.remove(_draftKey));
    return yes;
  }

  void _cancelRecognition() {
    _ticket++;
    setState(() {
      _recognizing = false;
      _progress = null;
      _notice = '已取消接收本次识别结果；原记录不变';
    });
  }

  Future<void> _recognize() async {
    if (_recognizing || _saving) return;
    final bytes = _imageBytes;
    if (bytes == null) {
      setState(() => _error = '请先粘贴或选择交货计划图片');
      return;
    }
    if (_draft != null && !await _discard() || !mounted) return;
    final ticket = ++_ticket, generation = widget.task.databaseGeneration;
    setState(() {
      _recognizing = true;
      _error = null;
      _notice = null;
      _progress = '准备图片…';
    });
    try {
      final image = _pickedImage;
      final prepared = image == null
          ? await widget.imagePreparer.prepareClipboardImage(bytes)
          : await widget.imagePreparer.prepare(image);
      DeliveryPlanOcrDraft raw;
      try {
        if (!_alive(ticket, generation)) return;
        final configStore =
            _SelectedDeliveryModelStore(widget.configStore, _selectedModel);
        raw = await (widget.ocrService ??
                ConfiguredDeliveryPlanOcrService(configStore: configStore))
            .recognize(prepared.file, onProgress: (message) {
          if (_alive(ticket, generation)) setState(() => _progress = message);
        });
      } finally {
        await prepared.dispose();
      }
      if (!_alive(ticket, generation)) return;
      setState(() => _progress = '匹配成品资料与库位…');
      final enriched = await _dao.draftWithBaseLocations(raw);
      if (!_alive(ticket, generation)) return;
      if (enriched.positiveRows.isEmpty) {
        setState(() => _error = '未发现需要备货的计划行。检查原图或识别配置后重试。');
      } else {
        final sourcePath = image?.path ?? await _persistClipboardImage(bytes);
        if (!_alive(ticket, generation)) return;
        setState(() {
          widget.task.drafts[_draftKey] =
              DesktopPlanDraft(enriched, sourcePath);
          widget.task.deliveryRecordId = null;
          _detail = null;
          _sourceTab = false;
          _notice = '识别完成，尚未保存。请对照原图检查批号、数量和提醒';
        });
      }
    } on AiOcrImagePreparationException catch (e) {
      if (_alive(ticket, generation)) setState(() => _error = e.message);
    } on DeliveryPlanOcrException catch (e) {
      if (_alive(ticket, generation)) setState(() => _error = e.message);
    } catch (_) {
      if (_alive(ticket, generation)) {
        setState(() => _error = '识别未完成。检查网络与 AI 配置后重试；原记录和业务数据均保留。');
      }
    } finally {
      if (mounted && ticket == _ticket) {
        setState(() {
          _recognizing = false;
          _progress = null;
          if (generation != widget.task.databaseGeneration) {
            _notice = '数据已切换，请重新选择图片；旧识别结果未写入';
          }
        });
      }
    }
  }

  Future<void> _save() async {
    final draft = _draft;
    if (draft == null || _saving || _recognizing) return;
    setState(() {
      _saving = true;
      widget.task.businessSaving = true;
      _error = null;
    });
    try {
      final id = await _dao.createRecordFromDraft(draft.draft,
          sourceImagePath: draft.imagePath);
      widget.task.drafts.remove(_draftKey);
      widget.task.deliveryRecordId = id;
      if (mounted) {
        setState(() {
          _detail = _dao.recordDetail(id);
          _reload();
          _notice = '计划 #$id 已保存 · 订单和库存未改变';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '记录保存失败，识别草稿已保留。刷新后可再次保存。');
    } finally {
      widget.task.businessSaving = false;
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete(DeliveryPlanRecordDetail detail) async {
    if (_saving || _recognizing) return;
    final confirmed = await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
                    title: Text('删除计划 #${detail.record.id}？'),
                    content: const Text('只删除这条识别记录及明细，不删除原图，不影响订单或库存。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('保留记录')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('删除记录'))
                    ])) ??
        false;
    if (!confirmed || !mounted) return;
    setState(() {
      _saving = true;
      widget.task.businessSaving = true;
    });
    try {
      await _dao.deleteRecord(detail.record.id);
      widget.task.deliveryRecordId = null;
      if (mounted) {
        setState(() {
          _detail = null;
          _reload();
          _notice = '计划记录已删除 · 订单和库存未改变';
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '删除失败，请刷新重试；没有跳离当前记录。');
    } finally {
      widget.task.businessSaving = false;
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _card(Key key, Widget child) => Card(
      key: key,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: child);
  Widget _directory(List<DeliveryPlanRecordSummary> records) {
    final query = widget.task.deliveryQuery.trim().toLowerCase(),
        range = widget.task.deliveryRange;
    final visible = records
        .where((r) =>
            (range == null ||
                !desktopDay(r.createdAt).isBefore(range.start) &&
                    !desktopDay(r.createdAt).isAfter(range.end)) &&
            (query.isEmpty ||
                '#${r.id} ${desktopDate(r.createdAt)} ${_searchIndex[r.id] ?? ''}'
                    .toLowerCase()
                    .contains(query)))
        .toList();
    return _card(
        const ValueKey('desktop-plan-directory'),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('记录目录',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    TextField(
                        key: const ValueKey('plan-search'),
                        controller: _query,
                        focusNode: _searchFocus,
                        decoration: const InputDecoration(
                            labelText: '编号 / 产品 / 批号',
                            prefixIcon: Icon(Icons.search, size: 20)),
                        onChanged: (v) =>
                            setState(() => widget.task.deliveryQuery = v)),
                    const SizedBox(height: 8),
                    Text(
                        '筛选 ${visible.length} / ${records.length} 条 · ${visible.fold<int>(0, (n, r) => n + r.totalNeedBoxes)} 箱',
                        style: Theme.of(context).textTheme.bodySmall),
                  ])),
          const Divider(height: 1),
          Expanded(
              child: visible.isEmpty
                  ? const Center(child: Text('暂无匹配记录'))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (c, i) {
                        final r = visible[i];
                        return ListTile(
                            key: ValueKey('plan-record-${r.id}'),
                            selected: widget.task.deliveryRecordId == r.id &&
                                _draft == null,
                            leading: const Icon(Icons.description_outlined,
                                size: 20),
                            title:
                                Text('#${r.id} · ${desktopDate(r.createdAt)}'),
                            subtitle: Text(
                                '${r.lineCount} 批号 · ${r.totalNeedBoxes} 箱'),
                            onTap: _recognizing || _saving
                                ? null
                                : () => _choose(r.id));
                      })),
        ]));
  }

  Widget _source(String? path) => _card(
      const ValueKey('desktop-plan-source'),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
            padding: const EdgeInsets.all(16),
            child:
                Text('原图对照', style: Theme.of(context).textTheme.titleMedium)),
        const Divider(height: 1),
        Expanded(
            child: path == null || path.isEmpty
                ? const Center(child: Text('选择图片后在此对照'))
                : Semantics(
                    label: '交货计划原图，可缩放查看',
                    child: InteractiveViewer(
                        minScale: 0.5,
                        maxScale: 5,
                        child: Center(child: _sourceImage(path))))),
        const Padding(
            padding: EdgeInsets.all(12),
            child: Text('原图', style: TextStyle(fontSize: 12))),
      ]));
  List<_PlanLine> _lines(DeliveryPlanRecordDetail? detail) => _draft != null
      ? [
          for (final r in _draft!.draft.positiveRows)
            _PlanLine(r.productCode, r.productName, r.actualBatch, r.dateBatch,
                r.location, r.needBoxes, r.boxesPerBoard, r.piecesPerBox)
        ]
      : [
          for (final r in detail?.items ?? <DeliveryPlanRecordLine>[])
            _PlanLine(r.productCode, r.productName, r.actualBatch, r.dateBatch,
                r.location, r.needBoxes, r.boxesPerBoard, r.piecesPerBox)
        ];
  Future<void> _copy(List<_PlanLine> lines) async {
    String clean(String s) => s.replaceAll(RegExp(r'[\t\r\n]'), ' ');
    final text = [
      '产品\t实批号\t日期批号\t库位\t备货箱数\t件数',
      for (final r in lines)
        [
          r.code,
          r.batch,
          r.date,
          r.location,
          r.boxes.toString(),
          r.pieces > 0 ? (r.boxes * r.pieces).toString() : '--'
        ].map(clean).join('\t')
    ].join('\n');
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _notice = '已复制 ${lines.length} 行，可粘贴到表格');
    } catch (_) {
      if (mounted) setState(() => _error = '复制失败，请检查剪贴板后重试');
    }
  }

  Widget _review(DeliveryPlanRecordDetail? detail) {
    final lines = _lines(detail), draft = _draft;
    final warnings =
        draft?.draft.warnings ?? detail?.warnings ?? const <String>[];
    final total = lines.fold<int>(0, (n, r) => n + r.boxes);
    return _card(
        const ValueKey('desktop-plan-review'),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                              draft != null
                                  ? '待复核'
                                  : detail == null
                                      ? '交货计划'
                                      : '计划 #${detail.record.id}',
                              style: Theme.of(context).textTheme.titleLarge),
                          if (lines.isNotEmpty)
                            Chip(label: Text('$total 箱 · ${lines.length} 个批号')),
                          if (lines.isNotEmpty)
                            IconButton(
                                tooltip: '复制计划表格',
                                onPressed: () => _copy(lines),
                                icon:
                                    const Icon(Icons.copy_outlined, size: 20)),
                          if (detail != null && draft == null)
                            IconButton(
                                tooltip: '删除此计划记录',
                                onPressed:
                                    _saving ? null : () => _delete(detail),
                                icon:
                                    const Icon(Icons.delete_outline, size: 20))
                        ]),
                    const SizedBox(height: 8),
                    DesktopTaskSteps(
                        labels: const ['选择图片', '复核明细', '保存记录'],
                        current: draft != null
                            ? 1
                            : detail == null
                                ? 0
                                : 2,
                        complete: detail != null && draft == null),
                    const SizedBox(height: 8),
                    Text('仅保存计划记录，不创建订单、不扣库存',
                        style: Theme.of(context).textTheme.bodySmall),
                    if (draft != null && draft.draft.rows.length > lines.length)
                      Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                              '另有 ${draft.draft.rows.length - lines.length} 行备货量为 0，按原规则不生成记录')),
                  ])),
          if (warnings.isNotEmpty)
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: DesktopFeedback(
                    message: warnings.join('；'),
                    kind: DesktopFeedbackKind.warning)),
          const Divider(height: 1),
          Expanded(
              child: lines.isEmpty
                  ? const Center(child: Text('选择左侧记录，或选择图片开始复核'))
                  : LayoutBuilder(
                      builder: (c, size) => Column(children: [
                            _tableRow(c, null, size.maxWidth),
                            const Divider(height: 1),
                            Expanded(
                                child: ListView.builder(
                                    itemCount: lines.length,
                                    itemBuilder: (c, i) =>
                                        _tableRow(c, lines[i], size.maxWidth)))
                          ]))),
          if (draft != null)
            Padding(
                padding: const EdgeInsets.all(12),
                child:
                    Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                  TextButton(
                      onPressed: _saving ? null : _discard,
                      child: const Text('放弃草稿')),
                  FilledButton.icon(
                      key: const ValueKey('plan-save'),
                      onPressed: _saving ? null : _save,
                      icon: Icon(_saving ? Icons.hourglass_top : Icons.check),
                      label: Text(_saving ? '保存中…' : '保存记录'))
                ]))
        ]));
  }

  Widget _tableRow(BuildContext c, _PlanLine? r, double width) {
    final wide = width >= 720;
    Widget cell(String text, int flex, {bool strong = false}) => Expanded(
        flex: flex,
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(text,
                style: r == null
                    ? Theme.of(c).textTheme.labelMedium
                    : strong
                        ? Theme.of(c).textTheme.titleSmall
                        : Theme.of(c).textTheme.bodyMedium)));
    return Container(
        color: r == null ? Theme.of(c).colorScheme.surfaceContainerLow : null,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          cell(r == null ? '产品' : '${r.code}\n${r.name}', 3),
          if (r == null)
            cell('实批 / 日期批号', 3)
          else
            Expanded(
                flex: 3,
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          BatchCodeText(
                              database: widget.database,
                              productCode: r.code,
                              batch: r.batch,
                              dateBatch: r.date,
                              style: Theme.of(c).textTheme.bodyMedium),
                          Text(r.date)
                        ]))),
          cell(
              r == null
                  ? '库位'
                  : r.location.isEmpty
                      ? '--'
                      : r.location,
              2),
          cell(
              r == null
                  ? (wide ? '备货箱数' : '箱数 / 板数 / 件数')
                  : wide
                      ? '${r.boxes} 箱'
                      : '${r.boxes} 箱\n${r.board > 0 ? BoardCalculator.format(boxes: r.boxes, boxesPerBoard: r.board) : '--'}\n${r.pieces > 0 ? '${r.boxes * r.pieces} 件' : '--'}',
              2,
              strong: true),
          if (wide)
            cell(
                r == null
                    ? '板数 / 件数'
                    : '${r.board > 0 ? BoardCalculator.format(boxes: r.boxes, boxesPerBoard: r.board) : '--'}\n${r.pieces > 0 ? '${r.boxes * r.pieces} 件' : '--'}',
                3),
        ]));
  }

  Widget _modelPicker() => FutureBuilder<AiOcrConfig>(
      future: _loadingConfig,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(width: 220, child: Text('正在读取识别模型…'));
        }
        final config = snapshot.data;
        if (config == null || snapshot.hasError) {
          return const Text('识别模型读取失败');
        }
        final models = _availableModels(config);
        if (models.isEmpty) return const Text('暂无已配置的识别模型');
        final selected = models
            .where((model) =>
                model.provider == _selectedModel?.provider &&
                model.model == _selectedModel?.model)
            .firstOrNull;
        return SizedBox(
            width: 260,
            child: InputDecorator(
                decoration: const InputDecoration(labelText: '识别模型'),
                child: DropdownButtonHideUnderline(
                    child: DropdownButton<_DeliveryModel>(
                  key: const ValueKey('delivery-plan-model'),
                  isDense: true,
                  isExpanded: true,
                  menuMaxHeight: 280,
                  value: models.contains(selected) ? selected : null,
                  hint: const Text('使用默认模型'),
                  items: [
                    for (final model in models)
                      DropdownMenuItem(
                          value: model,
                          child: Text(model.label,
                              maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: _recognizing || _saving
                      ? null
                      : (model) => setState(() {
                            _selectedModel = model;
                            widget.task.drafts['delivery-plan-model'] =
                                model == null
                                    ? null
                                    : {
                                        'provider': model.provider,
                                        'model': model.model,
                                        'label': model.label,
                                      };
                          }),
                ))));
      });

  KeyEventResult _handleImagePaste(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent ||
        !HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isShiftPressed ||
        event.logicalKey != LogicalKeyboardKey.keyV) {
      return KeyEventResult.ignored;
    }
    _readImage(fromClipboard: true);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
      canRequestFocus: false,
      onKeyEvent: _handleImagePaste,
      child: CallbackShortcuts(bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyO, control: true):
            _recognize,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
      }, child: _body(context)));
  Widget _body(BuildContext context) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                  key: const ValueKey('plan-pick-image'),
                  onPressed: _recognizing || _saving || _readingImage
                      ? null
                      : () => _readImage(),
                  icon:
                      const Icon(Icons.add_photo_alternate_outlined, size: 20),
                  label: const Text('选择图片')),
              OutlinedButton.icon(
                  key: const ValueKey('plan-paste-image'),
                  onPressed: _recognizing || _saving || _readingImage
                      ? null
                      : () => _readImage(fromClipboard: true),
                  icon: const Icon(Icons.content_paste, size: 18),
                  label: const Text('粘贴图片')),
              _modelPicker(),
              if (_imageBytes != null || _draft != null)
                FilledButton.icon(
                    key: const ValueKey('plan-start-recognition'),
                    onPressed: _recognizing || _saving ? null : _recognize,
                    icon: const Icon(Icons.document_scanner_outlined, size: 18),
                    label: const Text('开始识别')),
              DesktopDateControl(
                  value: widget.task.deliveryRange,
                  label: '记录日期',
                  onChanged: (v) =>
                      setState(() => widget.task.deliveryRange = v)),
              IconButton(
                  tooltip: '刷新记录目录',
                  onPressed: _saving ? null : () => setState(_reload),
                  icon: const Icon(Icons.refresh, size: 20)),
              if (widget.onOpenSettings != null)
                IconButton(
                    tooltip: '识别配置',
                    onPressed:
                        _recognizing || _saving ? null : widget.onOpenSettings,
                    icon: const Icon(Icons.tune, size: 20)),
            ]),
        if (_imageBytes != null)
          Card(
              key: const ValueKey('plan-image-preview-card'),
              margin: const EdgeInsets.only(top: 8),
              child: SizedBox(
                  height: 144,
                  child: Row(children: [
                    Expanded(
                        child: Image.memory(_imageBytes!,
                            fit: BoxFit.contain, semanticLabel: '交货计划图片预览')),
                    IconButton(
                        tooltip: '移除图片',
                        onPressed: _readingImage || _recognizing || _saving
                            ? null
                            : () => setState(() {
                                  _imageBytes = null;
                                  _pickedImage = null;
                                }),
                        icon: const Icon(Icons.close))
                  ]))),
        if (_recognizing)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DesktopFeedback(
                  message: _progress ?? '识别中…',
                  kind: DesktopFeedbackKind.progress,
                  actionLabel: '取消',
                  onAction: _cancelRecognition)),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DesktopFeedback(
                  message: _error!,
                  kind: DesktopFeedbackKind.error,
                  onDismiss: () => setState(() => _error = null))),
        if (_notice != null)
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DesktopFeedback(
                  message: _notice!,
                  kind: DesktopFeedbackKind.success,
                  onDismiss: () => setState(() => _notice = null))),
        const SizedBox(height: 12),
        Expanded(
            child: FutureBuilder<List<DeliveryPlanRecordSummary>>(
                future: _records,
                builder: (c, s) {
                  if (s.hasError) {
                    return Center(
                        child: TextButton(
                            onPressed: () => setState(_reload),
                            child: const Text('目录读取失败 · 重试')));
                  }
                  if (!s.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return FutureBuilder<DeliveryPlanRecordDetail?>(
                      future: _draft == null ? _detail : null,
                      builder: (c, detail) {
                        final path = _draft?.imagePath ??
                            detail.data?.record.sourceImagePath;
                        return LayoutBuilder(builder: (c, size) {
                          final wide = size.maxWidth >= 1200,
                              directoryWidth =
                                  size.maxWidth >= 960 ? 256.0 : 224.0;
                          return Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                    width: directoryWidth,
                                    child: _directory(s.data!)),
                                const SizedBox(width: 12),
                                Expanded(
                                    child: detail.hasError
                                        ? Center(
                                            child: TextButton(
                                                onPressed: () {
                                                  final id = widget
                                                      .task.deliveryRecordId;
                                                  if (id != null) {
                                                    setState(() => _detail =
                                                        _dao.recordDetail(id));
                                                  }
                                                },
                                                child:
                                                    const Text('明细读取失败 · 重试')))
                                        : detail.connectionState ==
                                                ConnectionState.waiting
                                            ? const Center(
                                                child:
                                                    CircularProgressIndicator())
                                            : wide
                                                ? _review(detail.data)
                                                : Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .stretch,
                                                    children: [
                                                        Row(children: [
                                                          TextButton(
                                                              onPressed: () =>
                                                                  setState(() =>
                                                                      _sourceTab =
                                                                          false),
                                                              child: const Text(
                                                                  '复核明细')),
                                                          TextButton(
                                                              onPressed: () =>
                                                                  setState(() =>
                                                                      _sourceTab =
                                                                          true),
                                                              child: const Text(
                                                                  '原图对照'))
                                                        ]),
                                                        Expanded(
                                                            child: _sourceTab
                                                                ? _source(path)
                                                                : _review(detail
                                                                    .data))
                                                      ])),
                                if (wide) ...[
                                  const SizedBox(width: 12),
                                  SizedBox(width: 280, child: _source(path))
                                ]
                              ]);
                        });
                      });
                }))
      ]));
}

class _PlanLine {
  const _PlanLine(this.code, this.name, this.batch, this.date, this.location,
      this.boxes, this.board, this.pieces);
  final String code, name, batch, date, location;
  final int boxes, board, pieces;
}
