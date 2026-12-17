import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:qrscan_flutter/shared/platform/app_storage_paths.dart';

/// Injectable storage keeps preferences testable without platform channels.
abstract class DesktopPreferenceStore {
  Future<String?> read(String name);
  Future<void> write(String name, String json);
}

class FileDesktopPreferenceStore implements DesktopPreferenceStore {
  FileDesktopPreferenceStore({Future<Directory> Function()? directory})
      : _directory = directory ?? appDocumentsDirectory;

  final Future<Directory> Function() _directory;

  Future<File> _file(String name) async {
    final root = await _directory();
    final directory = Directory('${root.path}/desktop');
    await directory.create(recursive: true);
    return File('${directory.path}/$name.json');
  }

  @override
  Future<String?> read(String name) async {
    final file = await _file(name);
    if (await file.exists()) return file.readAsString();
    final backup = File('${file.path}.bak');
    return await backup.exists() ? backup.readAsString() : null;
  }

  @override
  Future<void> write(String name, String json) async {
    final file = await _file(name);
    final temporary = File('${file.path}.tmp');
    final backup = File('${file.path}.bak');
    await temporary.writeAsString(json, flush: true);
    // Windows cannot reliably rename over an existing file. Keep recoverable
    // bytes until the new document has been moved into place.
    if (await backup.exists()) await backup.delete();
    final existed = await file.exists();
    if (existed) await file.rename(backup.path);
    try {
      await temporary.rename(file.path);
    } catch (_) {
      if (existed && await backup.exists()) await backup.rename(file.path);
      rethrow;
    }
    // A cleanup failure must not report a successfully persisted write as
    // failed. The current document takes precedence over the backup on read.
    try {
      if (await backup.exists()) await backup.delete();
    } on FileSystemException {
      // A future write will retry cleanup before replacing any current bytes.
    }
  }
}

enum DesktopThemeChoice { blue, jade, dark, system }

enum DesktopDensity { compact, comfortable }

enum DesktopPreset { c, a }

T _enumValue<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.where((value) => value.name == name).firstOrNull ?? fallback;

Map<String, dynamic> _document(String? source) {
  if (source == null) return {};
  final decoded = jsonDecode(source);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('设置必须是 JSON 对象');
  }
  return decoded;
}

/// Parent listens to this notifier when constructing MaterialApp.
class DesktopPreferences extends ChangeNotifier {
  DesktopPreferences({DesktopPreferenceStore? store})
      : store = store ?? FileDesktopPreferenceStore();

  final DesktopPreferenceStore store;
  DesktopThemeChoice _choice = DesktopThemeChoice.blue;
  DesktopDensity _density = DesktopDensity.compact;
  String? loadWarning;
  bool _saving = false;
  bool get saving => _saving;
  DesktopThemeChoice get choice => _choice;
  DesktopDensity get density => _density;

  static Future<DesktopPreferences> load(
      {DesktopPreferenceStore? store}) async {
    final result = DesktopPreferences(store: store);
    try {
      final data = _document(await result.store.read('appearance'));
      result._choice = _enumValue(
          DesktopThemeChoice.values, data['theme'], DesktopThemeChoice.blue);
      result._density = _enumValue(
          DesktopDensity.values, data['density'], DesktopDensity.compact);
    } catch (_) {
      result.loadWarning = '外观设置无法读取，已使用清朗蓝；重新选择后保存。';
    }
    return result;
  }

  ThemeMode get themeMode => switch (_choice) {
        DesktopThemeChoice.dark => ThemeMode.dark,
        DesktopThemeChoice.system => ThemeMode.system,
        _ => ThemeMode.light,
      };

  ThemeData get theme => _theme(Brightness.light);
  ThemeData get darkTheme => _theme(Brightness.dark);

  ThemeData _theme(Brightness brightness) {
    final seed = _choice == DesktopThemeChoice.jade
        ? const Color(0xFF146954)
        : const Color(0xFF245FCE);
    final colors =
        ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surfaceContainerLowest,
      fontFamily: 'Microsoft YaHei UI',
      visualDensity: _density == DesktopDensity.compact
          ? VisualDensity.compact
          : VisualDensity.standard,
      cardTheme: CardThemeData(
        elevation: 0,
        color: colors.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(8),
        ),
      ),
    );
  }

  Future<void> setAppearance({
    DesktopThemeChoice? choice,
    DesktopDensity? density,
  }) async {
    if (_saving) return;
    final nextChoice = choice ?? _choice;
    final nextDensity = density ?? _density;
    _saving = true;
    notifyListeners();
    try {
      await store.write(
          'appearance',
          jsonEncode({
            'schemaVersion': 1,
            'theme': nextChoice.name,
            'density': nextDensity.name,
          }));
      _choice = nextChoice;
      _density = nextDensity;
      loadWarning = null;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }
}

