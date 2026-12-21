// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qrscan_windows/data/location_photos.dart';
import 'package:qrscan_windows/shared/widgets/location_photos.dart';

Uint8List photo(int red) {
  final picture = img.Image(width: 100, height: 80);
  img.fill(picture, color: img.ColorRgb8(red, 100, 160));
  return Uint8List.fromList(img.encodePng(picture));
}

void main() {
  setUpAll(() async {
    await (FontLoader('Microsoft YaHei UI')
          ..addFont(File('C:/Windows/Fonts/msyh.ttc')
              .readAsBytes()
              .then(ByteData.sublistView)))
        .load();
  });
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pumpAndSettle();
    }
  }

  test('photo codec preserves order and tolerates empty old data', () {
    expect(decodeLocationPhotos(null), isEmpty);
    expect(decodeLocationPhotos('bad-json'), isEmpty);
    expect(decodeLocationPhotos('{}'), isEmpty);
    expect(decodeLocationPhotos(encodeLocationPhotos(['first', 'second'])),
        ['first', 'second']);
  });
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('multi add view delete and cancel on $platform', (t) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view.physicalSize = platform == TargetPlatform.android
          ? const Size(420, 900)
          : const Size(1000, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final images = <String>[];
      var calls = 0;
      final busy = <bool>[];
      final boundary = GlobalKey();
      await t.pumpWidget(MaterialApp(
          theme: ThemeData(fontFamily: 'Microsoft YaHei UI'),
          home: Scaffold(
              body: RepaintBoundary(
                  key: boundary,
                  child: StatefulBuilder(
                      builder: (context, set) => Padding(
                          padding: const EdgeInsets.all(20),
                          child: LocationPhotos(
                              images: List.of(images),
                              onBusyChanged: busy.add,
                              pickImages: (camera) async {
                                calls++;
                                return calls == 1
                                    ? [photo(50), photo(150)]
                                    : [photo(220)];
                              },
                              onChanged: (next) => set(() {
                                    images
                                      ..clear()
                                      ..addAll(next);
                                  }))))))));
      await t.tap(find.byKey(const ValueKey('location-photos-add')));
      await settle(t);
      expect(images, hasLength(2));
      if (platform == TargetPlatform.android) {
        await t.tap(find.byKey(const ValueKey('location-photos-camera')));
      } else {
        await t.tap(find.byKey(const ValueKey('location-photos-add')));
      }
      await settle(t);
      expect(images, hasLength(3));
      expect(busy, [true, false, true, false]);
      expect(find.byKey(const ValueKey('location-photo-2')), findsOneWidget);
      final output = Platform.environment['LOCATION_EVIDENCE'];
      if (output != null) {
        await t.runAsync(() async {
          final rendered = boundary.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
          final picture = await rendered.toImage();
          final png = await picture.toByteData(format: ui.ImageByteFormat.png);
          final file = File('$output/editor-$platform.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(png!.buffer.asUint8List());
          picture.dispose();
        });
      }
      await t.tap(find.byKey(const ValueKey('location-photo-1')));
      await settle(t);
      expect(find.text('库位图片 2/3'), findsOneWidget);
      await t.tap(find.byTooltip('下一张'));
      await settle(t);
      expect(find.text('库位图片 3/3'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsWidgets);
      await t.tap(find.byType(BackButton));
      await settle(t);
      await t.tap(find.byKey(const ValueKey('location-photo-delete-1')));
      await t.pumpAndSettle();
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(images, hasLength(3));
      await t.tap(find.byKey(const ValueKey('location-photo-delete-1')));
      await t.pumpAndSettle();
      await t.tap(find.text('删除'));
      await t.pumpAndSettle();
      expect(images, hasLength(2));
      print(
          'LOCATION_WIDGET=$platform;ADDED=3;DELETE_CANCEL=3;DELETED=2;VIEWER_NEXT=3/3');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }
  testWidgets('bad selection and cancel keep existing images unchanged',
      (t) async {
    final images = [base64Encode(photo(50))];
    var changeCount = 0;
    var calls = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: LocationPhotos(
                images: images,
                onChanged: (_) => changeCount++,
                pickImages: (_) async {
                  calls++;
                  return calls == 1
                      ? [
                          photo(70),
                          Uint8List.fromList([1, 2, 3])
                        ]
                      : [];
                }))));
    await t.tap(find.byKey(const ValueKey('location-photos-add')));
    await settle(t);
    expect(changeCount, 0);
    expect(images, hasLength(1));
    await t.tap(find.byKey(const ValueKey('location-photos-add')));
    await settle(t);
    expect(changeCount, 0);
    expect(t.takeException(), isNull);
  });
  testWidgets('readonly shows image count and opens all photos', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: LocationPhotos(
                images: [base64Encode(photo(10)), base64Encode(photo(30))]))));
    expect(find.text('库位图片（2）'), findsOneWidget);
    expect(find.byKey(const ValueKey('location-photos-add')), findsNothing);
    await t.tap(find.byKey(const ValueKey('location-photos-view')));
    await settle(t);
    expect(find.text('库位图片 1/2'), findsOneWidget);
    await t.tap(find.byTooltip('下一张'));
    await settle(t);
    expect(find.text('库位图片 2/2'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
