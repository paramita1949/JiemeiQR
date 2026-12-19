import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';

class MemoryDesktopStore implements DesktopPreferenceStore {
  final documents = <String, String>{};
  bool failWrite = false;
  @override
  Future<String?> read(String name) async => documents[name];
  @override
  Future<void> write(String name, String json) async {
    if (failWrite) throw const FileSystemException('permission denied');
    documents[name] = json;
  }
}

void main() {
  test('new native store defaults to C and does not import HTML layouts',
      () async {
    final workspace = await DesktopWorkspace.load(store: MemoryDesktopStore());
    expect(workspace.preset, DesktopPreset.c);
    expect(workspace.widgets.any((x) => x.type == 'order-workbench'), isTrue);
    expect(workspace.editing, isFalse);
    workspace.dispose();
  });
  test('layout add/remove/reorder/resize save and reload', () async {
    final store = MemoryDesktopStore();
    final workspace = await DesktopWorkspace.load(store: store);
    workspace.beginEdit();
    workspace.add('inventory', before: 'order-workbench');
    workspace.move('inventory', before: 'summary');
    workspace.resize('inventory', 6);
    workspace.remove('month-total');
    workspace.setPeriod('flow-trend', 'month');
    expect(workspace.dirty, isTrue);
    await workspace.save();
    expect(workspace.editing, isFalse);
    final restored = await DesktopWorkspace.load(store: store);
    expect(restored.widgets.first.type, 'inventory');
    expect(restored.widgets.first.span, 6);
    expect(restored.widgets.any((x) => x.type == 'month-total'), isFalse);
    expect(restored.widgets.last.period, 'month');
    restored.dispose();
    workspace.dispose();
  });
  test('cancel and reset confirmation preserve business-independent layout',
      () async {
    final workspace = await DesktopWorkspace.load(store: MemoryDesktopStore());
    final original = workspace.widgets.map((x) => x.type).toList();
    workspace.beginEdit();
    workspace.remove('inventory');
    workspace.cancel();
    expect(workspace.widgets.map((x) => x.type), original);
    workspace.beginEdit();
    workspace.remove('inventory');
    await workspace.save();
    await workspace.reset(confirmed: false);
    expect(workspace.widgets.any((x) => x.type == 'inventory'), isFalse);
    await workspace.reset(confirmed: true);
    expect(workspace.widgets.map((x) => x.type), original);
    workspace.dispose();
  });
  test('A and C preserve independent customized layouts', () async {
    final workspace = await DesktopWorkspace.load(store: MemoryDesktopStore());
    workspace.beginEdit();
    workspace.remove('inventory');
    await workspace.save();
    await workspace.choosePreset(DesktopPreset.a);
    expect(workspace.widgets.any((x) => x.type == 'inventory'), isTrue);
    expect(workspace.widgets.any((x) => x.type == 'shortcuts'), isTrue);
    await workspace.choosePreset(DesktopPreset.c);
    expect(workspace.widgets.any((x) => x.type == 'inventory'), isFalse);
    workspace.dispose();
  });
  test('unknown widget and known extra settings survive parse resize save',
      () async {
    final store = MemoryDesktopStore();
    store.documents['workspace'] = jsonEncode({
      'schemaVersion': 1,
      'preset': 'c',
      'layouts': {
        'c': [
          {
            'id': 'future',
            'type': 'future-chart',
            'span': 6,
            'settings': {
              'payload': [
                1,
                {'opaque': 'value'}
              ]
            },
            'futureFlag': true
          },
          {
            'id': 'orders',
            'type': 'order-trend',
            'span': 4,
            'settings': {'color': 'custom'}
          },
        ]
      }
    });
    final workspace = await DesktopWorkspace.load(store: store);
    expect(workspace.widgets.first.known, isFalse);
    workspace.beginEdit();
    workspace.resize('future', 8);
    await workspace.save();
    final restored = await DesktopWorkspace.load(store: store);
    expect(restored.widgets.first.toJson()['settings'], {
      'payload': [
        1,
        {'opaque': 'value'}
      ]
    });
    expect(restored.widgets.first.toJson()['futureFlag'], isTrue);
    expect(restored.widgets.last.toJson()['settings'], {'color': 'custom'});
    expect(restored.widgets.first.span, 8);
    workspace.dispose();
    restored.dispose();
  });
  test('invalid config falls back and future schema cannot be overwritten',
      () async {
    final store = MemoryDesktopStore();
    store.documents['workspace'] = '{';
    final invalid = await DesktopWorkspace.load(store: store);
    expect(invalid.warning, isNotNull);
    expect(invalid.preset, DesktopPreset.c);
    invalid.dispose();
    store.documents['workspace'] = '{"schemaVersion":99}';
    final future = await DesktopWorkspace.load(store: store);
    expect(future.locked, isTrue);
    future.beginEdit();
    expect(future.editing, isFalse);
    await future.choosePreset(DesktopPreset.a);
    expect(store.documents['workspace'], '{"schemaVersion":99}');
    await future.reset(confirmed: true);
    expect(future.locked, isFalse);
    future.dispose();
  });
  test('save failure keeps draft and saved bytes, with no false success',
      () async {
    final store = MemoryDesktopStore();
    final workspace = await DesktopWorkspace.load(store: store);
    workspace.beginEdit();
    workspace.remove('inventory');
    store.failWrite = true;
    await expectLater(workspace.save(), throwsA(isA<FileSystemException>()));
    expect(workspace.editing, isTrue);
    expect(workspace.dirty, isTrue);
    expect(workspace.saving, isFalse);
    expect(store.documents, isEmpty);
    store.failWrite = false;
    await workspace.save();
    expect(workspace.editing, isFalse);
    workspace.dispose();
  });
  test('theme is a persistent notifier independent from unsaved layout',
      () async {
    final store = MemoryDesktopStore();
    final preferences = await DesktopPreferences.load(store: store);
    var notices = 0;
    preferences.addListener(() => notices++);
    final workspace = await DesktopWorkspace.load(store: store);
    workspace.beginEdit();
    workspace.remove('inventory');
    await preferences.setAppearance(
        choice: DesktopThemeChoice.dark, density: DesktopDensity.comfortable);
    workspace.cancel();
    final restored = await DesktopPreferences.load(store: store);
    expect(restored.themeMode, ThemeMode.dark);
    expect(restored.density, DesktopDensity.comfortable);
    expect(restored.darkTheme.brightness, Brightness.dark);
    expect(notices, greaterThan(0));
    expect(store.documents.containsKey('workspace'), isFalse);
    await preferences.setAppearance(choice: DesktopThemeChoice.system);
    expect(preferences.themeMode, ThemeMode.system);
    await preferences.setAppearance(choice: DesktopThemeChoice.jade);
    final jade = preferences.theme.colorScheme.primary;
    await preferences.setAppearance(choice: DesktopThemeChoice.blue);
    expect(preferences.theme.colorScheme.primary, isNot(jade));
    preferences.dispose();
    restored.dispose();
    workspace.dispose();
  });
  test('appearance save failure does not change active theme', () async {
    final store = MemoryDesktopStore()..failWrite = true;
    final preferences = await DesktopPreferences.load(store: store);
    await expectLater(
        preferences.setAppearance(choice: DesktopThemeChoice.dark),
        throwsA(isA<FileSystemException>()));
    expect(preferences.choice, DesktopThemeChoice.blue);
    expect(preferences.saving, isFalse);
    preferences.dispose();
  });
  test('file store persists UTF-8 JSON in injected app-specific documents',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('jiemei-desktop-test-');
    try {
      final store =
          FileDesktopPreferenceStore(directory: () async => directory);
      await store.write('workspace', '{"note":"中文"}');
      await store.write('workspace', '{"note":"更新"}');
      expect(await store.read('workspace'), '{"note":"更新"}');
      expect(await File('${directory.path}/desktop/workspace.json').exists(),
          isTrue);
      expect(
          await File('${directory.path}/desktop/workspace.json.bak').exists(),
          isFalse);
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
