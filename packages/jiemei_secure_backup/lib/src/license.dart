import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'native_crypto.dart';

/// Stable, non-sensitive error code for the application's authorization UI.
class LicenseException implements Exception {
  const LicenseException(this.code);
  final String code;
  @override
  String toString() => 'LicenseException($code)';
}

class SignedLicense {
  SignedLicense._({
    required this.formatVersion,
    required this.keyId,
    required this.product,
    required this.licenseId,
    required this.subjectId,
    required this.scope,
    required this.deviceKeyHash,
    required this.issuedAt,
    required this.notBefore,
    required this.expiresAt,
    required this.revision,
    required List<String> features,
  }) : features = List.unmodifiable(features);

  final int formatVersion;
  final String keyId;
  final String product;
  final String licenseId;
  final String subjectId;
  final String scope;
  final String? deviceKeyHash;
  final DateTime issuedAt;
  final DateTime notBefore;
  final DateTime expiresAt;
  final int revision;
  final List<String> features;
}

/// No issuer defaults, embedded test key, client signing or automatic trial.
class LicenseVerifier {
  LicenseVerifier(
    this._crypto,
    Map<String, Uint8List> trustedKeys, {
    Iterable<String> accountScopedSubjects = const [],
  }) : _trustedKeys = {
         for (final entry in trustedKeys.entries)
           entry.key: Uint8List.fromList(entry.value),
       },
       _accountScopedSubjects = Set.unmodifiable(accountScopedSubjects) {
    if (_trustedKeys.isEmpty ||
        _trustedKeys.length > 16 ||
        _trustedKeys.entries.any(
          (e) => !_identifier(e.key) || e.value.length != 32,
        )) {
      throw const LicenseException('trust_config');
    }
    if (_accountScopedSubjects.any(
      (subject) => !_approvedAccountSubjects.contains(subject),
    )) {
      throw const LicenseException('account_scope_config');
    }
  }

  // Fixed product policy: a caller cannot turn arbitrary subjects or * into
  // account-scoped authorization. Empty opt-in keeps v1 consumers unchanged.
  static const _approvedAccountSubjects = {
    'jm',
    'jm01',
    'jm02',
    'jm03',
    'jm04',
    'jm05',
    'jm06',
    'jm07',
    'jm08',
    'jm09',
    'jm10',
  };

  static const maximumBytes = 64 * 1024;
  static const _fields = {
    'format_version',
    'key_id',
    'product',
    'license_id',
    'subject_id',
    'device_key_hash',
    'issued_at',
    'not_before',
    'expires_at',
    'revision',
    'features',
  };
  static const _accountFields = {..._fields, 'scope'};
  final NativeCrypto _crypto;
  final Map<String, Uint8List> _trustedKeys;
  final Set<String> _accountScopedSubjects;

  SignedLicense verify(
    Uint8List bytes, {
    required String subjectId,
    required String deviceKeyHash,
    required DateTime now,
    int minimumRevision = 0,
  }) => _verify(
    bytes,
    subjectId: subjectId,
    deviceKeyHash: deviceKeyHash,
    now: now,
    minimumRevision: minimumRevision,
  );

