import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'license_public_config.dart' as config;

enum LicenseHeartbeatOutcome { enabled, disabled, expired, unapproved, offline }

class LicenseHeartbeatResult {
  LicenseHeartbeatResult.received(LicenseHeartbeatReceipt value)
      : receipt = value,
        outcome = value.outcome,
        failureCode = null;
  const LicenseHeartbeatResult.offline(this.failureCode)
      : outcome = LicenseHeartbeatOutcome.offline,
        receipt = null;
  final LicenseHeartbeatOutcome outcome;
  final LicenseHeartbeatReceipt? receipt;
  final String? failureCode;
  bool get isEnabled => outcome == LicenseHeartbeatOutcome.enabled;
  bool get isOffline => outcome == LicenseHeartbeatOutcome.offline;
}

class LicenseHeartbeatReceipt {
  LicenseHeartbeatReceipt._(
      Map<String, Object?> body, Uint8List raw, Uint8List? license)
      : subject = body['subject_id'] as String,
        deviceHash = body['device_key_hash'] as String,
        nonce = body['nonce'] as String,
        serverTime = _date(body['server_time']),
        revision = body['revision'] as int,
        outcome =
            LicenseHeartbeatOutcome.values.byName(body['status'] as String),
        _raw = Uint8List.fromList(raw),
        _license = license;
  final String subject, deviceHash, nonce;
  final DateTime serverTime;
  final int revision;
  final LicenseHeartbeatOutcome outcome;
  final Uint8List _raw;
  final Uint8List? _license;
  Uint8List get bytes => Uint8List.fromList(_raw);
  Uint8List? get licenseBytes =>
      _license == null ? null : Uint8List.fromList(_license);
  bool get isEnabled => outcome == LicenseHeartbeatOutcome.enabled;
  String? get deniedCode => isEnabled ? null : 'license_${outcome.name}';
}

/// Fixed public Ed25519 trust; transport failures are NEVER signed revocations.
class LicenseHeartbeat {
  LicenseHeartbeat({required NativeCrypto crypto})
      : this._(
            crypto,
            config.licensePublicKey,
            config.licenseHeartbeatHosts.map(Uri.parse).toList(),
            null,
            config.approvedLicenseAccounts);

  @visibleForTesting
  LicenseHeartbeat.forTesting({
    required NativeCrypto crypto,
    required String publicKey,
    required List<Uri> hosts,
    required LicenseDownload download,
    Iterable<String> accountScopedSubjects = config.approvedLicenseAccounts,
  }) : this._(crypto, publicKey, hosts, download, accountScopedSubjects);

  LicenseHeartbeat._(this._crypto, String publicKey, List<Uri> hosts,
      LicenseDownload? download, Iterable<String> subjects)
      : _hosts = List.unmodifiable(hosts),
        _download = download ?? _https {
    final separator = publicKey.indexOf(':');
    _keyId =
        separator < 0 ? 'jiemei-issuer-v1' : publicKey.substring(0, separator);
    try {
      _key = base64Decode(publicKey.substring(separator + 1));
    } on FormatException {
      throw const LicenseException('license_config');
    }
    if (_key.length != 32 ||
        _hosts.isEmpty ||
        _hosts.length > 3 ||
        _hosts.any((u) =>
            u.scheme != 'https' ||
            u.host.isEmpty ||
            u.port != 443 ||
            u.userInfo.isNotEmpty ||
            u.hasQuery ||
            u.hasFragment ||
            (u.path.isNotEmpty && u.path != '/'))) {
      throw const LicenseException('license_config');
    }
    _verifier = LicenseVerifier(_crypto, {_keyId: _key},
        accountScopedSubjects: subjects);
  }

  static const maximumBytes = 128 * 1024;
  final NativeCrypto _crypto;
  final List<Uri> _hosts;
  final LicenseDownload _download;
  late final String _keyId;
  late final Uint8List _key;
  late final LicenseVerifier _verifier;

