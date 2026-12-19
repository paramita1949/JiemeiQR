import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';

class ProbeStore implements DesktopPreferenceStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String name) async => values[name];
  @override
  Future<void> write(String name, String value) async {
    values[name] = value;
  }
}

void main() {
  test('native first-version acceptance same input', () async {
    final store = ProbeStore(),
        w = await DesktopWorkspace.load(store: ProbeStore());
    w.dispose();
    final model = await DesktopWorkspace.load(store: store);
    model.beginEdit();
    var free = false, locked = false, restored = false;
    try {
      final dynamic api = model;
      final config = model.widgets.firstWhere((c) => c.type == 'order-trend');
      final Rect before = api.geometry(config);
      free = api.place(config.id, before.shift(const Offset(8, 8))) as bool;
      api.togglePositionLock(config.id);
      locked = !(api.place(config.id, before) as bool);
      await model.save();
      final dynamic loaded = await DesktopWorkspace.load(store: store);
      final c = loaded.widgets.firstWhere((dynamic c) => c.id == config.id);
      restored = c.positionLocked == true &&
          (loaded.geometry(c) as Rect).top == before.top + 8;
      loaded.dispose();
    } on NoSuchMethodError {
      /* Legacy span-only workspace: this feature is absent. */
    }
    debugPrint('NATIVE_V1 free=$free lock=$locked restored=$restored');
    model.dispose();
    expect([free, locked, restored], [true, true, true]);
  });
}
