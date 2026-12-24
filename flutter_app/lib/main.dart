import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/home/home_screen.dart';
import 'package:qrscan_flutter/shared/theme/app_theme.dart';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';
import 'package:qrscan_flutter/features/security/security_runtime.dart';
import 'package:qrscan_flutter/features/security/security_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final root = await appDocumentsDirectory();
    final crypto = await initializeSecurityCrypto();
    final databasePath = Platform.isAndroid || Platform.isIOS
        ? p.join(await getDatabasesPath(), 'jiemei.sqlite')
        : p.join(root.path, 'jiemei.sqlite');
    final session =
        VaultSession(crypto: crypto, root: root, databasePath: databasePath,
        additionalRoots: [await appSupportDirectory()],
        legacyFiles: await managedLegacySecurityFiles());
    VaultSession.active = session;
    await session.load();
    runApp(MaterialApp(
        title: '洁美',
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
            builder: (_) => QrScanApp(key: ValueKey(session.generation)))));
  } catch (_) {
    runApp(MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
            body: Center(child: Text('资料保护初始化失败。请保留资料并联系管理员，不会创建空数据库。')))));
  }
}

class QrScanApp extends StatefulWidget {
  const QrScanApp({
    super.key,
    this.database,
  });

  final AppDatabase? database;

  @override
  State<QrScanApp> createState() => _QrScanAppState();
}

class _QrScanAppState extends State<QrScanApp> {
  late AppDatabase _database;
  int _databaseVersion = 0;

  @override
  void initState() {
    super.initState();
    _database = widget.database ?? AppDatabase();
  }

  @override
  void dispose() {
    if (widget.database == null) {
      _database.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '洁美',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      themeMode: ThemeMode.light,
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
      home: HomeScreen(
        database: _database,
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
