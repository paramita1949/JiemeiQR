import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'package:image/image.dart' as img;

class AiPreparedImage {
  const AiPreparedImage({
    required this.file,
    required this.isTemporary,
  });

  final File file;
  final bool isTemporary;

  Future<void> dispose() async {
    if (isTemporary && await file.exists()) {
      await file.delete();
    }
  }
}

class AiOcrImagePreparationException implements Exception {
  const AiOcrImagePreparationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AiOcrImagePreparer {
  const AiOcrImagePreparer({
    this.maxLongEdge = 4096,
    this.maxBytes = 3 * 1024 * 1024,
    this.targetLongEdges = const [4096, 3584, 3072],
    this.jpegQualities = const [95, 92, 90, 88],
    this.outputDirectory,
  });

  final int maxLongEdge;
  final int maxBytes;
  final List<int> targetLongEdges;
  final List<int> jpegQualities;
  final Directory? outputDirectory;

  Future<AiPreparedImage> prepare(File source) async {
    final session = VaultSession.active;
    final generation = session?.generation;
    session?.requireUnlocked();
    if (!await source.exists()) {
      throw const AiOcrImagePreparationException('图片文件不存在');
    }
    // Crypto/file I/O stays on the caller isolate. Only pixels/options cross.
    final sourceBytes = await SecurityFiles.readBytes(source);
    return _prepare(sourceBytes, session, generation, source);
  }

  /// Clipboard pixels stay in memory until a recognition request needs a file.
  Future<AiPreparedImage> prepareClipboardImage(Uint8List bytes) {
    final session = VaultSession.active;
    session?.requireUnlocked();
    return _prepare(bytes, session, session?.generation, null);
  }

  Future<AiPreparedImage> _prepare(Uint8List sourceBytes, VaultSession? session,
      int? generation, File? source) async {
    final result = await _prepareImageBytes(
      sourceBytes: sourceBytes,
      forceJpeg: source == null,
      maxLongEdge: maxLongEdge,
      maxBytes: maxBytes,
      targetLongEdges: targetLongEdges,
      jpegQualities: jpegQualities,
    );
    if (!identical(session, VaultSession.active) ||
        generation != session?.generation) {
      throw StateError('资料会话已变更，取消图片准备');
    }
    session?.requireUnlocked();
    if (result == null) {
      return AiPreparedImage(file: source!, isTemporary: false);
    }
    final directory = outputDirectory ?? Directory.systemTemp;
    final output = File(
      '${directory.path}${Platform.pathSeparator}'
      'qrscan_ai_ocr_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    await SecurityFiles.writeBytes(output, result);
    return AiPreparedImage(file: output, isTemporary: true);
  }
}

// Top-level closure captures no preparer, File or VaultSession.
Future<Uint8List?> _prepareImageBytes({
  required Uint8List sourceBytes,
  required bool forceJpeg,
  required int maxLongEdge,
  required int maxBytes,
  required List<int> targetLongEdges,
  required List<int> jpegQualities,
}) =>
    Isolate.run(() => _prepareImageSync(
          sourceBytes: sourceBytes,
          forceJpeg: forceJpeg,
          maxLongEdge: maxLongEdge,
          maxBytes: maxBytes,
          targetLongEdges: targetLongEdges,
          jpegQualities: jpegQualities,
        ));

Uint8List? _prepareImageSync({
  required Uint8List sourceBytes,
  required bool forceJpeg,
  required int maxLongEdge,
  required int maxBytes,
  required List<int> targetLongEdges,
  required List<int> jpegQualities,
}) {
  if (!forceJpeg && sourceBytes.length <= maxBytes) {
    final decoder = img.findDecoderForData(sourceBytes);
    final info = decoder?.startDecode(sourceBytes);
    if (info == null) {
      throw const AiOcrImagePreparationException('图片格式无法读取');
    }
    final longEdge = info.width > info.height ? info.width : info.height;
    if (longEdge <= maxLongEdge) return null;
  }
  final decoded = img.decodeImage(sourceBytes);
  if (decoded == null) {
    throw const AiOcrImagePreparationException('图片格式无法读取');
  }
  final oriented = img.bakeOrientation(decoded);
  final originalLongEdge =
      oriented.width > oriented.height ? oriented.width : oriented.height;
  if (!forceJpeg &&
      originalLongEdge <= maxLongEdge &&
      sourceBytes.length <= maxBytes) {
    return null;
  }

  List<int>? selectedBytes;
  for (final requestedEdge in targetLongEdges) {
    final targetEdge =
        requestedEdge < originalLongEdge ? requestedEdge : originalLongEdge;
    final resized = targetEdge < originalLongEdge
        ? (oriented.width >= oriented.height
            ? img.copyResize(
                oriented,
                width: targetEdge,
                interpolation: img.Interpolation.cubic,
              )
            : img.copyResize(
                oriented,
                height: targetEdge,
                interpolation: img.Interpolation.cubic,
              ))
        : oriented;
    for (final quality in jpegQualities) {
      final encoded = img.encodeJpg(resized, quality: quality);
      selectedBytes = encoded;
      if (encoded.length <= maxBytes) {
        break;
      }
    }
    if (selectedBytes != null && selectedBytes.length <= maxBytes) {
      break;
    }
  }

  if (selectedBytes == null) {
    throw const AiOcrImagePreparationException('图片压缩失败');
  }
  return Uint8List.fromList(selectedBytes);
}