const desktopWidgetTitles = {
  'summary': '库存与订单概览',
  'order-workbench': '订单工作台',
  'inventory': '库存概况',
  'shortcuts': '常用操作',
  'order-trend': '订单趋势',
  'month-total': '月度订单量',
  'flow-trend': '库存流水趋势',
};

class DesktopWidgetConfig {
  const DesktopWidgetConfig({
    required this.id,
    required this.type,
    this.span = 4,
    this.period = 'week',
    this.extra = const {},
  });
  final String id;
  final String type;
  final int span;
  final String period;

  /// Retain opaque settings and future fields without interpreting them.
  final Map<String, dynamic> extra;
  bool get known => desktopWidgetTitles.containsKey(type);

  DesktopWidgetConfig copyWith({int? span, String? period}) =>
      DesktopWidgetConfig(
        id: id,
        type: type,
        span: span ?? this.span,
        period: period ?? this.period,
        extra: extra,
      );

  Map<String, dynamic> toJson() => {
        ...extra,
        'id': id,
        'type': type,
        'span': span,
        'period': period,
      };

  static List<DesktopWidgetConfig> parse(Object? source) {
    if (source is! List) throw const FormatException('组件必须是列表');
    final ids = <String>{};
    final types = <String>{};
    final result = <DesktopWidgetConfig>[];
    for (final entry in source.take(24)) {
      if (entry is! Map || entry['type'] is! String) continue;
      final type = entry['type'] as String;
      if (!RegExp(r'^[a-z][a-z0-9-]{0,63}$').hasMatch(type) ||
          !types.add(type)) {
        continue;
      }
      final rawId = entry['id'];
      final id = rawId is String && rawId.isNotEmpty && !ids.contains(rawId)
          ? rawId
          : '$type-${result.length}';
      ids.add(id);
      var span =
          [4, 6, 8, 12].contains(entry['span']) ? entry['span'] as int : 4;
      if (type == 'summary') span = 12;
      if (type == 'order-workbench' && span < 8) span = 8;
      result.add(DesktopWidgetConfig(
        id: id,
        type: type,
        span: span,
        period: entry['period'] == 'month' ? 'month' : 'week',
        extra: Map.unmodifiable(Map<String, dynamic>.from(entry)
          ..remove('id')
          ..remove('type')
          ..remove('span')
          ..remove('period')),
      ));
    }
    return List.unmodifiable(result);
  }
}

/// Edits are isolated from saved layouts and from appearance preferences.
class DesktopWorkspace extends ChangeNotifier {
  DesktopWorkspace({DesktopPreferenceStore? store})
      : store = store ?? FileDesktopPreferenceStore();
  final DesktopPreferenceStore store;
  DesktopPreset _preset = DesktopPreset.c;
  final Map<DesktopPreset, List<DesktopWidgetConfig>> _layouts = {};
  List<DesktopWidgetConfig>? _draft;
  bool _saving = false;
  bool _locked = false;
  String? warning;
  DesktopPreset get preset => _preset;
  bool get editing => _draft != null;
  bool get saving => _saving;
  bool get locked => _locked;
  List<DesktopWidgetConfig> get widgets =>
      List.unmodifiable(_draft ?? _layouts[_preset] ?? defaults(_preset));
  bool get dirty =>
      editing &&
      jsonEncode(_draft!.map((x) => x.toJson()).toList()) !=
          jsonEncode((_layouts[_preset] ?? defaults(_preset))
              .map((x) => x.toJson())
              .toList());

  static List<DesktopWidgetConfig> defaults(DesktopPreset preset) => [
        const DesktopWidgetConfig(id: 'summary', type: 'summary', span: 12),
        const DesktopWidgetConfig(
            id: 'order-workbench', type: 'order-workbench', span: 8),
        if (preset == DesktopPreset.a)
          const DesktopWidgetConfig(id: 'shortcuts', type: 'shortcuts'),
        const DesktopWidgetConfig(id: 'order-trend', type: 'order-trend'),
        const DesktopWidgetConfig(id: 'month-total', type: 'month-total'),
        DesktopWidgetConfig(
            id: 'flow-trend',
            type: 'flow-trend',
            span: preset == DesktopPreset.c ? 8 : 4),
      ];

