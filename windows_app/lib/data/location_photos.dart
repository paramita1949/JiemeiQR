import 'dart:convert';

/// 图片内容随批号存储，备份与跨设备导入不依赖原设备文件路径。
List<String> decodeLocationPhotos(String? value) {
  if (value == null || value.isEmpty) return const [];
  try {
    final decoded = jsonDecode(value);
    if (decoded is! List) return const [];
    return decoded.whereType<String>().where((s) => s.isNotEmpty).toList();
  } on FormatException {
    return const [];
  }
}

/// 将多张图片编码成可持久化的有序列表；空列表表示删除全部图片。
String encodeLocationPhotos(List<String> images) => jsonEncode(images);
