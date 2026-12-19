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
}
