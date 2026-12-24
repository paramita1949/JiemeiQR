import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Uncompressed inner archive, used ONLY inside an authenticated JMBK2 envelope.
/// No local account, vault identity, login, recovery, device or license metadata.
class PortableBackup {
  PortableBackup({
    required this.snapshot,
    required this.schemaVersion,
    required this.appVersion,
    this.config,
    this.attachments = const {},
  });

  final Uint8List snapshot;
  final int schemaVersion;
  final String appVersion;
  final String? config;
  final Map<String, Uint8List> attachments;
  static const maximumBytes = 128 * 1024 * 1024;
  static const maximumEntries = 256;
  static const maximumManifestBytes = 64 * 1024;
  static const maximumConfigBytes = 1024 * 1024;
  static const _magic = [74, 77, 80, 79, 82, 84, 49, 0];
  static const snapshotName = 'snapshot.sqlite';
  static const configName = 'config/ai_ocr_config.json';

  static bool isArchive(List<int> bytes) =>
      bytes.length >= _magic.length &&
      List.generate(
        _magic.length,
        (i) => bytes[i] == _magic[i],
      ).every((same) => same);

  static bool isZip(List<int> bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 80 &&
      bytes[1] == 75 &&
      bytes[2] == 3 &&
      bytes[3] == 4;

  static bool isEnvelope(List<int> bytes) =>
      bytes.length >= 5 &&
      bytes[0] == 74 &&
      bytes[1] == 77 &&
      bytes[2] == 66 &&
      bytes[3] == 75 &&
      (bytes[4] == 50 || bytes[4] == 51);

  static bool isBuiltInEnvelope(List<int> bytes) =>
      bytes.length >= 5 &&
      bytes[0] == 74 &&
      bytes[1] == 77 &&
      bytes[2] == 66 &&
      bytes[3] == 75 &&
      bytes[4] == 51;

  static bool isPlainSqlite(List<int> bytes) =>
      bytes.length >= 16 &&
      ascii.decode(bytes.sublist(0, 16), allowInvalid: true) ==
          'SQLite format 3\u0000';

  Uint8List encode() {
    final files = <String, Uint8List>{snapshotName: snapshot};
    if (config != null) {
      files[configName] = Uint8List.fromList(
        utf8.encode(sanitizeConfig(config!)),
      );
    }
    if (attachments.keys.any(
      (name) => !name.startsWith('attachments/') || !_allowedName(name),
    )) {
      _invalid();
    }
    files.addAll(attachments);
    _validateFiles(files);
    _validateMetadata(schemaVersion, appVersion);
    final manifest = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'type': 'jiemei-portable-backup',
          'version': 1,
          'sqliteSchemaVersion': schemaVersion,
          'appVersion': appVersion,
          'entries': [
            for (final e in files.entries)
              {'name': e.key, 'size': e.value.length},
          ],
        }),
      ),
    );
    if (manifest.length > maximumManifestBytes) _invalid();
    final output = BytesBuilder(copy: false)
      ..add(_magic)
      ..add(
        (ByteData(
          4,
        )..setUint32(0, manifest.length, Endian.big)).buffer.asUint8List(),
      )
      ..add(manifest);
    for (final bytes in files.values) {
      output.add(bytes);
    }
    if (output.length > maximumBytes) _invalid();
    return output.takeBytes();
  }

  static PortableBackup decode(Uint8List bytes, {required int maximumSchema}) {
    if (bytes.length < 12 || bytes.length > maximumBytes) _invalid();
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) _invalid();
    }
    final size = ByteData.sublistView(bytes, 8, 12).getUint32(0, Endian.big);
    if (size == 0 || size > maximumManifestBytes || size > bytes.length - 12) {
      _invalid();
    }
    final manifest = jsonDecode(
      utf8.decode(Uint8List.sublistView(bytes, 12, 12 + size)),
    );
    if (manifest is! Map<String, dynamic> ||
        !_exactKeys(manifest, {
          'type',
          'version',
          'sqliteSchemaVersion',
          'appVersion',
          'entries',
        }) ||
        manifest['type'] != 'jiemei-portable-backup' ||
        manifest['version'] != 1 ||
        manifest['sqliteSchemaVersion'] is! int ||
        manifest['appVersion'] is! String) {
      _invalid();
    }
    final schema = manifest['sqliteSchemaVersion'] as int;
    final version = manifest['appVersion'] as String;
    _validateMetadata(schema, version);
    if (schema > maximumSchema) throw const FormatException('备份来自更高版本，请先升级');
    final entries = manifest['entries'];
    if (entries is! List ||
        entries.isEmpty ||
        entries.length > maximumEntries) {
      _invalid();
    }
    var offset = 12 + size;
    final files = <String, Uint8List>{};
    final names = <String>{};
    for (final entry in entries) {
      if (entry is! Map<String, dynamic> ||
          !_exactKeys(entry, {'name', 'size'}) ||
          entry['name'] is! String ||
          entry['size'] is! int) {
        _invalid();
      }
      final name = entry['name'] as String;
      final length = entry['size'] as int;
      if (!_allowedName(name) ||
          !names.add(name.toLowerCase()) ||
          length < 0 ||
          length > bytes.length - offset) {
        _invalid();
      }
      files[name] = Uint8List.sublistView(bytes, offset, offset + length);
      offset += length;
    }
    if (offset != bytes.length) _invalid();
    _validateFiles(files);
    final configBytes = files.remove(configName);
    return PortableBackup(
      snapshot: files.remove(snapshotName)!,
      schemaVersion: schema,
      appVersion: version,
      config: configBytes == null
          ? null
          : sanitizeConfig(utf8.decode(configBytes)),
      attachments: Map.unmodifiable(files),
    );
  }

  static bool _exactKeys(Map<String, dynamic> map, Set<String> keys) =>
      map.length == keys.length && map.keys.every(keys.contains);

  static bool _allowedName(String name) =>
      name == snapshotName ||
      name == configName ||
      RegExp(
        r'^attachments/[A-Za-z0-9][A-Za-z0-9_-]{0,95}\.(png|jpg|jpeg|webp)$',
      ).hasMatch(name);

  static void _validateMetadata(int schema, String version) {
    if (schema < 1 ||
        schema > 100000 ||
        version.isEmpty ||
        version.length > 64 ||
        !RegExp(r'^[0-9A-Za-z.+_-]+$').hasMatch(version)) {
      _invalid();
    }
  }

  static void _validateFiles(Map<String, Uint8List> files) {
    if (files.isEmpty ||
        files.length > maximumEntries ||
        !files.containsKey(snapshotName)) {
      _invalid();
    }
    var total = 0;
    final names = <String>{};
    for (final e in files.entries) {
      if (!_allowedName(e.key) || !names.add(e.key.toLowerCase())) _invalid();
      total += e.value.length;
      if (total > maximumBytes ||
          e.value.isEmpty ||
          (e.key == configName && e.value.length > maximumConfigBytes)) {
        _invalid();
      }
    }
    if (files[snapshotName]!.length < 16 ||
        isPlainSqlite(files[snapshotName]!)) {
      _invalid();
    }
  }

  /// Positive allowlist. Forged account/expiry/license fields never reach local config.
  static String sanitizeConfig(String text) {
    if (utf8.encode(text).length > maximumConfigBytes) _invalid();
    final value = jsonDecode(text);
    if (value is! Map<String, dynamic>) _invalid();
    const strings = {
      'provider',
      'geminiApiKey',
      'geminiModel',
      'tencentSecretId',
      'tencentSecretKey',
      'tencentRegion',
      'aliyunAccessKeyId',
      'aliyunAccessKeySecret',
      'aliyunEndpoint',
      'baiduApiKey',
      'baiduSecretKey',
      'modelscopeToken',
      'modelscopeModel',
      'paddleOcrToken',
      'paddleOcrModel',
      'openRouterApiKey',
      'openRouterModel',
      'ocrPromptPreset',
    };
    const lists = {
      'geminiModelPresets',
      'modelScopeModelPresets',
      'paddleOcrModelPresets',
      'openRouterModelPresets',
    };
    final safe = <String, Object?>{};
    for (final e in value.entries) {
      if (strings.contains(e.key)) {
        if (e.value is! String || (e.value as String).length > 8192) _invalid();
        safe[e.key] = e.value;
      } else if (lists.contains(e.key)) {
        final list = e.value;
        if (list is! List ||
            list.length > 100 ||
            list.any((v) => v is! String || v.length > 512)) {
          _invalid();
        }
        safe[e.key] = list;
      }
    }
    return jsonEncode(safe);
  }

  /// Explicit legacy import only. Central AND local names/sizes are validated
  /// before inflation. Incremental inflation has a hard actual-output budget.
  /// Reject ZIP64, encryption, multi-disk, overlap, traversal and extra entries.
  static Map<String, Uint8List> readLegacyZip(
    Uint8List bytes,
    String databaseName,
  ) {
    if (!RegExp(r'^[A-Za-z0-9_.-]+\.sqlite$').hasMatch(databaseName) ||
        bytes.length < 22 ||
        bytes.length > maximumBytes) {
      _invalid();
    }
    final data = ByteData.sublistView(bytes);
    int u16(int i) => data.getUint16(i, Endian.little);
    int u32(int i) => data.getUint32(i, Endian.little);
    var end = -1;
    for (var i = bytes.length - 22; i >= 0 && i >= bytes.length - 65557; i--) {
      if (u32(i) == 0x06054b50 && i + 22 + u16(i + 20) == bytes.length) {
        end = i;
        break;
      }
    }
    if (end < 0 ||
        u16(end + 4) != 0 ||
        u16(end + 6) != 0 ||
        u16(end + 8) != u16(end + 10)) {
      _invalid();
    }
    final count = u16(end + 10);
    final directorySize = u32(end + 12);
    final directoryOffset = u32(end + 16);
    if (count < 2 || count > 3 || directoryOffset + directorySize != end) {
      _invalid();
    }
    var cursor = directoryOffset;
    var total = 0;
    final result = <String, Uint8List>{};
    final ranges = <(int, int)>[];
    for (var i = 0; i < count; i++) {
      if (cursor + 46 > end || u32(cursor) != 0x02014b50) _invalid();
      final flags = u16(cursor + 8), method = u16(cursor + 10);
      final crc = u32(cursor + 16),
          compressed = u32(cursor + 20),
          size = u32(cursor + 24);
      final nameSize = u16(cursor + 28),
          extraSize = u16(cursor + 30),
          commentSize = u16(cursor + 32);
      final local = u32(cursor + 42);
      if (cursor + 46 + nameSize + extraSize + commentSize > end ||
          flags & ~0x0808 != 0 ||
          (method != 0 && method != 8) ||
          u16(cursor + 34) != 0) {
        _invalid();
      }
      final name = utf8.decode(
        Uint8List.sublistView(bytes, cursor + 46, cursor + 46 + nameSize),
      );
      if (!{
            'manifest.json',
            databaseName,
            'ai_ocr_config.json',
          }.contains(name) ||
          result.containsKey(name) ||
          size == 0 ||
          size > maximumBytes ||
          (name != databaseName && size > maximumConfigBytes) ||
          compressed == 0 ||
          size > compressed * 200) {
        _invalid();
      }
      total += size;
      if (total > maximumBytes ||
          local + 30 > directoryOffset ||
          u32(local) != 0x04034b50 ||
          u16(local + 6) != flags ||
          u16(local + 8) != method) {
        _invalid();
      }
      final localNameSize = u16(local + 26), localExtraSize = u16(local + 28);
      final start = local + 30 + localNameSize + localExtraSize;
      var recordEnd = start + compressed;
      if (flags & 8 == 0) {
        if (u32(local + 14) != crc ||
            u32(local + 18) != compressed ||
            u32(local + 22) != size) {
          _invalid();
        }
      } else {
        // Include the data descriptor in overlap checks; do not trust either
        // header alone about the compressed or actual uncompressed size.
        if (recordEnd + 12 > directoryOffset) _invalid();
        final descriptor = u32(recordEnd) == 0x08074b50
            ? recordEnd + 4
            : recordEnd;
        if (descriptor + 12 > directoryOffset ||
            u32(descriptor) != crc ||
            u32(descriptor + 4) != compressed ||
            u32(descriptor + 8) != size) {
          _invalid();
        }
        recordEnd = descriptor + 12;
      }
      if (start + compressed > directoryOffset ||
          localNameSize != nameSize ||
          utf8.decode(
                Uint8List.sublistView(
                  bytes,
                  local + 30,
                  local + 30 + localNameSize,
                ),
              ) !=
              name ||
          ranges.any((r) => local < r.$2 && recordEnd > r.$1)) {
        _invalid();
      }
      ranges.add((local, recordEnd));
      final input = Uint8List.sublistView(bytes, start, start + compressed);
      final output = _BoundedBytes(size);
      if (method == 0) {
        output.add(input);
      } else {
        final decoder = ZLibDecoder(raw: true).startChunkedConversion(output);
        for (var j = 0; j < input.length; j += 4096) {
          decoder.add(
            Uint8List.sublistView(
              input,
              j,
              j + 4096 < input.length ? j + 4096 : input.length,
            ),
          );
        }
        decoder.close();
      }
      final content = output.takeBytes();
      if (content.length != size || _crc32(content) != crc) _invalid();
      result[name] = content;
      cursor += 46 + nameSize + extraSize + commentSize;
    }
    if (cursor != end ||
        !result.containsKey('manifest.json') ||
        !result.containsKey(databaseName)) {
      _invalid();
    }
    return result;
  }

  static int _crc32(Uint8List bytes) {
    var crc = 0xffffffff;
    for (final byte in bytes) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc >>> 1) ^ ((crc & 1) == 0 ? 0 : 0xedb88320);
      }
    }
    return (crc ^ 0xffffffff) & 0xffffffff;
  }

  static Never _invalid() => throw const FormatException('备份内容、路径或大小无效');
}

class _BoundedBytes implements Sink<List<int>> {
  _BoundedBytes(this.limit);
  final int limit;
  final BytesBuilder _bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> chunk) {
    if (chunk.length > limit - _bytes.length) PortableBackup._invalid();
    _bytes.add(chunk);
  }

  @override
  void close() {}
  Uint8List takeBytes() => _bytes.takeBytes();
}
