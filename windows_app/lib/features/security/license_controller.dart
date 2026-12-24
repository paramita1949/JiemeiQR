import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'license_public_config.dart' as public_config;
import 'license_heartbeat.dart';

/// Synchronous: DB/export guards must persist high-water before use.
/// Production always uses Windows user-scoped DPAPI, never an injected seam.
abstract interface class LicenseProtectedStore {
  Uint8List? read();
  void write(Uint8List bytes);
}

/// Optional Windows-only local password persistence, encrypted to this user
/// with DPAPI. The password is never written as plaintext.
class WindowsSavedPasswordStore {
  WindowsSavedPasswordStore(this.root);
  final Directory root;
  File get _file => File('${root.path}/security/saved-login.bin');

  Future<String?> read() async {
    if (!Platform.isWindows) throw const LicenseException('license_platform');
    if (!await _file.exists()) return null;
    final protected = await _file.readAsBytes();
    final plain = _dpapi(protected, false);
    try {
      final password = utf8.decode(plain);
      return password.isEmpty ? null : password;
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
  }

  Future<void> write(String? password) async {
    if (!Platform.isWindows) throw const LicenseException('license_platform');
    if (password == null || password.isEmpty) {
      if (await _file.exists()) await _file.delete();
      return;
    }
    final plain = Uint8List.fromList(utf8.encode(password));
    late final Uint8List protected;
    try {
      protected = _dpapi(plain, true);
    } finally {
      plain.fillRange(0, plain.length, 0);
    }
    await _file.parent.create(recursive: true);
    final temporary = File('${_file.path}.writing');
    try {
      await temporary.writeAsBytes(protected, flush: true);
      await temporary.rename(_file.path);
    } finally {
      protected.fillRange(0, protected.length, 0);
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

/// A master key file protected for the current Windows user by DPAPI.
/// The encrypted vault key is loaded only while logging in, never per query.
class WindowsVaultKeyStore {
  WindowsVaultKeyStore(this.root);
  final Directory root;
  File get _file => File('${root.path}/security/vault-key.dpapi');

  Future<Uint8List?> read() async {
    if (!Platform.isWindows) throw const LicenseException('license_platform');
    if (!await _file.exists()) return null;
    final protected = await _file.readAsBytes();
    final key = _dpapi(protected, false);
    if (key.length != 32) {
      key.fillRange(0, key.length, 0);
      throw const LicenseException('vault_key_invalid');
    }
    return key;
  }

  Future<void> write(Uint8List? key) async {
    if (!Platform.isWindows) throw const LicenseException('license_platform');
    if (key == null) {
      if (await _file.exists()) await _file.delete();
      return;
    }
    if (key.length != 32) throw const LicenseException('vault_key_invalid');
    late final Uint8List protected;
    try {
      protected = _dpapi(key, true);
    } finally {
      key.fillRange(0, key.length, 0);
    }
    await _file.parent.create(recursive: true);
    final temporary = File('${_file.path}.writing');
    try {
      await temporary.writeAsBytes(protected, flush: true);
      await temporary.rename(_file.path);
    } finally {
      protected.fillRange(0, protected.length, 0);
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

/// Main owns VaultSession: await requireValid before unlock, requireCachedValid
/// before DB/export. This is not cloud login. State is separate from imports.
/// A privileged patched client/full-system snapshot/offline revoke is not solved.
class LicenseController {
  LicenseController({required Directory root, required NativeCrypto crypto})
      : this._(root, crypto, _productionConfig(), null, null, DateTime.now,
            StopwatchLicenseMonotonicClock(),
            accountScopedSubjects: public_config.approvedLicenseAccounts,
            production: true);

  @visibleForTesting
  LicenseController.forTesting({
    required Directory root,
    required NativeCrypto crypto,
    required String repository,
    required String publicKey,
    LicenseProtectedStore? protectedStore,
    LicenseDownload? download,
    DateTime Function()? now,
    LicenseMonotonicClock? monotonic,
    List<Uri> accelerators = const [],
    Iterable<String> accountScopedSubjects = const [],
    LicenseHeartbeat? heartbeat,
  }) : this._(
            root,
            crypto,
            _Config(repository, publicKey, accelerators),
            protectedStore,
            download,
            now ?? DateTime.now,
            monotonic ?? StopwatchLicenseMonotonicClock(),
            accountScopedSubjects: accountScopedSubjects,
            heartbeat: heartbeat);

  LicenseController._(
    Directory root,
    this._crypto,
    this._config,
    LicenseProtectedStore? store,
    this._download,
    this._now,
    this._ticks, {
    Iterable<String> accountScopedSubjects = const [],
    bool production = false,
    LicenseHeartbeat? heartbeat,
  }) : _heartbeat = heartbeat ??
            (production ? LicenseHeartbeat(crypto: _crypto) : null) {
    _verifier = LicenseVerifier(_crypto, {_config.keyId: _config.key},
        accountScopedSubjects: accountScopedSubjects);
    _directory = Directory('${root.absolute.path}/.license');
    _store = store ?? _DpapiStore(File('${_directory.path}/state.dpapi'));
    _wasInitialized = _directory.existsSync();
    _locked(() {
      _state = _load(create: true);
      _deviceHash = _hash(_state.secret);
      _clock = LicenseClock(highWaterUtc: _state.highWater, monotonic: _ticks);
    });
  }

  /// Configuration shape only; does not probe GitHub or certify a real issuer.
  static bool get productionReady {
    try {
      _productionConfig();
      return true;
    } on LicenseException {
      return false;
    }
  }

  /// Read-only public configuration snapshot; never installs a runtime key.
  @visibleForTesting
  static ({String repository, String publicKey, List<Uri> downloadUris})
      productionConfigurationForTesting(String subject) {
    final config = _productionConfig();
    return (
      repository: config.repository,
      publicKey: '${config.keyId}:${base64Encode(config.key)}',
      downloadUris: List<Uri>.unmodifiable(config.uris(subject)),
    );
  }

  final NativeCrypto _crypto;
  final LicenseHeartbeat? _heartbeat;
  final _Config _config;
  final LicenseDownload? _download;
  final DateTime Function() _now;
  final LicenseMonotonicClock _ticks;
  late final Directory _directory;
  late final LicenseProtectedStore _store;
  late final LicenseVerifier _verifier;
  late final String _deviceHash;
  late LicenseClock _clock;
  late final bool _wasInitialized;
  late _State _state;
  LicenseException? _runtimeFailure;
  bool _disposed = false, _authorizing = false;
  Future<LicenseHeartbeatResult>? _pendingHeartbeat;
  String? _pendingSubject;

  Future<void> Function(String code)? onRevoked;
  bool get isRevoked => _state.denialCode != null;
  String? get blockedReason => _state.denialCode ?? _runtimeFailure?.code;

  /// Public SHA-256 device-secret binding for the issuer; never the secret.
  String get deviceHash => _deviceHash;

  /// First activation/renewal contacts the heartbeat service; local unlocks
  /// must call [requireCachedValid] instead.
  /// online:true requires a fresh trusted response. GitHub is forTesting only.
  Future<void> authorize(String subject, {bool online = false}) async {
    _check(subject);
    if (_authorizing) throw const LicenseException('license_busy');
    _authorizing = true;
    try {
      if (_heartbeat != null) {
        final result = await heartbeatNow(subject);
        if (online && result.isOffline) {
          throw const LicenseException('heartbeat_unavailable');
        }
        requireCachedValid(subject);
        return;
      }
      final refresh = _locked(() {
        _reload(subject);
        _observeAndSave();
        if (!online && _state.license != null) {
          try {
            _verify(subject, _state.license!);
            return false;
          } on LicenseException catch (error) {
            if (error.code != 'expired') rethrow;
          }
        }
        return true;
      });
      if (refresh) {
        final cache = File('${_directory.path}/signed.json');
        final repository = GithubLicenseRepository(
          verifier: _verifier,
          cacheFile: cache,
          downloadUris: _config.uris(subject),
          download: _download,
        );
        await repository.refresh(
            subjectId: subject,
            deviceKeyHash: deviceHash,
            now: _state.highWater,
            minimumRevision: _state.floor);
        _check(subject); // Disposal prevents accepting an in-flight reply.
        _locked(() {
          _reload(subject); // Merge another process's floor before acceptance.
          _observeAndSave();
          if (FileSystemEntity.typeSync(cache.path, followLinks: false) !=
                  FileSystemEntityType.file ||
              cache.lengthSync() > LicenseVerifier.maximumBytes) {
            throw const LicenseException('cache_io');
          }
          final bytes = cache.readAsBytesSync();
          final license =
              _verify(subject, bytes); // Recheck UTC after download.
          _state.subject = subject;
          _state.floor = license.revision;
          _state.license = bytes;
          _save(); // No authorization before durable protected commit.
        });
      }
      _runtimeFailure = null;
    } on FileSystemException {
      throw const LicenseException('license_state_io');
    } finally {
      _authorizing = false;
    }
  }

  Future<void> requireValid(String subject) => authorize(subject);

  /// Begin periodic renewal without adding a network request to app startup.
  void startMonitoring(String subject) {
    _check(subject);
    try {
      requireCachedValid(subject);
    } on LicenseException catch (error) {
      _runtimeFailure = error;
      rethrow;
    }
  }

  Future<LicenseHeartbeatResult> heartbeatNow(String subject) {
    _check(subject);
    if (_heartbeat == null) throw const LicenseException('heartbeat_config');
    final pending = _pendingHeartbeat;
    if (pending != null) {
      if (_pendingSubject != subject) {
        throw const LicenseException('license_busy');
      }
      return pending;
    }
    late final Future<LicenseHeartbeatResult> operation;
    operation = _receiveHeartbeat(subject).whenComplete(() {
      if (identical(_pendingHeartbeat, operation)) {
        _pendingHeartbeat = null;
        _pendingSubject = null;
      }
    });
    _pendingSubject = subject;
    _pendingHeartbeat = operation;
    return operation;
  }

  Future<LicenseHeartbeatResult> _receiveHeartbeat(String subject) async {
    _locked(() =>
        _reload(subject)); // Reconnect before consulting suspect wall time.
    final nonce = _crypto.sodium.randombytes
        .buf(16)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    LicenseHeartbeatReceipt receipt;
    try {
      receipt = await _heartbeat!
          .request(subject: subject, deviceHash: deviceHash, nonce: nonce);
    } on LicenseException catch (error) {
      if (error.code == 'heartbeat_unavailable') {
        return const LicenseHeartbeatResult.offline('heartbeat_unavailable');
      }
      rethrow; // Invalid signatures/replay never repair state or clear denial.
    }
    _check(subject);
    String? notify;
    _locked(() {
      _reload(subject); // Latest receipt/lease floors, after the network await.
      if (receipt.revision < _state.receiptFloor ||
          (receipt.isEnabled &&
              _state.receipt != null &&
              receipt.revision <= _state.receiptFloor) ||
          (receipt.isEnabled &&
              _state.denialReceipt != null &&
              receipt.revision <= _state.denialFloor)) {
        throw const LicenseException('heartbeat_stale_revision');
      }
      if (_storedReceipt(_state)?.nonce == receipt.nonce) {
        throw const LicenseException('heartbeat_nonce');
      }
      final lease = receipt.licenseBytes;
      SignedLicense? verified;
      if (lease != null) {
        verified = _verifier.verify(lease,
            subjectId: subject,
            deviceKeyHash: deviceHash,
            now: receipt.serverTime,
            minimumRevision: _state.floor);
      }
      final copy = _state.encode();
      late _State candidate;
      try {
        candidate = _State.decode(copy);
      } finally {
        copy.fillRange(0, copy.length, 0);
      }
      try {
        candidate.subject = subject;
        candidate.receipt = receipt.bytes;
        candidate.receiptFloor = receipt.revision;
        candidate.highWater = receipt.serverTime;
        candidate.wallAnchor = _now().toUtc();
        if (verified != null) {
          candidate.license = lease;
          candidate.floor = verified.revision;
          candidate.denialCode =
              null; // Retain signed denial HISTORY and floor.
        } else {
          candidate.denialReceipt = receipt.bytes;
          candidate.denialFloor = receipt.revision;
          candidate.denialCode = receipt.deniedCode;
          if (_state.denialCode != candidate.denialCode) {
            notify = candidate.denialCode;
          }
        }
        _write(candidate); // Protected durable commit before callback/grant.
      } on Object {
        candidate.secret.fillRange(0, candidate.secret.length, 0);
        rethrow;
      }
      _state.secret.fillRange(0, _state.secret.length, 0);
      _state = candidate;
      // Fresh nonce-bound trusted time can repair poisoned high-water without
      // resetting either revision floor or deleting signed denial history.
      _clock =
          LicenseClock(highWaterUtc: candidate.highWater, monotonic: _ticks);
      _runtimeFailure = null;
    });
    if (notify != null) await _notify(notify!);
    return LicenseHeartbeatResult.received(receipt);
  }

  Future<void> _notify(String code) async {
    final callback = onRevoked;
    if (callback == null || _disposed) return;
    try {
      await callback(code);
    } on Object {/* protected denial remains */}
  }

  /// No network/no expiry grace. Reopen protected state EVERY call: deletion or
  /// importing business files cannot silently grant a new offline trial.
  void requireCachedValid(String subject) {
    _check(subject);
    _locked(() {
      _reload(subject);
      if (_state.denialCode != null) throw LicenseException(_state.denialCode!);
      if (_runtimeFailure != null) throw _runtimeFailure!;
      _observeAndSave();
      final bytes = _state.license;
      if (bytes == null) {
        throw const LicenseException('license_online_required');
      }
      _verify(subject, bytes);
    });
  }

  SignedLicense _verify(String subject, Uint8List bytes) =>
      _verifier.verify(bytes,
          subjectId: subject,
          deviceKeyHash: deviceHash,
          now: _state.highWater,
          minimumRevision: _state.floor);

  void _check(String subject) {
    if (_disposed) throw const LicenseException('license_disposed');
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$').hasMatch(subject) ||
        subject.contains('\n')) {
      throw const LicenseException('invalid_subject');
    }
    // Other identifiers require signed device-scoped v1; only v2 is restricted
    // to the eleven approved account-scoped subjects by LicenseVerifier.
  }

  void _reload(String subject) {
    final next = _load();
    try {
      if (_hash(next.secret) != deviceHash) {
        throw const LicenseException('device_mismatch');
      }
      if (next.subject != null && next.subject != subject) {
        throw const LicenseException('subject_mismatch');
      }
      if (next.floor < _state.floor ||
          next.receiptFloor < _state.receiptFloor ||
          next.denialFloor < _state.denialFloor ||
          (_heartbeat != null && next.sequence < _state.sequence)) {
        throw const LicenseException('license_state_rollback');
      }
      final freshAnchor = _heartbeat != null &&
          next.receipt != null &&
          next.sequence > _state.sequence &&
          base64Encode(next.receipt!) !=
              (_state.receipt == null ? '' : base64Encode(_state.receipt!));
      if (next.highWater.isBefore(_state.highWater) && !freshAnchor) {
        throw const LicenseException('license_state_rollback');
      }
      if (_state.denialCode != null &&
          next.denialCode == null &&
          (!freshAnchor || next.receiptFloor <= _state.denialFloor)) {
        throw const LicenseException('license_state_rollback');
      }
      if (freshAnchor) {
        _clock = LicenseClock(highWaterUtc: next.highWater, monotonic: _ticks);
      }
    } on LicenseException {
      next.secret.fillRange(0, next.secret.length, 0);
      rethrow;
    }
    final denied =
        next.denialCode != null && next.denialCode != _state.denialCode
            ? next.denialCode
            : null;
    _state.secret.fillRange(0, _state.secret.length, 0);
    _state = next;
    if (denied != null) {
      // Another process may have committed denial. Notify only after this
      // synchronous guard/lock returns; never run caller code under a file lock.
      scheduleMicrotask(() => unawaited(_notify(denied)));
    }
  }

  void _observeAndSave() {
    final receipt = _storedReceipt(_state);
    final now = receipt == null
        ? _now()
        : receipt.serverTime.add(_now().toUtc().difference(_state.wallAnchor!));
    final effective = _clock.observe(now);
    if (_state.highWater.isAfter(effective)) {
      // Import the newer protected observation, then check the REAL wall clock.
      // LicenseClock makes a significant cross-process rollback sticky too.
      _clock.observe(_state.highWater);
      _state.highWater = _clock.observe(now);
    } else {
      _state.highWater = effective;
    }
    _save(); // Persist elapsed high-water even on expired/invalid attempts.
  }

  _State _load({bool create = false}) {
    final bytes = _store.read();
    if (bytes == null) {
      if (!create || (_heartbeat != null && _wasInitialized)) {
        throw const LicenseException('license_state_missing');
      }
      // Existing business data/signed.json NEVER establishes offline entitlement.
      final state = _State(_crypto.sodium.randombytes.buf(32), _now().toUtc());
      try {
        _write(state);
        return state;
      } on Object {
        state.secret.fillRange(0, state.secret.length, 0);
        rethrow;
      }
    }
    try {
      final state = _State.decode(bytes);
      try {
        _validateProtectedHistory(state);
        return state;
      } on Object {
        state.secret.fillRange(0, state.secret.length, 0);
        rethrow;
      }
    } on Object {
      throw const LicenseException('license_state_invalid');
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  void _save() => _write(_state);
  void _write(_State state) {
    if (_heartbeat != null) {
      if (state.sequence >= 0x1fffffffffffff) {
        throw const LicenseException('license_state_io');
      }
      state.sequence++;
    }
    final bytes = state.encode();
    try {
      _store.write(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  LicenseHeartbeatReceipt? _storedReceipt(_State state) {
    if (_heartbeat == null || state.receipt == null) return null;
    return _heartbeat.verifyStored(state.receipt!,
        subject: state.subject!, deviceHash: _hash(state.secret));
  }

  void _validateProtectedHistory(_State state) {
    if (_heartbeat == null) return;
    final receipt = _storedReceipt(state);
    if (receipt == null) {
      if (state.receiptFloor != 0 ||
          state.denialReceipt != null ||
          state.denialCode != null ||
          state.denialFloor != 0 ||
          state.wallAnchor != null) {
        throw const FormatException();
      }
      return;
    }
    if (receipt.revision != state.receiptFloor || state.wallAnchor == null) {
      throw const FormatException();
    }
    if (state.denialReceipt != null) {
      final denied = _heartbeat.verifyStored(state.denialReceipt!,
          subject: state.subject!, deviceHash: _hash(state.secret));
      if (denied.isEnabled ||
          denied.revision != state.denialFloor ||
          state.denialFloor > state.receiptFloor) {
        throw const FormatException();
      }
    } else if (state.denialFloor != 0 || state.denialCode != null) {
      throw const FormatException();
    }
    if (!receipt.isEnabled) {
      if (state.denialReceipt == null ||
          state.denialCode != receipt.deniedCode ||
          state.denialFloor != state.receiptFloor) {
        throw const FormatException();
      }
    } else {
      if (state.denialCode != null ||
          (state.denialReceipt != null &&
              receipt.revision <= state.denialFloor) ||
          state.license == null ||
          base64Encode(state.license!) != base64Encode(receipt.licenseBytes!)) {
        throw const FormatException();
      }
      _verifier.verify(state.license!,
          subjectId: state.subject!,
          deviceKeyHash: _hash(state.secret),
          now: receipt.serverTime,
          minimumRevision: state.floor);
    }
  }

  T _locked<T>(T Function() operation) {
    RandomAccessFile? lock;
    var acquired = false;
    try {
      final type =
          FileSystemEntity.typeSync(_directory.path, followLinks: false);
      if (type != FileSystemEntityType.notFound &&
          type != FileSystemEntityType.directory) {
        throw const LicenseException('license_state_io');
      }
      _directory.createSync(recursive: true);
      final guard = File('${_directory.path}/guard');
      final guardType =
          FileSystemEntity.typeSync(guard.path, followLinks: false);
      if (guardType != FileSystemEntityType.notFound &&
          guardType != FileSystemEntityType.file) {
        throw const LicenseException('license_state_io');
      }
      lock = guard.openSync(mode: FileMode.append);
      lock.lockSync(FileLock.exclusive);
      acquired = true;
      return operation();
    } on FileSystemException {
      throw const LicenseException('license_state_io');
    } finally {
      try {
        if (acquired) lock!.unlockSync();
      } on FileSystemException {
        throw const LicenseException('license_state_io');
      } finally {
        try {
          lock?.closeSync();
        } on FileSystemException {
          throw const LicenseException('license_state_io');
        }
      }
    }
  }

  void dispose() {
    _disposed = true;
    _state.secret.fillRange(0, _state.secret.length, 0);
  }

  static String userMessage(LicenseException error) => switch (error.code) {
        'license_config' => '授权未配置，请联系发行方。',
        'expired' => '授权已到期，请联网续期。',
        'license_disabled' ||
        'license_expired' ||
        'license_unapproved' =>
          '请授权，联系商家。',
        'heartbeat_unavailable' => '无法连接授权服务，请检查网络。',
        'subject_mismatch' => '此授权不属于当前账号。',
        'subject_not_approved' => '此账号未获授权，请使用已批准账号。',
        'device_mismatch' => '设备绑定已变更，请联系发行方重新授权。',
        'clock_rollback' || 'license_state_rollback' => '系统时间或授权状态异常，请联系发行方。',
        'license_state_missing' ||
        'license_online_required' =>
          '请联网获取此设备的有效授权。',
        'download_failed' || 'download_timeout' => '无法获取授权，请检查网络后重试。',
        _ => '授权验证失败，请联系发行方。',
      };
}

_Config _productionConfig() {
  try {
    // Only bundled constants or BUILD-TIME overrides select the trust root.
    // An explicitly empty repository/key override still fails closed.
    const repository = String.fromEnvironment('JIEMEI_LICENSE_REPOSITORY',
        defaultValue: public_config.licenseRepository);
    const publicKey = String.fromEnvironment('JIEMEI_LICENSE_PUBLIC_KEY',
        defaultValue: public_config.licensePublicKey);
    const acceleratorOverride =
        String.fromEnvironment('JIEMEI_LICENSE_ACCELERATORS');
    final accelerators =
        const bool.hasEnvironment('JIEMEI_LICENSE_ACCELERATORS')
            ? (acceleratorOverride.isEmpty
                ? <String>[]
                : acceleratorOverride.split(';'))
            : public_config.licenseAccelerators;
    return _Config(repository, publicKey,
        accelerators.map((value) => Uri.parse(value.toString())).toList());
  } on Exception {
    throw const LicenseException('license_config');
  }
}

class _Config {
  _Config(String repository, String publicKey, List<Uri> accelerators)
      : accelerators = List.unmodifiable(accelerators) {
    try {
      var slug = repository;
      if (repository.contains('://')) {
        final uri = Uri.parse(repository);
        if (!_https(uri) ||
            uri.host != 'github.com' ||
            uri.pathSegments.length != 2 ||
            uri.path != '/${uri.pathSegments.join('/')}') {
          throw const FormatException();
        }
        slug = uri.pathSegments.join('/');
      }
      if (slug.endsWith('.git')) slug = slug.substring(0, slug.length - 4);
      if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$')
              .hasMatch(slug) ||
          const ['.', '..'].contains(slug.split('/').last) ||
          slug.contains('\n')) {
        throw const FormatException();
      }
      this.repository = slug;
      // PUBLIC_KEY is canonical base64, optionally fixed-key-id:base64.
      // Plain base64 uses jiemei-issuer-v1; no license-selected public key.
      final separator = publicKey.lastIndexOf(':');
      keyId = separator < 0
          ? 'jiemei-issuer-v1'
          : publicKey.substring(0, separator);
      final encoded = publicKey.substring(separator + 1);
      key = base64Decode(encoded);
      if (key.length != 32 ||
          base64Encode(key) != encoded ||
          !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$').hasMatch(keyId) ||
          keyId.contains('\n') ||
          accelerators.length > 3 ||
          accelerators.any((u) => !_https(u))) {
        throw const FormatException();
      }
    } on Exception {
      throw const LicenseException('license_config');
    }
  }
  late final String repository, keyId;
  late final Uint8List key;
  final List<Uri> accelerators;
  List<Uri> uris(String subject) {
    final name = _hash(utf8.encode(subject));
    final raw = Uri.parse(
        'https://raw.githubusercontent.com/$repository/main/licenses/$name.json');
    return [
      raw,
      for (final base in accelerators)
        Uri.parse('${base.toString().replaceFirst(RegExp(r'/+$'), '')}/$raw')
    ];
  }
}

bool _https(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    !uri.hasQuery &&
    !uri.hasFragment &&
    uri.port == 443;
String _hash(List<int> bytes) => sha256.convert(bytes).toString();

class _State {
  _State(this.secret, this.highWater);
  final Uint8List secret;
  DateTime highWater;
  String? subject;
  int floor = 0;
  Uint8List? license;
  Uint8List? receipt, denialReceipt;
  int receiptFloor = 0, denialFloor = 0, sequence = 0;
  String? denialCode;
  DateTime? wallAnchor;
  Uint8List encode() => Uint8List.fromList(utf8.encode(jsonEncode({
        'version': 2,
        'secret': base64Encode(secret),
        'subject': subject,
        'floor': floor,
        'high_water': highWater.toUtc().toIso8601String(),
        'license': license == null ? null : base64Encode(license!),
        'receipt': receipt == null ? null : base64Encode(receipt!),
        'receipt_floor': receiptFloor,
        'denial_receipt':
            denialReceipt == null ? null : base64Encode(denialReceipt!),
        'denial_floor': denialFloor,
        'denial_code': denialCode,
        'wall_anchor': wallAnchor?.toUtc().toIso8601String(),
        'sequence': sequence,
      })));
  static _State decode(Uint8List bytes) {
    if (bytes.length > 512 * 1024) throw const FormatException();
    final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final state = _State(base64Decode(body['secret'] as String),
        DateTime.parse(body['high_water'] as String));
    var valid = false;
    try {
      state.subject = body['subject'] as String?;
      state.floor = body['floor'] as int;
      state.license = body['license'] == null
          ? null
          : base64Decode(body['license'] as String);
      final legacy = body['version'] == 1;
      if (!legacy) {
        state.receipt = body['receipt'] == null
            ? null
            : base64Decode(body['receipt'] as String);
        state.denialReceipt = body['denial_receipt'] == null
            ? null
            : base64Decode(body['denial_receipt'] as String);
        state.receiptFloor = body['receipt_floor'] as int;
        state.denialFloor = body['denial_floor'] as int;
        state.sequence = body['sequence'] as int;
        state.denialCode = body['denial_code'] as String?;
        state.wallAnchor = body['wall_anchor'] == null
            ? null
            : DateTime.parse(body['wall_anchor'] as String);
      }
      if (body.length != (legacy ? 6 : 13) ||
          (!legacy && body['version'] != 2) ||
          state.secret.length != 32 ||
          !state.highWater.isUtc ||
          state.highWater.toIso8601String() != body['high_water'] ||
          state.floor < 0 ||
          state.floor > 0x1fffffffffffff ||
          [state.receiptFloor, state.denialFloor, state.sequence]
              .any((v) => v < 0 || v > 0x1fffffffffffff) ||
          (state.denialCode != null &&
              !const {
                'license_disabled',
                'license_expired',
                'license_unapproved'
              }.contains(state.denialCode)) ||
          (state.wallAnchor != null &&
              (!state.wallAnchor!.isUtc ||
                  state.wallAnchor!.toIso8601String() !=
                      body['wall_anchor'])) ||
          [
            state.receipt,
            state.denialReceipt
          ].any((v) => v != null && v.length > LicenseHeartbeat.maximumBytes) ||
          (state.subject == null &&
              (state.floor != 0 ||
                  state.license != null ||
                  state.receipt != null ||
                  state.denialReceipt != null)) ||
          (state.license != null &&
              state.license!.length > LicenseVerifier.maximumBytes)) {
        throw const FormatException();
      }
      valid = true;
      return state;
    } finally {
      if (!valid) state.secret.fillRange(0, state.secret.length, 0);
    }
  }
}

class _DpapiStore implements LicenseProtectedStore {
  _DpapiStore(this.file) {
    if (!Platform.isWindows) throw const LicenseException('license_platform');
  }
  final File file;
  File get anchor => File('${file.path}.anchor');
  @override
  Uint8List? read() {
    final main = _read(file);
    Uint8List? checkpoint;
    try {
      checkpoint = _read(anchor);
    } on Object {
      main?.fillRange(0, main.length, 0);
      rethrow;
    }
    if (main == null) return checkpoint;
    if (checkpoint == null) return main;
    int sequence(Uint8List bytes) {
      final value = _State.decode(bytes);
      try {
        return value.sequence;
      } finally {
        value.secret.fillRange(0, value.secret.length, 0);
      }
    }

    try {
      if (sequence(checkpoint) > sequence(main)) {
        main.fillRange(0, main.length, 0);
        return checkpoint;
      }
      checkpoint.fillRange(0, checkpoint.length, 0);
      return main;
    } on Object {
      main.fillRange(0, main.length, 0);
      checkpoint.fillRange(0, checkpoint.length, 0);
      throw const LicenseException('license_state_invalid');
    }
  }

  Uint8List? _read(File target) {
    final type = FileSystemEntity.typeSync(target.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file || target.lengthSync() > 640 * 1024) {
      throw const LicenseException('license_state_invalid');
    }
    return _dpapi(target.readAsBytesSync(), false);
  }

  @override
  void write(Uint8List bytes) {
    if (bytes.length > 512 * 1024) {
      throw const LicenseException('license_state_io');
    }
    final protected = _dpapi(bytes, true);
    // Checkpoint first: a single state/cache deletion cannot erase a denial or
    // its floors. Interrupted replacement reads the highest complete sequence.
    _atomic(anchor, protected);
    _atomic(file, protected);
  }

  void _atomic(File target, Uint8List protected) {
    final type = FileSystemEntity.typeSync(target.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const LicenseException('license_state_io');
    }
    final temporary = target.parent.createTempSync('.state-');
    try {
      File('${temporary.path}/candidate')
          .writeAsBytesSync(protected, flush: true);
      File('${temporary.path}/candidate').renameSync(target.path);
    } finally {
      temporary.deleteSync(recursive: true);
    }
  }
}

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

typedef _ProtectNative = Int32 Function(Pointer<_Blob>, Pointer<Void>,
    Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _Protect = int Function(Pointer<_Blob>, Pointer<Void>, Pointer<_Blob>,
    Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);

/// HeapAlloc/HeapFree for input; LocalFree for DPAPI output. Flag 1 forbids UI;
/// no machine-wide protection, cloud credentials or ambient issuer secrets.
Uint8List _dpapi(Uint8List bytes, bool protect) {
  try {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final crypt = DynamicLibrary.open('crypt32.dll');
    final heap = kernel.lookupFunction<Pointer<Void> Function(),
        Pointer<Void> Function()>('GetProcessHeap')();
    final allocate = kernel.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Uint32, IntPtr),
        Pointer<Void> Function(Pointer<Void>, int, int)>('HeapAlloc');
    final free = kernel.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Pointer<Void>),
        int Function(Pointer<Void>, int, Pointer<Void>)>('HeapFree');
    final localFree = kernel.lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)>('LocalFree');
    final transform = crypt.lookupFunction<_ProtectNative, _Protect>(
        protect ? 'CryptProtectData' : 'CryptUnprotectData');
    final input = allocate(heap, 8, sizeOf<_Blob>()).cast<_Blob>();
    final output = allocate(heap, 8, sizeOf<_Blob>()).cast<_Blob>();
    final buffer = allocate(heap, 8, bytes.length).cast<Uint8>();
    try {
      if (input == nullptr || output == nullptr || buffer == nullptr) {
        throw const LicenseException('license_state_io');
      }
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      input.ref
        ..size = bytes.length
        ..data = buffer;
      if (transform(input, nullptr, nullptr, nullptr, nullptr, 1, output) ==
              0 ||
          output.ref.data == nullptr ||
          output.ref.size > 640 * 1024) {
        throw const LicenseException('license_state_invalid');
      }
      return Uint8List.fromList(output.ref.data.asTypedList(output.ref.size));
    } finally {
      if (buffer != nullptr) {
        buffer.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
        free(heap, 0, buffer.cast());
      }
      if (output != nullptr) {
        if (output.ref.data != nullptr) {
          if (output.ref.size <= 640 * 1024) {
            output.ref.data
                .asTypedList(output.ref.size)
                .fillRange(0, output.ref.size, 0);
          }
          localFree(output.ref.data.cast());
        }
        free(heap, 0, output.cast());
      }
      if (input != nullptr) free(heap, 0, input.cast());
    }
  } on LicenseException {
    rethrow;
  } on Object {
    throw const LicenseException('license_state_io');
  }
}