  SignedLicense _verify(
    Uint8List bytes, {
    required String subjectId,
    required String deviceKeyHash,
    required DateTime now,
    required int minimumRevision,
    bool allowExpired = false,
  }) {
    if (bytes.length > maximumBytes) throw const LicenseException('too_large');
    if (minimumRevision < 0) throw const LicenseException('invalid_revision');
    final outer = _object(bytes);
    _schema(outer, const {'payload_b64', 'signature_b64'});
    final payload = _base64(outer['payload_b64']);
    final signature = _base64(outer['signature_b64']);
    if (signature.length != 64) {
      throw const LicenseException('invalid_signature');
    }
    final message = Uint8List.fromList([
      ...utf8.encode('JIEMEI-LICENSE-V1'),
      0,
      ...payload,
    ]);

    // Authenticate original bytes BEFORE parsing payload, without trusting key_id.
    // The small fixed trust set also bounds native verification work.
    final signingIds = <String>{};
    try {
      for (final entry in _trustedKeys.entries) {
        if (_crypto.sodium.crypto.sign.verifyDetached(
          message: message,
          signature: signature,
          publicKey: entry.value,
        )) {
          signingIds.add(entry.key);
        }
      }
    } on Exception {
      throw const LicenseException('crypto_failure');
    }
    if (signingIds.isEmpty) throw const LicenseException('invalid_signature');
    final body = _object(payload);
    final version = body['format_version'];
    final revision = body['revision'];
    if (version is! int || revision is! int) {
      throw const LicenseException('invalid_schema');
    }
    if (version != 1 && version != 2) {
      throw const LicenseException('unsupported_format');
    }
    _schema(body, version == 1 ? _fields : _accountFields);
    if (revision <= 0 || revision > 0x1fffffffffffff) {
      throw const LicenseException('invalid_revision');
    }
    if (revision < minimumRevision) {
      throw const LicenseException('stale_revision');
    }
    final keyId = _text(body['key_id']);
    if (!_trustedKeys.containsKey(keyId)) {
      throw const LicenseException('untrusted_key');
    }
    if (!signingIds.contains(keyId)) {
      throw const LicenseException('invalid_signature');
    }
    final product = _text(body['product']);
    final licenseId = _text(body['license_id']);
    final subject = _text(body['subject_id']);
    final String? device;
    final String scope;
    if (version == 1) {
      scope = 'device';
      device = _text(body['device_key_hash']);
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(device)) {
        throw const LicenseException('invalid_schema');
      }
    } else {
      if (body['scope'] != 'account' || body['device_key_hash'] != null) {
        throw const LicenseException('invalid_scope');
      }
      scope = 'account';
      device = null;
    }
    if (product != 'jiemei-windows') {
      throw const LicenseException('invalid_product');
    }
    if (subject != subjectId) throw const LicenseException('subject_mismatch');
    if (version == 2 && !_accountScopedSubjects.contains(subject)) {
      throw const LicenseException('subject_not_approved');
    }
    if (version == 1 && device != deviceKeyHash) {
      throw const LicenseException('device_mismatch');
    }
    final features = body['features'];
    if (features is! List ||
        features.length > 32 ||
        features.any(
          (f) =>
              f is! String || !RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(f),
        ) ||
        features.toSet().length != features.length) {
      throw const LicenseException('invalid_schema');
    }
    final issued = _date(body['issued_at']);
    final starts = _date(body['not_before']);
    final expires = _date(body['expires_at']);
    final utcNow = now.toUtc();
    if (issued.isAfter(starts) ||
        issued.isAfter(utcNow) ||
        !expires.isAfter(starts) ||
        (version == 1 && expires.isAfter(_threeMonths(starts))) ||
        (version == 2 && expires != _threeMonths(issued))) {
      throw const LicenseException('invalid_date');
    }
    if (utcNow.isBefore(starts)) throw const LicenseException('not_yet_valid');
    if (!allowExpired && !utcNow.isBefore(expires)) {
      throw const LicenseException('expired');
    }
    return SignedLicense._(
      formatVersion: version,
      keyId: keyId,
      product: product,
      licenseId: licenseId,
      subjectId: subject,
      scope: scope,
      deviceKeyHash: device,
      issuedAt: issued,
      notBefore: starts,
      expiresAt: expires,
      revision: revision,
      features: features.cast<String>(),
    );
  }
}

/// Elapsed time within ONE process/session, not a trusted calendar clock.
abstract interface class LicenseMonotonicClock {
  Duration get elapsed;
}

class StopwatchLicenseMonotonicClock implements LicenseMonotonicClock {
  final Stopwatch _stopwatch = Stopwatch()..start();
  @override
  Duration get elapsed => _stopwatch.elapsed;
}

/// Ordinary wall-clock rollback checks. Caller atomically protects/persists the
/// returned high-water UTC AND highest license revision outside business backups.
/// Missing state fails closed; only an issuer-approved recovery may establish it.
/// Five-minute jitter tolerance never extends validity: use observe()'s effective
/// UTC in verify(). Suspect state is sticky for this instance. This does NOT resist
/// a patched client, privileged attacker, full snapshot restore or offline revoke.
class LicenseClock {
  LicenseClock({
    required DateTime? highWaterUtc,
    required LicenseMonotonicClock monotonic,
    Duration rollbackTolerance = const Duration(minutes: 5),
  }) : _highWaterUtc = highWaterUtc?.toUtc(),
       _monotonic = monotonic,
       _tolerance = rollbackTolerance,
       _lastTick = monotonic.elapsed {
    if (rollbackTolerance.isNegative ||
        rollbackTolerance > const Duration(minutes: 5)) {
      throw const LicenseException('clock_config');
    }
  }
  DateTime? _highWaterUtc;
  final LicenseMonotonicClock _monotonic;
  final Duration _tolerance;
  Duration _lastTick;
  bool _suspect = false;
  DateTime? get highWaterUtc => _highWaterUtc;

