import 'dart:io';

import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';
import 'package:qrscan_windows/features/orders/ocr/gemini_waybill_ocr_service.dart';
import 'package:qrscan_windows/features/orders/ocr/modelscope_waybill_ocr_service.dart';
import 'package:qrscan_windows/features/orders/ocr/paddle_ocr_waybill_ocr_service.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_ocr_models.dart';
import 'package:qrscan_windows/features/orders/ocr/waybill_photo_ocr_service.dart';
import 'package:qrscan_windows/shared/utils/debug_event_log.dart';

typedef OcrServiceFactory = WaybillPhotoOcrService Function(
  FileAiConfigStore configStore,
  AiOcrConfig config,
);

class ConfiguredWaybillOcrService implements WaybillPhotoOcrService {
  const ConfiguredWaybillOcrService({
    this.configStore = const FileAiConfigStore(),
    this.configOverride,
    OcrServiceFactory? geminiServiceFactory,
    OcrServiceFactory? modelScopeServiceFactory,
    OcrServiceFactory? paddleOcrServiceFactory,
  })  : _geminiServiceFactory =
            geminiServiceFactory ?? _defaultGeminiServiceFactory,
        _modelScopeServiceFactory =
            modelScopeServiceFactory ?? _defaultModelScopeServiceFactory,
        _paddleOcrServiceFactory =
            paddleOcrServiceFactory ?? _defaultPaddleOcrServiceFactory;

  static WaybillPhotoOcrService _defaultGeminiServiceFactory(
    FileAiConfigStore configStore,
    AiOcrConfig config,
  ) {
    return GeminiWaybillOcrService(configStore: configStore);
  }

  static WaybillPhotoOcrService _defaultModelScopeServiceFactory(
    FileAiConfigStore configStore,
    AiOcrConfig config,
  ) {
    return ModelScopeWaybillOcrService(configStore: configStore);
  }

  static WaybillPhotoOcrService _defaultPaddleOcrServiceFactory(
    FileAiConfigStore configStore,
    AiOcrConfig config,
  ) {
    return PaddleOcrWaybillOcrService(configStore: configStore);
  }

  final FileAiConfigStore configStore;
  final AiOcrConfig? configOverride;
  final OcrServiceFactory _geminiServiceFactory;
  final OcrServiceFactory _modelScopeServiceFactory;
  final OcrServiceFactory _paddleOcrServiceFactory;

  @override
  Future<WaybillOcrDraft> recognize(
    File image, {
    Iterable<String> merchantHistoryNames = const [],
    WaybillOcrProgressCallback? onProgress,
  }) async {
    final config = configOverride ?? await configStore.load();
    final store =
        configOverride == null ? configStore : _OrderConfigSnapshot(config);
    final provider = config.usesPaddleOcr
        ? 'paddleocr'
        : config.usesModelScopeOcr
            ? 'modelscope'
            : 'gemini';
    final model = config.usesPaddleOcr
        ? config.paddleOcrModel
        : config.usesModelScopeOcr
            ? config.modelscopeModel
            : config.geminiModel;
    DebugEventLog.add(
      'AI_OCR',
      'route provider=$provider model=$model promptPreset=${config.ocrPromptPreset}',
    );
    if (config.usesPaddleOcr) {
      return _paddleOcrServiceFactory(store, config).recognize(
        image,
        merchantHistoryNames: merchantHistoryNames,
        onProgress: onProgress,
      );
    }
    if (config.usesModelScopeOcr) {
      return _modelScopeServiceFactory(store, config).recognize(
        image,
        merchantHistoryNames: merchantHistoryNames,
        onProgress: onProgress,
      );
    }
    try {
      return await _geminiServiceFactory(store, config).recognize(
        image,
        merchantHistoryNames: merchantHistoryNames,
        onProgress: onProgress,
      );
    } catch (error) {
      DebugEventLog.add(
        'AI_OCR',
        'fallback gemini_to_modelscope $error',
      );
      if (configOverride != null || !config.hasModelScopeCredential) {
        rethrow;
      }
      return _modelScopeServiceFactory(store, config).recognize(
        image,
        merchantHistoryNames: merchantHistoryNames,
        onProgress: onProgress,
      );
    }
  }
}

class _OrderConfigSnapshot extends FileAiConfigStore {
  const _OrderConfigSnapshot(this.config);
  final AiOcrConfig config;

  @override
  Future<AiOcrConfig> load() async => config;
}
