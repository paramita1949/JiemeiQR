import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/shared/theme/app_theme.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'package:path/path.dart' as p;
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'package:qrscan_windows/features/security/security_runtime.dart';
import 'package:qrscan_windows/features/security/security_gate.dart';
import 'package:qrscan_windows/features/security/license_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final updates = WindowsUpdateController(WindowsUpdateService());
  try {
    // Documents migration/path resolution and sodium startup are independent;
    // overlap them so the protected login gate can be mounted sooner.
    final rootRead = appDocumentsDirectory();
    final cryptoInit = initializeSecurityCrypto();
    final root = await rootRead;
    final crypto = await cryptoInit;
    LicenseController? license;
    try {
      license = LicenseController(root: root, crypto: crypto);
    } on LicenseException {/* 正式信任根缺失只显示受限界面，绝不回退试用。 */}
    late final VaultSession session;
    session = VaultSession(
        crypto: crypto,
        root: root,
        databasePath: p.join(root.path, 'jiemei.sqlite'),
        legacyFiles: await managedLegacySecurityFiles());
    VaultSession.active = session;
    await session.load();
    final savedPasswords = WindowsSavedPasswordStore(root);
    final savedVaultKeys = WindowsVaultKeyStore(root);
    runApp(MaterialApp(
        title: '洁美管家',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate
        ],
        home: SecurityGate(
            session: session,
            windows: true,
            loadSavedPassword: savedPasswords.read,
            saveSavedPassword: savedPasswords.write,
            loadVaultKey: savedVaultKeys.read,
            saveVaultKey: (session, remember) async {
              if (!remember) {
                await savedVaultKeys.write(null);
                return;
              }
              if (session == null) {
                await savedVaultKeys.write(null);
                return;
              }
              final key = session.withKey((master) =>
                  master.runUnlockedSync((bytes) => Uint8List.fromList(bytes)));
              await savedVaultKeys.write(key);
            },
            saveLocalRecoveryCode: (local) =>
                File(p.join(root.path, '洁美管家-恢复码.txt'))
                    .writeAsString('本机密码恢复码：$local\r\n', flush: true),
            acquireLicense: (subject) async {
              if (license == null) {
                throw const LicenseException('license_config');
              }
              try {
                // The signed license is read and checked at login only. Its
                // persistent protected file is not revisited per SQL statement.
                await license.authorize(subject);
              } on LicenseException {
                session.error = '授权未通过，请检查账号或稍后重试。';
                rethrow;
              }
              session.error = null;
            },
            builder: (_) => _UnlockedDesktopApp(
                key: ValueKey(session.generation), updates: updates))));
  } catch (_) {
    runApp(MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
            body: Center(child: Text('资料保护初始化失败。请保留资料目录并联系管理员，不会创建空数据库。')))));
  }
  WidgetsBinding.instance.addPostFrameCallback((_) => updates.check());
}

/// 只有登录后才加载加密偏好并创建业务连接。
class _UnlockedDesktopApp extends StatefulWidget {
  const _UnlockedDesktopApp({super.key, required this.updates});
  final WindowsUpdateController updates;
  @override
  State<_UnlockedDesktopApp> createState() => _UnlockedDesktopAppState();
}

class _UnlockedDesktopAppState extends State<_UnlockedDesktopApp> {
  late final Future<DesktopPreferences> _preferences =
      DesktopPreferences.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<DesktopPreferences>(
      future: _preferences,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Scaffold(
              body: Center(child: Text('加密设置读取失败，请重新登录后重试。')));
        }
        if (!snapshot.hasData) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }
        return QrScanApp(
            desktopPreferences: snapshot.data, updates: widget.updates);
      });
}

class QrScanApp extends StatefulWidget {
  const QrScanApp({
    super.key,
    this.database,
    this.desktopPreferences,
    this.updates,
  });

  final AppDatabase? database;
  final DesktopPreferences? desktopPreferences;
  final WindowsUpdateController? updates;

  @override
  State<QrScanApp> createState() => _QrScanAppState();
}

class _QrScanAppState extends State<QrScanApp> {
  late AppDatabase _database;
  int _databaseVersion = 0;
  DesktopPreferences? _desktopPreferences;

  @override
  void initState() {
    super.initState();
    _database = widget.database ?? AppDatabase();
    _desktopPreferences = widget.desktopPreferences ?? DesktopPreferences();
  }

  @override
  void dispose() {
    if (widget.database == null) {
      _database.close();
    }
    if (widget.desktopPreferences == null) _desktopPreferences?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preferences = _desktopPreferences;
    if (preferences != null) {
      return ListenableBuilder(
        listenable: preferences,
        builder: (context, _) => _buildApp(preferences),
      );
    }
    return _buildApp(null);
  }

  Widget _buildApp(DesktopPreferences? preferences) {
    return MaterialApp(
      title: '洁美管家',
      debugShowCheckedModeBanner: false,
      theme: preferences?.theme ?? AppTheme.light(),
      darkTheme: preferences?.darkTheme,
      themeMode: preferences?.themeMode ?? ThemeMode.light,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: DesktopShell(
        updateController: widget.updates,
        database: _database,
        preferences: preferences,
        refreshToken: _databaseVersion,
        onPrepareImport: _prepareImport,
        onImportCompleted: _importCompleted,
      ),
    );
  }

  Future<void> _prepareImport() async {
    if (widget.database != null) {
      return;
    }
    await _database.close();
  }

  Future<void> _importCompleted({bool seedIfEmpty = false}) async {
    if (widget.database != null) {
      return;
    }
    _database = AppDatabase();
    if (!mounted) {
      return;
    }
    setState(() => _databaseVersion += 1);
  }
}