  DateTime observe(DateTime now) {
    if (_suspect) throw const LicenseException('clock_rollback');
    final highWater = _highWaterUtc;
    if (highWater == null) throw const LicenseException('clock_state_missing');
    final tick = _monotonic.elapsed;
    if (tick.isNegative || tick < _lastTick) {
      _suspect = true;
      throw const LicenseException('clock_rollback');
    }
    final projected = highWater.add(tick - _lastTick);
    final utcNow = now.toUtc();
    if (utcNow.isBefore(projected.subtract(_tolerance))) {
      _suspect = true;
      throw const LicenseException('clock_rollback');
    }
    _lastTick = tick;
    return _highWaterUtc = utcNow.isAfter(projected) ? utcNow : projected;
  }
}

/// Explicit transport seam; downloaded bytes ALWAYS pass the same verifier.
typedef LicenseDownload = Future<Uint8List> Function(Uri uri, Duration timeout);

/// Official GitHub raw HTTPS first, then at most three explicitly approved HTTPS
/// accelerator URLs. No shared PAT, ambient authorization or HTTP Date trust.
/// loadOffline never downloads. refresh failures never overwrite a good cache.
/// A single instance serializes refreshes; callers must serialize across processes
/// and persist minimumRevision in protected state (deleting cache cannot reset it).
class GithubLicenseRepository {
  GithubLicenseRepository({
    required LicenseVerifier verifier,
    required File cacheFile,
    required List<Uri> downloadUris,
    Duration timeout = const Duration(seconds: 10),
    LicenseDownload? download,
  }) : _verifier = verifier,
       _cache = cacheFile,
       _uris = List.unmodifiable(downloadUris),
       _timeout = timeout,
       _download = download ?? _downloadHttps {
    if (_uris.isEmpty ||
        _uris.length > 4 ||
        timeout <= Duration.zero ||
        timeout > const Duration(seconds: 30) ||
        _uris.any(
          (u) =>
              u.scheme != 'https' ||
              u.host.isEmpty ||
              u.userInfo.isNotEmpty ||
              u.hasQuery ||
              u.hasFragment ||
              u.port != 443,
        ) ||
        _uris.first.host != 'raw.githubusercontent.com' ||
        _uris.first.pathSegments.length < 5 ||
        _uris.first.pathSegments[_uris.first.pathSegments.length - 2] !=
            'licenses' ||
        !_uris.first.path.endsWith('.json')) {
      throw const LicenseException('download_config');
    }
  }
  final LicenseVerifier _verifier;
  final File _cache;
  final List<Uri> _uris;
  final Duration _timeout;
  final LicenseDownload _download;
  bool _refreshing = false;

  Future<SignedLicense> loadOffline({
    required String subjectId,
    required String deviceKeyHash,
    required DateTime now,
    int minimumRevision = 0,
  }) async {
    final license = await _cached(
      subjectId: subjectId,
      deviceKeyHash: deviceKeyHash,
      now: now,
      minimumRevision: minimumRevision,
    );
    if (license == null) throw const LicenseException('cache_missing');
    return license;
  }

