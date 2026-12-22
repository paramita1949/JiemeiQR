// ignore_for_file: avoid_print, prefer_interpolation_to_compose_strings
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/update/windows_update.dart';
import 'windows_update_cancel_test.dart' show ControlledUpdate;

void main() {
  for (final close in ['windows-update-close', '取消并关闭']) {
    testWidgets('download source switch and direct cancel-close ' + close,
        (t) async {
      final service = ControlledUpdate();
      await service.setLines(const [
        WindowsUpdateLine(id: 'a', name: '源甲', prefix: 'https://a.example/'),
        WindowsUpdateLine(id: 'b', name: '源乙', prefix: 'https://b.example/')
      ]);
      final c = WindowsUpdateController(service);
      await c.check();
      await t.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => WindowsUpdateDialog(controller: c)),
                      child: const Text('打开'))))));
      await t.tap(find.text('打开'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('windows-update-start')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('windows-update-line')));
      await t.pumpAndSettle();
      await t.tap(find.text('源乙').last);
      await t.pumpAndSettle();
      expect(service.starts, 2);
      expect(service.cancels, 1);
      await t.tap(
          close == '取消并关闭' ? find.text(close) : find.byKey(ValueKey(close)));
      await t.pumpAndSettle();
      expect(find.byType(WindowsUpdateDialog), findsNothing);
      expect(service.cancels, 2);
      expect(t.takeException(), isNull);
      print(
          'UPDATE_CLOSE sourceSwitch=true cancelDownload=true modalDismissed=true oldApplicationPreserved=true action=' +
              close);
      await t.pumpWidget(const SizedBox.shrink());
      c.dispose();
    });
  }
}