  static Future<DesktopWorkspace> load({DesktopPreferenceStore? store}) async {
    final result = DesktopWorkspace(store: store);
    try {
      final data = _document(await result.store.read('workspace'));
      if (data.isEmpty) return result;
      if (data['schemaVersion'] is num && data['schemaVersion'] > 1) {
        result._locked = true;
        result.warning = '布局由较新版本创建；仅显示默认布局。确认恢复默认后才会覆盖。';
        return result;
      }
      if (data['schemaVersion'] != 1 || data['layouts'] is! Map) {
        throw const FormatException('布局格式无法识别');
      }
      result._preset =
          _enumValue(DesktopPreset.values, data['preset'], DesktopPreset.c);
      for (final preset in DesktopPreset.values) {
        final source = (data['layouts'] as Map)[preset.name];
        if (source != null) {
          result._layouts[preset] = DesktopWidgetConfig.parse(source);
        }
      }
    } catch (_) {
      result._layouts.clear();
      result._preset = DesktopPreset.c;
      result.warning = '布局无法读取，已显示 C 默认布局；保存布局会替换损坏设置。';
    }
    return result;
  }

  void beginEdit() {
    if (saving || locked) return;
    _draft = List.of(widgets);
    notifyListeners();
  }

  void cancel() {
    if (saving) return;
    _draft = null;
    notifyListeners();
  }

  void add(String type, {String? before}) {
    if (!editing ||
        saving ||
        !desktopWidgetTitles.containsKey(type) ||
        _draft!.any((x) => x.type == type)) {
      return;
    }
    final index = _draft!.indexWhere((x) => x.id == before);
    _draft!.insert(
        index < 0 ? _draft!.length : index,
        DesktopWidgetConfig(
          id: type,
          type: type,
          span: type == 'summary'
              ? 12
              : type == 'order-workbench'
                  ? 8
                  : 4,
        ));
    notifyListeners();
  }

  void remove(String id) {
    if (!editing || saving) return;
    _draft!.removeWhere((x) => x.id == id);
    notifyListeners();
  }

  /// Place an existing widget before another; null means the end.
  void move(String id, {String? before}) {
    if (!editing || saving || id == before) return;
    final index = _draft!.indexWhere((x) => x.id == id);
    if (index < 0 || (before != null && !_draft!.any((x) => x.id == before))) {
      return;
    }
    final item = _draft!.removeAt(index);
    final target = _draft!.indexWhere((x) => x.id == before);
    _draft!.insert(target < 0 ? _draft!.length : target, item);
    notifyListeners();
  }

  void resize(String id, int span) {
    if (!editing || saving || ![4, 6, 8, 12].contains(span)) return;
    final index = _draft!.indexWhere((x) => x.id == id);
    if (index < 0) return;
    final item = _draft![index];
    if (item.type == 'summary') span = 12;
    if (item.type == 'order-workbench' && span < 8) span = 8;
    _draft![index] = item.copyWith(span: span);
    notifyListeners();
  }

  void setPeriod(String id, String period) {
    if (!editing || saving) return;
    final index = _draft!.indexWhere((x) => x.id == id);
    if (index < 0) return;
    _draft![index] =
        _draft![index].copyWith(period: period == 'month' ? 'month' : 'week');
    notifyListeners();
  }

  Future<void> _persist(Map<DesktopPreset, List<DesktopWidgetConfig>> layouts,
      DesktopPreset preset) async {
    if (saving) throw StateError('布局正在保存');
    _saving = true;
    notifyListeners();
    try {
      await store.write(
          'workspace',
          jsonEncode({
            'schemaVersion': 1,
            'preset': preset.name,
            'layouts': {
              for (final entry in layouts.entries)
                entry.key.name: entry.value.map((x) => x.toJson()).toList()
            },
          }));
      _layouts
        ..clear()
        ..addAll(layouts);
      _preset = preset;
      _draft = null;
      _locked = false;
      warning = null;
    } finally {
      _saving = false;
      notifyListeners();
    }
  }

  Future<void> save() async {
    if (!editing || locked) return;
    await _persist({..._layouts, _preset: List.of(_draft!)}, _preset);
  }

  Future<void> choosePreset(DesktopPreset preset) async {
    if (editing || locked) return;
    await _persist({
      ..._layouts,
      _preset: widgets,
      preset: _layouts[preset] ?? defaults(preset)
    }, preset);
  }

  /// UI must explicitly confirm; resetting never resets theme or database.
  Future<void> reset({required bool confirmed}) async {
    if (!confirmed) return;
    await _persist({..._layouts, _preset: defaults(_preset)}, _preset);
  }
}