  Future<SignedLicense> refresh({
    required String subjectId,
    required String deviceKeyHash,
    required DateTime now,
    int minimumRevision = 0,
  }) async {
    if (_refreshing) throw const LicenseException('refresh_in_progress');
    _refreshing = true;
    try {
      // Expiry is ignored ONLY for authenticated cached revision-floor retrieval.
      // An expired license is never returned by loadOffline or accepted as renewal.
      var floor = minimumRevision;
      try {
        final old = await _cached(
          subjectId: subjectId,
          deviceKeyHash: deviceKeyHash,
          now: now,
          minimumRevision: 0,
          allowExpired: true,
        );
        if (old != null && old.revision > floor) floor = old.revision;
      } on LicenseException catch (error) {
        if (error.code == 'cache_io') rethrow;
        // Unusable cache is not authorization or a revision floor. Online repair
        // must still satisfy the caller's protected minimumRevision unchanged.
      }
      LicenseException lastError = const LicenseException('download_failed');
      for (final uri in _uris) {
        Uint8List bytes;
        SignedLicense license;
        try {
          final downloaded = await _download(uri, _timeout).timeout(_timeout);
          if (downloaded.length > LicenseVerifier.maximumBytes) {
            throw const LicenseException('too_large');
          }
          bytes = Uint8List.fromList(downloaded);
          license = _verifier.verify(
            bytes,
            subjectId: subjectId,
            deviceKeyHash: deviceKeyHash,
            now: now,
            minimumRevision: floor,
          );
        } on TimeoutException {
          lastError = const LicenseException('download_timeout');
          continue;
        } on LicenseException catch (error) {
          lastError = error;
          continue;
        } on Exception {
          lastError = const LicenseException('download_failed');
          continue;
        }
        await _replace(bytes);
        return license;
      }
      throw lastError;
    } finally {
      _refreshing = false;
    }
  }

  Future<SignedLicense?> _cached({
    required String subjectId,
    required String deviceKeyHash,
    required DateTime now,
    required int minimumRevision,
    bool allowExpired = false,
  }) async {
    try {
      final type = await FileSystemEntity.type(_cache.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return null;
      if (type != FileSystemEntityType.file) {
        throw const LicenseException('cache_io');
      }
      if (await _cache.length() > LicenseVerifier.maximumBytes) {
        throw const LicenseException('too_large');
      }
      final bytes = await _boundedBytes(_cache.openRead());
      return _verifier._verify(
        bytes,
        subjectId: subjectId,
        deviceKeyHash: deviceKeyHash,
        now: now,
        minimumRevision: minimumRevision,
        allowExpired: allowExpired,
      );
    } on FileSystemException {
      throw const LicenseException('cache_io');
    }
  }

  Future<void> _replace(Uint8List bytes) async {
    Directory? temporary;
    try {
      await _cache.parent.create(recursive: true);
      final type = await FileSystemEntity.type(_cache.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.file) {
        throw const LicenseException('cache_io');
      }
      temporary = await _cache.parent.createTemp('.license-');
      final candidate = File('${temporary.path}/candidate.json');
      await candidate.writeAsBytes(bytes, flush: true);
      // Same-filesystem rename; do not delete the old cache before replacement.
      await candidate.rename(_cache.path);
    } on FileSystemException {
      throw const LicenseException('cache_io');
    } finally {
      if (temporary != null) {
        try {
          await temporary.delete(recursive: true);
        } on FileSystemException {
          throw const LicenseException('cache_io');
        }
      }
    }
  }

  static Future<Uint8List> _downloadHttps(Uri uri, Duration timeout) async {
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
        // All redirects refused, including HTTPS ones: configured exact routes only.
        if (response.statusCode >= 300 && response.statusCode < 400) {
          throw const LicenseException('download_redirect');
        }
        if (response.statusCode != HttpStatus.ok) {
          throw const LicenseException('download_failed');
        }
        final encoding = response.headers.value(
          HttpHeaders.contentEncodingHeader,
        );
        if (encoding != null && encoding.toLowerCase() != 'identity') {
          throw const LicenseException('download_encoding');
        }
        if (response.contentLength > LicenseVerifier.maximumBytes) {
          throw const LicenseException('too_large');
        }
        return _boundedBytes(response);
      })().timeout(timeout);
    } on TimeoutException {
      throw const LicenseException('download_timeout');
    } on LicenseException {
      rethrow;
    } on Exception {
      throw const LicenseException('download_failed');
    } finally {
      client.close(force: true);
    }
  }
}

