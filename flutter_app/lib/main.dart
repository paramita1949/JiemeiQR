import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:qrscan_flutter/features/desktop/desktop_shell.dart';
import 'package:qrscan_flutter/shared/platform/platform_capabilities.dart';
import 'package:qrscan_flutter/data/app_database.dart';
import 'package:qrscan_flutter/features/home/home_screen.dart';
import 'package:qrscan_flutter/shared/theme/app_theme.dart';

Future<void> main() async {
  if (isWindowsDesktop) {
    WidgetsFlutterBinding.ensureInitialized();
    final preferences = await DesktopPreferences.load();
    runApp(QrScanApp(desktopPreferences: preferences));
  } else {
    runApp(const QrScanApp());
  }
}

class QrScanApp extends StatefulWidget {
  const QrScanApp({
    super.key,
    this.database,
    this.desktopPreferences,
  });

  final AppDatabase? database;
  final DesktopPreferences? desktopPreferences;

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
    _desktopPreferences = widget.desktopPreferences ??
        (isWindowsDesktop ? DesktopPreferences() : null);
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
      title: '洁美',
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
      home: isWindowsDesktop
          ? DesktopShell(
              database: _database,
              preferences: preferences,
              refreshToken: _databaseVersion,
              onPrepareImport: _prepareImport,
              onImportCompleted: _importCompleted,
            )
          : HomeScreen(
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
