import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/features/license/workers_license_client.dart';
import 'package:qrscan_windows/features/license/workers_license_gate.dart';

class _Client extends Fake implements WorkersLicenseClient {
  _Client(this.restoreError);

  final String restoreError;
  String? submitted;

  @override
  Future<WorkersLicenseState> loadAndRefresh() async =>
      throw WorkersLicenseException(restoreError);

  @override
  Future<WorkersLicenseState> activate(String licenseKey,
      {String? deviceId}) async {
    submitted = licenseKey;
    throw const WorkersLicenseException('license_revoked');
  }
}

void main() {
  for (final width in [340.0, 800.0, 1024.0, 1366.0, 1440.0, 1920.0]) {
    for (final height in [600.0, 768.0]) {
      for (final scale in [1.0, 1.25, 1.5]) {
        testWidgets('contact stays secondary at $width x $height / $scale',
            (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, height);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final client = _Client('activation_required');
          await tester.pumpWidget(MaterialApp(
            home: WorkersLicenseGate(client: client, child: const Text('工作台')),
          ));
          await tester.pumpAndSettle();
          final card = tester.getRect(find.byType(Card));
          expect(card.center.dx, closeTo(width / 2, 1));
          expect(card.width, width < 448 ? width - 48 : 400);
          expect(find.text('授权失效，请联系微信'), findsNothing);
          expect(find.byType(Image), findsNothing);
          expect(find.text('洁美管家'), findsOneWidget);
          expect(find.text('工作台'), findsNothing);

          final input = find.byType(TextField);
          await tester.enterText(input, 'TEST-LICENSE');
          await tester.tap(find.text('联系微信'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          final qr = tester.widget<Image>(find.byType(Image));
          expect((qr.image as AssetImage).assetName, 'WECHAT.png');
          expect(tester.getSize(find.byType(Image)).width,
              inInclusiveRange(160, 220));
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(
              tester.widget<TextField>(input).controller!.text, 'TEST-LICENSE');

          await tester.tap(find.text('激活并继续'));
          await tester.pumpAndSettle();
          expect(client.submitted, 'TEST-LICENSE');
          expect(find.text('授权失效，请联系微信'), findsOneWidget);
          expect(find.text('工作台'), findsNothing);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