Future<Uint8List> _boundedBytes(Stream<List<int>> stream) async {
  final builder = BytesBuilder();
  await for (final chunk in stream) {
    if (builder.length + chunk.length > LicenseVerifier.maximumBytes) {
      throw const LicenseException('too_large');
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}

void _schema(Map<String, Object?> body, Set<String> fields) {
  if (body.length != fields.length ||
      body.keys.any((k) => !fields.contains(k))) {
    throw const LicenseException('invalid_schema');
  }
}

bool _identifier(String value) =>
    value.isNotEmpty &&
    value.length <= 128 &&
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]*$').hasMatch(value);

String _text(Object? value) {
  if (value is! String || !_identifier(value)) {
    throw const LicenseException('invalid_schema');
  }
  return value;
}

Uint8List _base64(Object? value) {
  if (value is! String) throw const LicenseException('invalid_schema');
  try {
    final decoded = base64Decode(value);
    if (base64Encode(decoded) != value) {
      throw const LicenseException('invalid_base64');
    }
    return decoded;
  } on FormatException {
    throw const LicenseException('invalid_base64');
  }
}

DateTime _date(Object? value) {
  if (value is! String) throw const LicenseException('invalid_schema');
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,6})?Z$',
  ).firstMatch(value);
  if (match == null || match.group(0) != value) {
    throw const LicenseException('invalid_date');
  }
  try {
    final date = DateTime.parse(value);
    final parts = [
      date.year,
      date.month,
      date.day,
      date.hour,
      date.minute,
      date.second,
    ];
    if (!date.isUtc ||
        date.year < 1 ||
        List.generate(
          6,
          (i) => int.parse(match.group(i + 1)!),
        ).asMap().entries.any((e) => e.value != parts[e.key])) {
      throw const LicenseException('invalid_date');
    }
    return date;
  } on FormatException {
    throw const LicenseException('invalid_date');
  }
}

DateTime _threeMonths(DateTime start) {
  final month = start.month + 3;
  final year = start.year + (month - 1) ~/ 12;
  final normalizedMonth = (month - 1) % 12 + 1;
  final lastDay = DateTime.utc(year, normalizedMonth + 1, 0).day;
  return DateTime.utc(
    year,
    normalizedMonth,
    start.day > lastDay ? lastDay : start.day,
    start.hour,
    start.minute,
    start.second,
    start.millisecond,
    start.microsecond,
  );
}

Map<String, Object?> _object(Uint8List bytes) {
  try {
    final reader = _LicenseJson(utf8.decode(bytes));
    final value = reader.read();
    reader.space();
    if (reader.position != reader.text.length) throw const FormatException();
    if (value is! Map<String, Object?>) {
      throw const LicenseException('invalid_schema');
    }
    return value;
  } on FormatException {
    throw const LicenseException('invalid_json');
  }
}

// Small bounded JSON reader. jsonDecode alone silently discards duplicate keys;
// decoded key comparison here also detects escaped aliases such as \u0073ubject.
// Token decoding still uses Dart's strict JSON grammar rather than a new codec.
class _LicenseJson {
  _LicenseJson(this.text);
  final String text;
  int position = 0;
  void space() {
    while (position < text.length &&
        const [9, 10, 13, 32].contains(text.codeUnitAt(position))) {
      position++;
    }
  }

  bool take(String character) {
    space();
    if (position < text.length && text[position] == character) {
      position++;
      return true;
    }
    return false;
  }

  void require(String character) {
    if (!take(character)) throw const FormatException();
  }

  Object? read([int depth = 0]) {
    if (depth > 4) throw const FormatException();
    space();
    if (position >= text.length) throw const FormatException();
    if (take('{')) {
      final object = <String, Object?>{};
      if (take('}')) return object;
      do {
        space();
        final key = string();
        if (object.containsKey(key)) {
          throw const LicenseException('duplicate_field');
        }
        require(':');
        object[key] = read(depth + 1);
        if (object.length > 64) throw const FormatException();
        if (take('}')) return object;
        require(',');
      } while (true);
    }
    if (take('[')) {
      final array = <Object?>[];
      if (take(']')) return array;
      do {
        array.add(read(depth + 1));
        if (array.length > 64) throw const FormatException();
        if (take(']')) return array;
        require(',');
      } while (true);
    }
    if (text[position] == '"') return string();
    final start = position;
    while (position < text.length &&
        !const [
          9,
          10,
          13,
          32,
          44,
          93,
          125,
        ].contains(text.codeUnitAt(position))) {
      position++;
    }
    if (position == start) throw const FormatException();
    return jsonDecode(text.substring(start, position));
  }

  String string() {
    final start = position;
    if (position >= text.length || text[position++] != '"') {
      throw const FormatException();
    }
    while (position < text.length) {
      final character = text[position++];
      if (character == '"') {
        return jsonDecode(text.substring(start, position)) as String;
      }
      if (character == '\\') position++;
    }
    throw const FormatException();
  }
}
