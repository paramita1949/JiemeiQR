import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> navigateDesktop(WidgetTester tester, String module) async {
  if (module == 'order-list') module = 'orders';
  final entry = find.byKey(ValueKey('desktop-nav-$module'));
  if (entry.evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('desktop-component-calls')));
    await tester.pumpAndSettle();
  }
  await tester.tap(entry);
  await tester.pumpAndSettle();
  if (module == 'orders' &&
      find
          .byWidgetPredicate(
              (w) => w.runtimeType.toString() == 'DesktopOrderDetail')
          .evaluate()
          .isEmpty) {
    final cards = find.byWidgetPredicate((w) =>
        w is InkWell &&
        w.key is ValueKey<String> &&
        RegExp(r'^desktop-order-\d+$')
            .hasMatch((w.key as ValueKey<String>).value));
    for (var i = 0; i < 10 && cards.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    if (cards.evaluate().isNotEmpty) {
      await tester.ensureVisible(cards.first);
      await tester.tap(cards.first);
      await tester.pumpAndSettle();
    }
  }
}
