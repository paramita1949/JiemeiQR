import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';

/// 成熟原生密码库入口。应用可注入已加载的库，测试使用显式绝对路径。
class NativeCrypto {
  NativeCrypto(this.sodium);
  final SodiumSumo sodium;

  /// 生产不读取测试环境变量，不回退自制算法。
  static Future<NativeCrypto> open({String? libraryPath}) async {
    final name = Platform.isWindows
        ? 'libsodium.dll'
        : Platform.isMacOS
        ? 'libsodium.dylib'
        : 'libsodium.so';
    final path =
        libraryPath ?? p.join(p.dirname(Platform.resolvedExecutable), name);
    if (!p.isAbsolute(path)) throw ArgumentError('原生密码库必须使用绝对路径');
    return NativeCrypto(
      await SodiumSumoInit.init(() => DynamicLibrary.open(path)),
    );
  }

  /// 256位随机主密钥驻留库管理的受保护原生内存。
  SecureKey newKey() => sodium.secureRandom(32);

  /// 生成128位恢复码，排版空格不作为密钥一部分。
  String recoveryCode() => sodium.randombytes
      .buf(16)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join()
      .toUpperCase();

  /// 高熵恢复码域隔离派生；不能用于人工低熵口令。
  SecureKey recoveryKey(String code, {required String purpose}) {
    final normalized = code.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    if (!RegExp(r'^[0-9A-F]{32}$').hasMatch(normalized)) {
      throw const FormatException('恢复码格式无效');
    }
    final bytes = Uint8List.fromList(utf8.encode('$purpose\u0000$normalized'));
    final hash = sodium.crypto.genericHash(message: bytes, outLen: 32);
    try {
      return sodium.secureCopy(hash);
    } finally {
      hash.fillRange(0, hash.length, 0);
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// Argon2id固定交互级参数，外部元数据不能提高资源成本。
  SecureKey passwordKey(String password, Uint8List salt) {
    final bytes = Uint8List.fromList(utf8.encode(password));
    if (bytes.length < 8 || bytes.length > 1024) {
      bytes.fillRange(0, bytes.length, 0);
      throw const FormatException('密码须为8至1024字节');
    }
    try {
      return sodium.crypto.pwhash(
        outLen: 32,
        password: Int8List.view(bytes.buffer),
        salt: salt,
        opsLimit: 2,
        memLimit: 64 * 1024 * 1024,
        alg: CryptoPwhashAlgorithm.argon2id13,
      );
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }
}
