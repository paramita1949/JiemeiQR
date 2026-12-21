import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:qrscan_windows/features/desktop/desktop_shell.dart';
import 'package:qrscan_windows/data/app_database.dart';
import 'package:qrscan_windows/shared/theme/app_theme.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await DesktopPreferences.load();
  final updates = WindowsUpdateController(WindowsUpdateService());
  runApp(QrScanApp(desktopPreferences: preferences, updates: updates));
  WidgetsBinding.instance.addPostFrameCallback((_) => updates.check());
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
