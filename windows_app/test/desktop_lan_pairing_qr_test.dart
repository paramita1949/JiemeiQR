// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:qrscan_windows/features/transfer/backup_service.dart';
import 'package:qrscan_windows/features/transfer/cloud_backup_service.dart';
import 'package:qrscan_windows/features/transfer/lan_transfer_screen.dart';
import 'package:qrscan_windows/features/transfer/lan_transfer_service.dart';
import 'desktop_ui_capture.dart';

class PairingBackup extends BackupService {
  PairingBackup() : super(databaseFileName: 'fixture.sqlite');
  @override
  Future<BackupSchedule> getBackupSchedule() async => BackupSchedule.off;
  @override
  Future<BackupResult?> runAutoBackupIfDue() async => null;
  @override
  Future<List<BackupSnapshot>> listLocalBackups() async => [];
}

class PairingCloud extends CloudBackupService {
  PairingCloud() : super(api: SupabaseCloudBackupApi());
  @override
  Future<CloudBackupSession?> loadSavedSession() async => null;
}

class PairingLan extends LanTransferService {
  PairingLan(BackupService backup) : super(backupService: backup);
  bool active = false;
  int generation = 0;
  late SendSession current;
  @override
  bool get hasActiveSendSession => active;
  @override
  Future<SendSession> startSendSession() async {
    active = true;
    generation++;
    final uri = Uri.parse('http://192.168.1.8:54021');
    final pin = generation == 1 ? '456789' : '654321';
    return current = SendSession(
        pairingCode: pin,
        baseUri: uri,
        baseUris: [uri],
        packageDirectoryPath: 'fixture',
        manifestPath: 'manifest',
        databaseFilePath: 'fixture.sqlite',
        connectionCode:
            buildConnectionCode(baseUrl: uri.toString(), pairingCode: pin),
        sessionId: 'session-$generation',
        deviceId: 'desktop');
  }

  @override
  Future<void> stopSendSession() async {
    active = false;
  }
}

void main() {
  setUpAll(loadCaptureFonts);
  testWidgets('desktop sender automatically shows full connection QR with PIN',
      (t) async {
    final backup = PairingBackup(), lan = PairingLan(PairingBackup());
    await t.binding.setSurfaceSize(const Size(1366, 768));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(captureUi(MaterialApp(
        theme: desktopCaptureTheme,
        home: Scaffold(
            body: LanTransferScreen(
                desktop: true,
                backupService: backup,
                lanTransferService: lan,
                cloudBackupService: PairingCloud())))));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('发送数据'));
    await t.tap(find.text('发送数据'));
    await t.pumpAndSettle();
    final qr = find.byType(QrImageView);
    print('LAN_PAIRING_QR_COUNT=${qr.evaluate().length}');
    expect(qr, findsOneWidget);
    expect(find.text('456789'), findsOneWidget);
    expect(t.widget<QrImageView>(qr).key, ValueKey(lan.current.connectionCode));
    final decoded = lan.parseConnectionCode(lan.current.connectionCode);
    expect(decoded.baseUrl, 'http://192.168.1.8:54021');
    expect(decoded.pairingCode, '456789');
    await t.ensureVisible(qr);
    expect(t.getSize(qr).width, lessThanOrEqualTo(220));
    expect(t.getSize(qr).width, greaterThanOrEqualTo(160));
    await captureDesktopUi(t, 'lan-desktop-pairing');
    expect(t.takeException(), isNull);
    print('LAN_PAIRING_QR_PAYLOAD=${lan.current.connectionCode}; PIN=456789');
    await t.ensureVisible(find.text('停止'));
    await t.pumpAndSettle();
    print('STOP_RECT=${t.getRect(find.text('停止'))}');
    await t.tap(find.text('停止'));
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await t.pumpAndSettle();
    print('STOP_ACTIVE=${lan.active}');
    expect(find.byType(QrImageView), findsNothing);
    await t.ensureVisible(find.text('发送数据'));
    await t.tap(find.text('发送数据'));
    await t.pumpAndSettle();
    expect(t.widget<QrImageView>(find.byType(QrImageView)).key,
        ValueKey(lan.current.connectionCode));
    expect(find.text('654321'), findsOneWidget);
    lan.active = false;
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(find.byType(QrImageView), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  for (final width in [800.0, 1024.0, 1366.0]) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets('pairing QR fits $width text $scale', (t) async {
        await t.binding.setSurfaceSize(Size(width, 600));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final lan = PairingLan(PairingBackup());
        await t.pumpWidget(captureUi(MaterialApp(
            theme: desktopCaptureTheme,
            builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!),
            home: Scaffold(
                body: LanTransferScreen(
                    desktop: true,
                    backupService: PairingBackup(),
                    lanTransferService: lan,
                    cloudBackupService: PairingCloud())))));
        await t.pumpAndSettle();
        final scroll = find
            .descendant(
                of: find.byKey(const ValueKey('desktop-backup-actions')),
                matching: find.byType(Scrollable))
            .first;
        await t.scrollUntilVisible(
            find.byKey(const ValueKey('desktop-lan-send')), 120,
            scrollable: scroll);
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('desktop-lan-send')));
        await t.pumpAndSettle();
        expect(lan.active, isTrue);
        final qr = find.byType(QrImageView);
        await t.scrollUntilVisible(qr, 120, scrollable: scroll);
        await t.pumpAndSettle();
        final rect = t.getRect(qr);
        expect(rect.width, lessThanOrEqualTo(220));
        expect(rect.width, closeTo(rect.height, .1));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width));
        expect(find.text('456789'), findsOneWidget);
        expect(t.takeException(), isNull);
        print(
            'PAIRING_WINDOW=$width TEXT=$scale QR=${rect.width}x${rect.height}');
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}
