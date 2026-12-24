import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';

/// 从应用打包的原生库初始化共用加密核心。
/// 不默认迁移/解锁资料，不从环境变量获取密钥或发行方私钥。
Future<NativeCrypto> initializeSecurityCrypto() async =>
    NativeCrypto(await SodiumSumoInit.init());
