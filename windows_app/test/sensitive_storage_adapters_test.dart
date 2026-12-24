import 'dart:convert';
import 'dart:io';

import 'package:qrscan_windows/features/desktop/desktop_order_labels.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';
import 'package:path/path.dart' as p;
// Existing path_provider platform interface; injected paths only.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';
import 'package:qrscan_windows/features/orders/ocr/gemini_waybill_ocr_service.dart';
import 'package:qrscan_windows/shared/camera/ai_ocr_image_preparer.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'package:qrscan_windows/shared/platform/platform_capabilities.dart';
import 'package:qrscan_windows/shared/search/search_preference_store.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.documents);
  final Directory documents;
  int supportReads = 0;
  int documentReads = 0;
  @override
  Future<String?> getApplicationDocumentsPath() async {
    documentReads++;
    return documents.path;
  }

  @override
  Future<String?> getApplicationSupportPath() async {
    supportReads++;
    return p.join(documents.path, 'support');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late Directory root;
  late VaultSession session;
  late VaultSession? previousSession;
  late PathProviderPlatform previousPaths;
  late TargetPlatform? previousPlatform;

  setUp(() async {
    previousSession = VaultSession.active;
    previousPaths = PathProviderPlatform.instance;
    previousPlatform = debugDefaultTargetPlatformOverride;
    temporary = await Directory.systemTemp.createTemp('jiemei-sensitive-test-');
    root = Directory(p.join(temporary.path, 'JiemeiQR'));
    final crypto = await NativeCrypto.open(
      libraryPath: Platform.environment['JIEMEI_TEST_SODIUM_DLL'],
    );
    session = VaultSession(
      crypto: crypto,
      root: root,
      databasePath: p.join(root.path, 'jiemei.sqlite'),
    );
    await session.setup(
        subject: 'adapter-test', password: 'adapter-test-password');
    VaultSession.active = session;
  });

  tearDown(() async {
    await session.dispose();
    VaultSession.active = previousSession;
    PathProviderPlatform.instance = previousPaths;
    debugDefaultTargetPlatformOverride = previousPlatform;
    await temporary.delete(recursive: true);
  });

  test('config/search encrypt and never reset locked settings', () async {
    final configFile = File(p.join(root.path, 'ai_ocr_config.json'));
    final searchFile = File(p.join(root.path, 'search_preferences.json'));
    final config =
        FileAiConfigStore(settingsFileProvider: () async => configFile);
    final search =
        FileSearchPreferenceStore(fileProvider: () async => searchFile);
    final value = (await config.load()).copyWith(geminiApiKey: 'sensitive-key');
    await config.save(value);
    await search.saveOrderSearchRecords(const [
      SearchRecordPreference(mode: 'merchant', query: '私有商家'),
    ]);
    await search.saveOutboundSearchType('waybill');
    final configCipher = await configFile.readAsBytes();
    final searchCipher = await searchFile.readAsBytes();
    expect(VaultSession.isEncryptedFile(configCipher), isTrue);
    expect(VaultSession.isEncryptedFile(searchCipher), isTrue);
    expect((await config.load()).geminiApiKey, 'sensitive-key');
    expect((await search.loadOrderSearchRecords()).single.query, '私有商家');
    expect(await search.loadOutboundSearchType(), 'waybill');
    await session.lock();
    await expectLater(config.load(), throwsStateError);
    await expectLater(config.save(value), throwsStateError);
    await expectLater(search.loadOrderSearchRecords(), throwsStateError);
    await expectLater(search.saveOrderSearchMode('waybill'), throwsStateError);
    VaultSession.active = null;
    await expectLater(config.load(), throwsStateError);
    await expectLater(config.save(value), throwsStateError);
    await expectLater(search.saveOrderSearchMode('merchant'), throwsStateError);
    expect(await configFile.readAsBytes(), orderedEquals(configCipher));
    expect(await searchFile.readAsBytes(), orderedEquals(searchCipher));
  });

  test('invalid JSON falls back but tampered ciphertext never does', () async {
    final configFile = File(p.join(root.path, 'ai_ocr_config.json'));
    final searchFile = File(p.join(root.path, 'search_preferences.json'));
    final config =
        FileAiConfigStore(settingsFileProvider: () async => configFile);
    final search =
        FileSearchPreferenceStore(fileProvider: () async => searchFile);
    await SecurityFiles.writeText(configFile, '{broken');
    await SecurityFiles.writeText(searchFile, '{broken');
    expect((await config.load()).geminiApiKey, isEmpty);
    expect(await search.loadOrderSearchRecords(), isEmpty);
    for (final file in [configFile, searchFile]) {
      final bytes = await file.readAsBytes();
      bytes[bytes.length - 1] ^= 1;
      await file.writeAsBytes(bytes,
          flush: true); // Intentional tamper fixture.
    }
    final configCipher = await configFile.readAsBytes();
    final searchCipher = await searchFile.readAsBytes();
    await expectLater(config.load(), throwsA(anything));
    await expectLater(
        search.saveOrderSearchMode('merchant'), throwsA(anything));
    expect(await configFile.readAsBytes(), orderedEquals(configCipher));
    expect(await searchFile.readAsBytes(), orderedEquals(searchCipher));
  });

  test('encrypted small image uses plaintext byte limits and keeps original',
      () async {
    final source = File(p.join(root.path, 'small.jpg'));
    final plain = img.encodeJpg(img.Image(width: 160, height: 80), quality: 95);
    await SecurityFiles.writeBytes(source, plain);
    expect(await source.length(), greaterThan(plain.length));
    final prepared = await AiOcrImagePreparer(
      outputDirectory: Directory(p.join(root.path, 'ocr')),
      maxBytes: plain.length,
    ).prepare(source);
    expect(prepared.file.path, source.path);
    expect(prepared.isTemporary, isFalse);
    await prepared.dispose();
    expect(await SecurityFiles.readBytes(source), orderedEquals(plain));
  });

  test('owned temp encrypts; external original and OCR bytes are preserved',
      () async {
    final source = File(p.join(temporary.path, 'external.jpg'));
    final plain =
        img.encodeJpg(img.Image(width: 800, height: 400), quality: 100);
    await source.writeAsBytes(plain);
    final output = Directory(p.join(root.path, 'ocr'));
    final prepared = await AiOcrImagePreparer(
      outputDirectory: output,
      maxLongEdge: 400,
      maxBytes: 1024 * 1024,
      targetLongEdges: const [400, 320],
      jpegQualities: const [95, 90],
    ).prepare(source);
    expect(prepared.isTemporary, isTrue);
    expect(prepared.file.path, endsWith('.jpg'));
    expect(VaultSession.isEncryptedFile(await prepared.file.readAsBytes()),
        isTrue);
    final uploadBytes = await SecurityFiles.readBytes(prepared.file);
    final decoded = img.decodeImage(uploadBytes)!;
    expect(decoded.width, 400);
    expect(decoded.height, 200);
    final service = GeminiWaybillOcrService(
      apiKey: 'test-only',
      httpPost: (_, body) async {
        final contents = body['contents'] as List;
        final parts = (contents.single as Map)['parts'] as List;
        final inline = (parts.last as Map)['inlineData'] as Map;
        expect(
            base64Decode(inline['data'] as String), orderedEquals(uploadBytes));
        return jsonEncode({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'text': jsonEncode({'waybillNo': '1234567', 'rows': []})
                  },
                ]
              }
            }
          ]
        });
      },
    );
    expect((await service.recognize(prepared.file)).waybillNo, '1234567');
    await for (final file in output.list()) {
      if (file is File && file.path.endsWith('.jpg')) {
        expect(VaultSession.isEncryptedFile(await file.readAsBytes()), isTrue);
      }
    }
    await prepared.dispose();
    expect(await prepared.file.exists(), isFalse);
    expect(await source.readAsBytes(), orderedEquals(plain));
  });

  test('large encrypted source compresses bytes only and encrypts default temp',
      () async {
    final source = File(p.join(root.path, 'protected.jpg'));
    final original =
        img.encodeJpg(img.Image(width: 800, height: 400), quality: 95);
    await SecurityFiles.writeBytes(source, original);
    final prepared = await const AiOcrImagePreparer(
      maxLongEdge: 400,
      targetLongEdges: [400],
      jpegQualities: [95],
    ).prepare(source);
    try {
      expect(prepared.isTemporary, isTrue);
      expect(VaultSession.isEncryptedFile(await prepared.file.readAsBytes()),
          isTrue);
      final decoded =
          img.decodeImage(await SecurityFiles.readBytes(prepared.file))!;
      expect(decoded.width, 400);
      expect(decoded.height, 200);
      expect(await SecurityFiles.readBytes(source), orderedEquals(original));
    } finally {
      await prepared.dispose();
    }
  });

  test('lock cancels preparation without publishing a temp JPG', () async {
    final source = File(p.join(temporary.path, 'external.jpg'));
    await source
        .writeAsBytes(img.encodeJpg(img.Image(width: 800, height: 400)));
    final output = Directory(p.join(root.path, 'ocr'));
    final pending = AiOcrImagePreparer(
      outputDirectory: output,
      maxLongEdge: 32,
      targetLongEdges: const [32],
      jpegQualities: const [95],
    ).prepare(source);
    final rejected = expectLater(pending, throwsStateError);
    await session.lock();
    await rejected;
    expect(await output.exists() ? await output.list().toList() : [], isEmpty);
    expect(await source.exists(), isTrue);
  });

  test('experiment directory never migrates production or legacy documents',
      () async {
    final paths = _Paths(temporary);
    PathProviderPlatform.instance = paths;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final oldConfig = File(p.join(temporary.path, 'ai_ocr_config.json'));
    final oldDatabase = File(p.join(temporary.path, 'jiemei.sqlite'));
    await oldConfig.writeAsString('legacy-sensitive-config');
    await oldDatabase.writeAsString('not SQLite: must never be opened');
    final search =
        File(p.join(temporary.path, 'support', 'search_preferences.json'));
    await search.parent.create(recursive: true);
    await search.writeAsString('legacy-search');
    await session.lock();
    expect((await appDocumentsDirectory()).path,
        p.join(temporary.path, 'JiemeiQR-NoAuth'));
    expect(paths.supportReads, 0);
    expect(
        await File(p.join(root.path, 'ai_ocr_config.json')).exists(), isFalse);
    expect(await File(p.join(root.path, 'search_preferences.json')).exists(),
        isFalse);
    expect(await File(session.databasePath).exists(), isFalse);
    expect(await oldConfig.readAsString(), 'legacy-sensitive-config');
    expect(
        await oldDatabase.readAsString(), 'not SQLite: must never be opened');
  });
  test('desktop tmp/bak keep encrypted logical identity and reject no session',
      () async {
    final store = FileDesktopPreferenceStore(directory: () async => root);
    await store.write('appearance', '{"theme":"jade"}');
    await store.write('appearance', '{"theme":"dark"}');
    final file = File(p.join(root.path, 'desktop', 'appearance.json'));
    expect(VaultSession.isEncryptedFile(await file.readAsBytes()), isTrue);
    expect(await store.read('appearance'), '{"theme":"dark"}');
    final primaryCipher = await file.readAsBytes();
    VaultSession.active = null;
    await expectLater(store.write('appearance', '{}'), throwsStateError);
    expect(await file.readAsBytes(), orderedEquals(primaryCipher));
    VaultSession.active = session;
    final backup = await file.rename('${file.path}.bak');
    expect(await store.read('appearance'), '{"theme":"dark"}');
    final cipher = await backup.readAsBytes();
    await session.lock();
    await expectLater(store.read('appearance'), throwsStateError);
    await expectLater(store.write('appearance', '{}'), throwsStateError);
    VaultSession.active = null;
    await expectLater(store.read('appearance'), throwsStateError);
    await expectLater(store.write('appearance', '{}'), throwsStateError);
    expect(await backup.readAsBytes(), orderedEquals(cipher));
    expect(await file.exists(), isFalse);
    expect(await File('${file.path}.tmp').exists(), isFalse);
  });
  test('legacy inventory includes only exact known regular originals',
      () async {
    PathProviderPlatform.instance = _Paths(temporary);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    if (windowsDataDirectoryOverride(Platform.environment['JIEMEI_DATA_DIR']) !=
        null) {
      expect(await managedLegacySecurityFiles(), isEmpty);
      return;
    }
    final names = [
      'ai_ocr_config.json',
      'jiemei.sqlite',
      'backups/jiemei-backup-20261218-120000.sqlite',
      'cloud_backups/session.json',
      'attendance_backups/attendance-backup-20261218-120000.attendance.json',
      'support/qr_preview_size.txt',
    ];
    for (final name in names) {
      final file = File(p.join(temporary.path, name));
      await file.parent.create(recursive: true);
      await file.writeAsString('legacy fixture');
    }
    await Directory(p.join(temporary.path, 'cloud_auto_backup_state.json'))
        .create();
    final unknown = File(p.join(temporary.path, 'backups', 'personal.sqlite'));
    await unknown.writeAsString('user fixture');
    final nested = File(p.join(temporary.path, 'backups', 'nested',
        'jiemei-backup-20261218-120000.sqlite'));
    await nested.parent.create(recursive: true);
    await nested.writeAsString('nested user fixture');
    final files = await managedLegacySecurityFiles();
    expect(
        files.map((f) =>
            p.relative(f.path, from: temporary.path).replaceAll('\\', '/')),
        unorderedEquals(names));
    for (final file in files) {
      expect(await FileSystemEntity.type(file.path, followLinks: false),
          FileSystemEntityType.file);
      expect(await file.readAsString(), 'legacy fixture');
    }
    expect(await unknown.readAsString(), 'user fixture');
    expect(await nested.readAsString(), 'nested user fixture');
  });

  test('Windows capability remains fixed despite debug mobile theme override',
      () async {
    final paths = _Paths(temporary);
    PathProviderPlatform.instance = paths;
    expect(paths.documentReads, 0);
    expect(paths.supportReads, 0);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(defaultTargetPlatform, TargetPlatform.android);
    expect(isWindowsDesktop, isTrue);
    if (windowsDataDirectoryOverride(Platform.environment['JIEMEI_DATA_DIR']) !=
        null) {
      expect(await managedLegacySecurityFiles(), isEmpty);
      expect(paths.documentReads, 0);
      expect(paths.supportReads, 0);
      return;
    }
    final legacy =
        File(p.join(temporary.path, 'support', 'qr_preview_size.txt'));
    await legacy.parent.create(recursive: true);
    await legacy.writeAsString('280');
    final files = await managedLegacySecurityFiles();
    expect(files.map((file) => file.path), unorderedEquals([legacy.path]));
    expect(paths.documentReads, 1);
    expect(paths.supportReads, 1);
    expect(await legacy.readAsString(), '280');
  });
  test(
      'label progress uses encrypted tmp identity and never replaces locked data',
      () async {
    PathProviderPlatform.instance = _Paths(temporary);
    final services = DesktopLabelServices();
    const order = DesktopLabelOrder(
        id: 17, merchant: 'fixture', waybill: '1234567', boxes: 3);
    await services.saveResume(order, 2);
    expect(await services.readResume(order), 2);
    final file = File(
        p.join(temporary.path, 'support', 'order_label_progress', '17.json'));
    final cipher = await file.readAsBytes();
    expect(VaultSession.isEncryptedFile(cipher), isTrue);
    VaultSession.active = null;
    await expectLater(services.saveResume(order, 3), throwsStateError);
    expect(await file.readAsBytes(), orderedEquals(cipher));
    VaultSession.active = session;
    await session.lock();
    await expectLater(services.readResume(order), throwsStateError);
    await expectLater(services.saveResume(order, 3), throwsStateError);
    expect(await file.readAsBytes(), orderedEquals(cipher));
  });
}