  Future<LicenseHeartbeatReceipt> request(
      {required String subject,
      required String deviceHash,
      required String nonce}) async {
    if (!_subject(subject) || !_hex(deviceHash, 64) || !_hex(nonce, 32)) {
      throw const LicenseException('heartbeat_request');
    }
    LicenseException? invalid;
    for (final host in _hosts) {
      final uri = host.replace(
          path: '/api/heartbeat/${Uri.encodeComponent(subject)}',
          queryParameters: {'nonce': nonce, 'device': deviceHash});
      Uint8List bytes;
      try {
        bytes = Uint8List.fromList(
            await _download(uri, const Duration(seconds: 10))
                .timeout(const Duration(seconds: 10)));
      } on Exception {
        continue;
      } // HTTP403/503 alone cannot establish revocation.
      try {
        return verify(bytes,
            subject: subject, deviceHash: deviceHash, nonce: nonce);
      } on LicenseException catch (error) {
        invalid = error;
      }
    }
    throw invalid ?? const LicenseException('heartbeat_unavailable');
  }

  LicenseHeartbeatReceipt verify(Uint8List bytes,
          {required String subject,
          required String deviceHash,
          required String nonce}) =>
      _verify(bytes, subject, deviceHash, nonce);

  /// Authentication of protected history is NOT a new network observation.
  LicenseHeartbeatReceipt verifyStored(Uint8List bytes,
          {required String subject, required String deviceHash}) =>
      _verify(bytes, subject, deviceHash, null);

  LicenseHeartbeatReceipt _verify(
      Uint8List bytes, String subject, String device, String? nonce) {
    if (bytes.length > maximumBytes) {
      throw const LicenseException('heartbeat_too_large');
    }
    final envelope = _object(bytes);
    _schema(envelope, const {'payload_b64', 'signature_b64'});
    final payload = _base64(envelope['payload_b64']);
    final signature = _base64(envelope['signature_b64']);
    if (signature.length != 64) {
      throw const LicenseException('heartbeat_invalid_signature');
    }
    final message = Uint8List.fromList(
        [...utf8.encode('JIEMEI-HEARTBEAT-V1'), 0, ...payload]);
    bool verified;
    try {
      verified = _crypto.sodium.crypto.sign.verifyDetached(
          message: message, signature: signature, publicKey: _key);
    } on Exception {
      throw const LicenseException('heartbeat_crypto_failure');
    }
    if (!verified) throw const LicenseException('heartbeat_invalid_signature');
    final body = _object(payload);
    _schema(body, const {
      'format_version',
      'key_id',
      'product',
      'subject_id',
      'device_key_hash',
      'nonce',
      'server_time',
      'revision',
      'status',
      'license'
    });
    if (body['format_version'] != 1 ||
        body['format_version'] is! int ||
        body['key_id'] != _keyId ||
        body['product'] != 'jiemei-windows') {
      throw const LicenseException('heartbeat_invalid_schema');
    }
    if (!_subject(body['subject_id']) || body['subject_id'] != subject) {
      throw const LicenseException('subject_mismatch');
    }
    if (!_hex(body['device_key_hash'], 64) ||
        body['device_key_hash'] != device) {
      throw const LicenseException('device_mismatch');
    }
    if (!_hex(body['nonce'], 32) || (nonce != null && body['nonce'] != nonce)) {
      throw const LicenseException('heartbeat_nonce');
    }
    final revision = body['revision'];
    if (revision is! int || revision < 0 || revision > 0x1fffffffffffff) {
      throw const LicenseException('heartbeat_invalid_revision');
    }
    if (!const {'enabled', 'disabled', 'expired', 'unapproved'}
        .contains(body['status'])) {
      throw const LicenseException('heartbeat_invalid_status');
    }
    final serverTime = _date(body['server_time']);
    Uint8List? license;
    if (body['status'] == 'enabled') {
      final value = body['license'];
      if (value is! Map<String, Object?>) {
        throw const LicenseException('heartbeat_invalid_license');
      }
      license = Uint8List.fromList(utf8.encode(jsonEncode(value)));
      _verifier.verify(license,
          subjectId: subject, deviceKeyHash: device, now: serverTime);
    } else if (body['license'] != null) {
      throw const LicenseException('heartbeat_invalid_license');
    }
    return LicenseHeartbeatReceipt._(body, bytes, license);
  }

