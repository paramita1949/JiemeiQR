import 'package:flutter/services.dart';
import 'package:qrscan_flutter/shared/platform/platform_capabilities.dart';

class BackupImportIntentService {
  const BackupImportIntentService();

  static const MethodChannel _channel = MethodChannel(
    'com.jiemei.hualushui/backup_import',
  );

  Future<String?> consumePendingImportPath() async {
    if (!supportsAndroidChannels) return null;
    final value =
        await _channel.invokeMethod<String>('consumePendingImportPath');
    final path = value?.trim();
    if (path == null || path.isEmpty) {
      return null;
    }
    return path;
  }
}
