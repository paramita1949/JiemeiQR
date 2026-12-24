import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

/// Android/Windows运行时复用同一密码库和包格式，设备密钥不互相复制。
/// 迁移由安全会话负责，生产数据库只能由解锁后的安全会话创建。
Future<NativeCrypto> initializeSecurityCrypto() async =>
    NativeCrypto(await SodiumSumoInit.init());
