// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/desktop/desktop_canvas_model.dart';

void main() {
  test('overview order workbench is named order detail', () {
    final title = desktopWidgetTitles['order-workbench'];
    print('COMPACT_ORDER_TITLE=$title');
    expect(title, '订单详情');
  });
  test('daily report is a real default overview component', () {
    final types = DesktopWorkspace.defaults(DesktopPreset.c).map((c) => c.type);
    print('COMPACT_DAILY_DEFAULT=${types.contains('daily-report')}');
    expect(desktopWidgetTitles['daily-report'], '出库日报');
    expect(types, contains('daily-report'));
  });
  test('order detail default and minimum are small tiles', () {
    final c = DesktopWorkspace.defaults(DesktopPreset.c)
        .firstWhere((c) => c.type == 'order-workbench');
    final r = c.rect ?? DesktopGeometry.initial(c.type, 0);
    final min = DesktopGeometry.minimum(c.type);
    print(
        'COMPACT_ORDER_SIZE=${r.width}x${r.height};MIN=${min.width}x${min.height}');
    expect(r.width, lessThanOrEqualTo(360));
    expect(r.height, lessThanOrEqualTo(280));
    expect(min.width, lessThanOrEqualTo(240));
  });
  test('native first frame shows maximized without fullscreen', () {
    final runner = File('windows/runner/flutter_window.cpp').readAsStringSync();
    final maximized =
        runner.contains('::ShowWindow(GetHandle(), SW_SHOWMAXIMIZED)');
    print('COMPACT_STARTUP_MAXIMIZED=$maximized');
    expect(maximized, true);
    expect(runner.contains('SW_MAXIMIZE'), false);
  });
}
