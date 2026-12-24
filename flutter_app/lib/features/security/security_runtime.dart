import 'dart:io';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:path/path.dart' as p;
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';
import 'package:sodium_libs/sodium_libs_sumo.dart';
import 'package:sqflite/sqflite.dart' show getDatabasesPath;
import 'mobile_backup_session.dart';

/// Android/Windows运行时复用同一密码库和包格式，设备密钥不互相复制。
/// 迁移由安全会话负责，生产数据库只能由解锁后的安全会话创建。
Future<NativeCrypto> initializeSecurityCrypto() async =>
    NativeCrypto(await SodiumSumoInit.init());

Future<MobileBackupSession> loadDeviceBackupSession() async {
  final root = await appDocumentsDirectory();
  final databasePath = p.join(
    Platform.isAndroid || Platform.isIOS ? await getDatabasesPath() : root.path,
    'jiemei.sqlite',
  );
  final session = MobileBackupSession(
      crypto: await initializeSecurityCrypto(),
      root: root,
      databasePath: databasePath);
  try {
    await session.load();
    return session;
  } catch (_) {
    await session.dispose();
    rethrow;
  }
}
