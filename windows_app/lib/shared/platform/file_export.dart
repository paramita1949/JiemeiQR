import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_windows/shared/platform/platform_capabilities.dart';
import 'package:share_plus/share_plus.dart';

/// Returns false on cancellation. Errors still reach the caller's error UI.
Future<bool> exportAppFile(
  String path, {
  String? fileName,
  String? title,
  String? text,
  String? mimeType,
  Future<String?> Function(String fileName)? savePathPicker,
}) async {
  final name = fileName ?? p.basename(path);
  if (isWindowsDesktop) {
    final selected = savePathPicker != null
        ? await savePathPicker(name)
        : await FilePicker.platform
            .saveFile(dialogTitle: title ?? '保存导出文件', fileName: name);
    if (selected == null || selected.trim().isEmpty) return false;
    if (!p.equals(
        p.normalize(p.absolute(path)), p.normalize(p.absolute(selected)))) {
      await File(path).copy(selected);
    }
    return true;
  }
  final result = await SharePlus.instance.share(ShareParams(
    title: title,
    text: text,
    files: [XFile(path, name: name, mimeType: mimeType)],
    fileNameOverrides: [name],
  ));
  return result.status != ShareResultStatus.dismissed;
}