  static Future<Uint8List> _https(Uri uri, Duration timeout) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..autoUncompress = false;
    try {
      return await (() async {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      final encoding =
          response.headers.value(HttpHeaders.contentEncodingHeader);
      if (response.statusCode != 200 ||
          response.contentLength > maximumBytes ||
          (encoding != null && encoding.toLowerCase() != 'identity')) {
        throw const LicenseException('heartbeat_unavailable');
      }
      final builder = BytesBuilder();
      await for (final chunk in response) {
        if (builder.length + chunk.length > maximumBytes) {
          throw const LicenseException('heartbeat_too_large');
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
      })().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }
}

bool _subject(Object? value) =>
    value is String &&
    value.length <= 128 &&
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]*$').hasMatch(value) &&
    !value.contains('\n');
bool _hex(Object? value, int length) =>
    value is String &&
    value.length == length &&
    RegExp(r'^[0-9a-f]+$').hasMatch(value);
Uint8List _base64(Object? value) {
  if (value is! String) {
    throw const LicenseException('heartbeat_invalid_schema');
  }
  try {
    final bytes = base64Decode(value);
    if (base64Encode(bytes) != value) throw const FormatException();
    return bytes;
  } on FormatException {
    throw const LicenseException('heartbeat_invalid_schema');
  }
}

void _schema(Map<String, Object?> value, Set<String> fields) {
  if (value.length != fields.length ||
      value.keys.any((k) => !fields.contains(k))) {
    throw const LicenseException('heartbeat_invalid_schema');
  }
}

DateTime _date(Object? value) {
  if (value is! String) throw const LicenseException('heartbeat_invalid_date');
  final m = RegExp(
          r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,6})?Z$')
      .firstMatch(value);
  if (m == null || m.group(0) != value) {
    throw const LicenseException('heartbeat_invalid_date');
  }
  try {
    final date = DateTime.parse(value);
    final fields = [
      date.year,
      date.month,
      date.day,
      date.hour,
      date.minute,
      date.second
    ];
    if (!date.isUtc ||
        date.year < 1 ||
        List.generate(6, (i) => int.parse(m.group(i + 1)!))
            .asMap()
            .entries
            .any((e) => e.value != fields[e.key])) {
      throw const FormatException();
    }
    return date;
  } on FormatException {
    throw const LicenseException('heartbeat_invalid_date');
  }
}

Map<String, Object?> _object(Uint8List bytes) {
  try {
    final reader = _Json(utf8.decode(bytes));
    final value = reader.read();
    reader.space();
    if (reader.position != reader.text.length ||
        value is! Map<String, Object?>) {
      throw const FormatException();
    }
    return value;
  } on FormatException {
    throw const LicenseException('heartbeat_invalid_json');
  }
}

class _Json {
  _Json(this.text);
  final String text;
  int position = 0;
  void space() {
    while (position < text.length &&
        const [9, 10, 13, 32].contains(text.codeUnitAt(position))) {
      position++;
    }
  }

  bool take(String c) {
    space();
    if (position < text.length && text[position] == c) {
      position++;
      return true;
    }
    return false;
  }

  void need(String c) {
    if (!take(c)) throw const FormatException();
  }

  String string() {
    space();
    final start = position;
    if (position >= text.length || text[position++] != '"') {
      throw const FormatException();
    }
    while (position < text.length) {
      final c = text[position++];
      if (c == '"') {
        return jsonDecode(text.substring(start, position)) as String;
      }
      if (c == '\\') position++;
    }
    throw const FormatException();
  }

  Object? read([int depth = 0]) {
    if (depth > 5) throw const FormatException();
    space();
    if (position >= text.length) throw const FormatException();
    if (take('{')) {
      final result = <String, Object?>{};
      if (take('}')) return result;
      do {
        final key = string();
        if (result.containsKey(key)) {
          throw const LicenseException('heartbeat_duplicate_field');
        }
        need(':');
        result[key] = read(depth + 1);
        if (result.length > 64) throw const FormatException();
        if (take('}')) return result;
        need(',');
      } while (true);
    }
    if (take('[')) {
      final result = <Object?>[];
      if (take(']')) return result;
      do {
        result.add(read(depth + 1));
        if (result.length > 64) throw const FormatException();
        if (take(']')) return result;
        need(',');
      } while (true);
    }
    if (text[position] == '"') return string();
    final start = position;
    while (position < text.length &&
        !const [9, 10, 13, 32, 44, 93, 125]
            .contains(text.codeUnitAt(position))) {
      position++;
    }
    if (position == start) throw const FormatException();
    return jsonDecode(text.substring(start, position));
  }
}
