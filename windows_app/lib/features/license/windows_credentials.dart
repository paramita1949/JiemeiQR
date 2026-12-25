import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

abstract interface class LicenseCredentialStore {
  String? read();
  void write(String value);
  void delete();
}

/// Keeps per-install license material in the current Windows user's vault.
class WindowsCredentials implements LicenseCredentialStore {
  WindowsCredentials({this.target = 'JiemeiQR/License/Workers'});

  final String target;

  @override
  String? read() {
    final name = target.toNativeUtf16();
    final result = calloc<Pointer<CREDENTIAL>>();
    try {
      if (CredRead(name, CRED_TYPE_GENERIC, 0, result) == FALSE) {
        if (GetLastError() == ERROR_NOT_FOUND) return null;
        throw StateError('无法读取 Windows 凭据库中的授权资料。');
      }
      final credential = result.value.ref;
      if (credential.CredentialBlobSize <= 0 ||
          credential.CredentialBlobSize > 5120) {
        throw const FormatException('授权资料长度无效。');
      }
      return utf8.decode(
        credential.CredentialBlob.asTypedList(credential.CredentialBlobSize),
        allowMalformed: false,
      );
    } finally {
      if (result.value.address != 0) CredFree(result.value);
      free(result);
      free(name);
    }
  }

  @override
  void write(String value) {
    final bytes = Uint8List.fromList(utf8.encode(value));
    if (bytes.isEmpty || bytes.length > 5120) {
      throw const FormatException('授权资料长度无效。');
    }
    final name = target.toNativeUtf16();
    final username = 'JiemeiQR'.toNativeUtf16();
    final blob = calloc<Uint8>(bytes.length);
    final credential = calloc<CREDENTIAL>();
    try {
      blob.asTypedList(bytes.length).setAll(0, bytes);
      credential.ref
        ..Flags = 0
        ..Type = CRED_TYPE_GENERIC
        ..TargetName = name
        ..CredentialBlobSize = bytes.length
        ..CredentialBlob = blob
        ..Persist = CRED_PERSIST_LOCAL_MACHINE
        ..AttributeCount = 0
        ..UserName = username;
      if (CredWrite(credential, 0) == FALSE) {
        throw StateError('无法保存授权资料到 Windows 凭据库。');
      }
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      calloc.free(credential);
      calloc.free(blob);
      free(username);
      free(name);
    }
  }

  @override
  void delete() {
    final name = target.toNativeUtf16();
    try {
      if (CredDelete(name, CRED_TYPE_GENERIC, 0) == FALSE &&
          GetLastError() != ERROR_NOT_FOUND) {
        throw StateError('无法从 Windows 凭据库移除授权资料。');
      }
    } finally {
      free(name);
    }
  }
}
