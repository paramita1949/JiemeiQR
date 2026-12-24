// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:qrscan_windows/features/desktop/desktop_supplement_labels.dart';
import 'desktop_preferences_test.dart' show MemoryDesktopStore;
import 'desktop_ui_capture.dart';

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets(
      'order-style left preview right settings with no explanatory copy',
      (t) async {
    await t.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => showDesktopSupplementLabels(c,
                        productCode: '72067',
                        actualBatch: 'FCHBLEZ',
                        dateBatch: '2029.9.7',
                        services: DesktopLabelServices(
                            layoutStore: MemoryDesktopStore(),
                            listPrinters: () async => [
                                  const Printer(
                                      url: 'test',
                                      name: '标签打印机',
                                      isDefault: true)
                                ])),
                    child: const Text('打开')))))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey('supplement-serial')), '0090468812');
    await t.pumpAndSettle();
    final canvas = find.byKey(const ValueKey('supplement-studio-preview'));
    final settings = find.byKey(const ValueKey('supplement-studio-settings'));
    print(
        'STUDIO_PREVIEW_COUNT=${canvas.evaluate().length}; SETTINGS_COUNT=${settings.evaluate().length}');
    expect(canvas, findsOneWidget);
    expect(settings, findsOneWidget);
    final left = t.getRect(canvas), right = t.getRect(settings);
    expect(left.right, lessThan(right.left));
    expect(left.top, closeTo(right.top, 1));
    expect(right.width, lessThanOrEqualTo(400));
    expect(find.textContaining('相同编码'), findsNothing);
    expect(find.text('单张标签编辑'), findsNothing);
    expect(find.text('标签属性'), findsNothing);
    expect(find.byTooltip('标签属性'), findsOneWidget);
    expect(find.byTooltip('编辑标签'), findsOneWidget);
    expect(t.takeException(), isNull);
    print('LEFT_PREVIEW_RIGHT_SETTINGS=true; NO_ENGINEERING_COPY=true');
    await captureDesktopUi(t, 'supplement-studio-wide');
  });
  for (final size in [
    const Size(800, 600),
    const Size(1024, 768),
    const Size(1366, 768),
    const Size(1920, 768)
  ]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets(
          'studio reflow ${size.width} scale $scale preserves input and mode',
          (t) async {
        await t.binding.setSurfaceSize(size);
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: Builder(
                    builder: (c) => TextButton(
                        onPressed: () => showDesktopSupplementLabels(c,
                            productCode: '72067',
                            actualBatch: 'FCHBLEZ',
                            dateBatch: '2029.9.7',
                            services: DesktopLabelServices(
                                layoutStore: MemoryDesktopStore(),
                                listPrinters: () async => [])),
                        child: const Text('打开')))))));
        await t.tap(find.text('打开'));
        await t.pumpAndSettle();
        final input = find.byKey(const ValueKey('supplement-serial'));
        await t.ensureVisible(input);
        await t.enterText(input, '0090468812');
        await t.pumpAndSettle();
        final canvas = find.byKey(const ValueKey('supplement-studio-preview'));
        final settings =
            find.byKey(const ValueKey('supplement-studio-settings'));
        final panel = t.getRect(find.byKey(const ValueKey('supplement-panel')));
        final left = t.getRect(canvas), right = t.getRect(settings);
        final wide = panel.width - 40 >= 900 * scale;
        if (wide) {
          expect(left.right, lessThan(right.left));
          expect(left.top, closeTo(right.top, 1));
        } else {
          expect(left.bottom, lessThan(right.top));
        }
        expect(right.width, lessThanOrEqualTo(400));
        final action =
            t.getRect(find.byKey(const ValueKey('supplement-print')));
        expect(action.bottom, lessThanOrEqualTo(panel.bottom));
        expect(action.top, greaterThanOrEqualTo(panel.top));
        await t.ensureVisible(find.byTooltip('编辑标签'));
        await t.tap(find.byTooltip('编辑标签'));
        await t.pumpAndSettle();
        await t.binding.setSurfaceSize(const Size(900, 650));
        await t.pumpAndSettle();
        expect(t.widget<TextField>(input).controller!.text, '0090468812');
        expect(
            t
                .widget<DesktopSupplementLabelPreview>(
                    find.byType(DesktopSupplementLabelPreview))
                .singleLabel,
            isTrue);
        expect(find.textContaining('相同编码'), findsNothing);
        expect(find.text('单张标签编辑'), findsNothing);
        expect(find.text('恢复默认'), findsNothing);
        expect(t.takeException(), isNull);
        print(
            'STUDIO width=${size.width} scale=$scale wide=$wide settings=${right.width} footerFixed=true statePreserved=true');
        if (size.width == 800 && scale == 1) {
          await captureDesktopUi(t, 'supplement-studio-narrow');
        }
      });
    }
  }
}
