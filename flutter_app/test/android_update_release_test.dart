// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qrscan_flutter/features/update/app_update_service.dart';

class ReleaseClient implements HttpClient {
  ReleaseClient(this.payload);
  final Object payload;
  Uri? requested;
  bool closed = false;
  @override
  Future<HttpClientRequest> getUrl(Uri uri) async {
    requested = uri;
    return ReleaseRequest(payload);
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ReleaseRequest implements HttpClientRequest {
  ReleaseRequest(this.payload);
  final Object payload;
  @override
  final HttpHeaders headers = ReleaseHeaders();
  @override
  Future<HttpClientResponse> close() async => ReleaseResponse(payload);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ReleaseHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ReleaseResponse extends Stream<List<int>> implements HttpClientResponse {
  ReleaseResponse(this.payload);
  final Object payload;
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.value(utf8.encode(jsonEncode(payload))).listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, Object?> android(String version,
        {bool draft = false, bool prerelease = false}) =>
    {
      'tag_name': 'auto-v$version-r356',
      'name': '洁美 Android v$version',
      'body': '改善手机端更新检查。',
      'draft': draft,
      'prerelease': prerelease,
      'assets': [
        {
          'name': 'jiemei-android-v$version-fixture.apk',
          'browser_download_url':
              'https://github.com/Booyong/JIEMEI/releases/download/auto-v$version-r356/app.apk'
        }
      ]
    };
const windows = {
  'tag_name': 'windows-v4.7.54',
  'name': '洁美 Windows 4.7.54',
  'assets': [
    {
      'name': 'Jiemei-Windows-v4.7.54-x64.zip',
      'browser_download_url':
          'https://github.com/Booyong/JIEMEI/releases/download/windows-v4.7.54/package.zip'
    }
  ]
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    PackageInfo.setMockInitialValues(
        appName: '洁美',
        packageName: 'com.jiemei.hualushui',
        version: '4.7.30',
        buildNumber: '30',
        buildSignature: 'fixture');
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  Future<AppUpdateInfo> check(ReleaseClient client) =>
      HttpOverrides.runZoned(() => const AppUpdateService().checkLatest(),
          createHttpClient: (_) => client);

  test('mixed repository selects Android APK and exact release page', () async {
    final client =
        ReleaseClient([windows, android('4.7.31'), android('4.7.30')]);
    final info = await check(client);
    expect(client.requested!.path, '/repos/Booyong/JIEMEI/releases');
    expect(client.requested!.queryParameters['per_page'], '100');
    expect(info.currentVersion, '4.7.30');
    expect(info.latestVersion, '4.7.31');
    expect(info.hasUpdate, isTrue);
    expect(info.apkName, endsWith('.apk'));
    expect(info.apkUrl, contains('/auto-v4.7.31-r356/'));
    expect(info.releasePageUrl,
        'https://github.com/Booyong/JIEMEI/releases/tag/auto-v4.7.31-r356');
    expect(client.closed, isTrue);
    print(
        'ANDROID_UPDATE current4.7.30 latest4.7.31 WindowsZIPIgnored=true exactAPKPage=true update=true');
  });
  test('draft and prerelease APKs never replace stable Android update',
      () async {
    final info = await check(ReleaseClient([
      android('4.9.0', draft: true),
      android('4.8.0', prerelease: true),
      windows,
      android('4.7.31')
    ]));
    expect(info.latestVersion, '4.7.31');
    expect(info.hasUpdate, isTrue);
  });
  test('Windows-only release list does not advertise an Android update',
      () async {
    final client = ReleaseClient([windows]);
    await expectLater(check(client), throwsA(isA<AppUpdateException>()));
    expect(client.closed, isTrue);
  });
  test('same Android version is not an update despite newer Windows ZIP',
      () async {
    final info = await check(ReleaseClient([windows, android('4.7.30')]));
    expect(info.latestVersion, '4.7.30');
    expect(info.hasUpdate, isFalse);
    expect(info.apkName, endsWith('.apk'));
  });
}
