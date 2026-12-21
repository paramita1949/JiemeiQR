import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'windows_version.dart';
import 'package:qrscan_windows/features/desktop/desktop_preferences.dart';

class WindowsRelease {
  const WindowsRelease(
      {required this.version,
      required this.notes,
      required this.page,
      required this.url,
      required this.name,
      required this.size,
      this.digest});
  final String version, notes, name;
  final Uri page, url;
  final int size;
  final String? digest;
}

int compareWindowsVersions(String a, String b) {
  final x = a.split('.').map(int.parse).toList();
  final y = b.split('.').map(int.parse).toList();
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return 0;
}

WindowsRelease? selectWindowsRelease(List<dynamic> releases) {
  WindowsRelease? latest;
  for (final raw in releases.whereType<Map>()) {
    final match = RegExp(r'^windows-v([0-9]+[.][0-9]+[.][0-9]+)$')
        .firstMatch(raw['tag_name']?.toString() ?? '');
    if (match == null || raw['draft'] == true || raw['prerelease'] == true) {
      continue;
    }
    final version = match[1]!;
    for (final asset in (raw['assets'] is List ? raw['assets'] as List : [])
        .whereType<Map>()) {
      final name = asset['name']?.toString() ?? '';
      final url = Uri.tryParse(asset['browser_download_url']?.toString() ?? '');
      final size = asset['size'];
      // GitHub sanitizes non-ASCII asset filenames on upload. Accept the
      // canonical ASCII name and both historical Chinese/sanitized names.
      final expectedNames = {
        'Jiemei-Windows-v$version-x64.zip',
        '洁美管家-Windows-v$version-x64.zip',
        '-Windows-v$version-x64.zip'
      };
      if (!expectedNames.contains(name) ||
          url == null ||
          url.scheme != 'https' ||
          url.host != 'github.com' ||
          url.userInfo.isNotEmpty ||
          url.port != 443 ||
          !url.path.startsWith(
              '/paramita1949/JiemeiQR/releases/download/windows-v$version/') ||
          size is! int ||
          size <= 0 ||
          size > 536870912) {
        continue;
      }
      final digest = asset['digest']?.toString();
      if (digest != null &&
          !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest)) {
        continue;
      }
      if (latest == null ||
          compareWindowsVersions(version, latest.version) > 0) {
        latest = WindowsRelease(
            version: version,
            notes: raw['body']?.toString() ?? '',
            page: Uri.https('github.com',
                '/paramita1949/JiemeiQR/releases/tag/windows-v$version'),
            url: url,
            name: name,
            size: size,
            digest: digest);
      }
    }
  }
  return latest;
}

class WindowsUpdateService {
  WindowsUpdateService(
      {this.currentVersion = windowsVersion,
      this.releaseLoader,
      this.downloadDirectory,
      this.openExternal,
      this.clientFactory,
      this.jsonLoader,
      this.lineStore,
      this.downloadTimeout = const Duration(minutes: 2)});
  final String currentVersion;
  final Future<List<dynamic>> Function()? releaseLoader;
  final Future<Directory> Function()? downloadDirectory;
  final Future<void> Function(String)? openExternal;
  final HttpClient Function()? clientFactory;
  final Future<List<dynamic>> Function(Uri)? jsonLoader;
  final DesktopPreferenceStore? lineStore;
  final Duration downloadTimeout;
  static const acceleratorPrefixes = [
    'https://gh-proxy.com/',
    'https://github.akams.cn/',
    'https://ghproxy.net/'
  ];
  String selectedPrefix = acceleratorPrefixes.first;
  String? lastRoute;
  bool _linesLoaded = false;
  Future<void> loadLines() async {
    if (_linesLoaded) return;
    String? raw;
    try {
      raw = await (lineStore ?? FileDesktopPreferenceStore())
          .read('update-lines');
    } catch (_) {}
    try {
      if (raw != null) {
        final p = jsonDecode(raw)['prefix'];
        if (p is String && (p.isEmpty || validPrefix(p))) selectedPrefix = p;
      }
    } catch (_) {}
    _linesLoaded = true;
  }

  static bool validPrefix(String prefix) {
    final uri = Uri.tryParse(prefix);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        uri.query.isEmpty &&
        uri.fragment.isEmpty;
  }

  Future<void> setLine(String prefix) async {
    if (prefix.isNotEmpty && !validPrefix(prefix)) {
      throw const FormatException('加速地址须为HTTPS且不含账号或查询参数');
    }
    selectedPrefix = prefix.isEmpty
        ? ''
        : prefix.endsWith('/')
            ? prefix
            : '$prefix/';
    await (lineStore ?? FileDesktopPreferenceStore())
        .write('update-lines', jsonEncode({'prefix': selectedPrefix}));
    _linesLoaded = true;
  }

  List<Uri> routes(Uri official) {
    if (!['api.github.com', 'github.com'].contains(official.host)) {
      return [official];
    }
    final prefixes = <String>{selectedPrefix, '', ...acceleratorPrefixes};
    return [
      for (final p in prefixes) p.isEmpty ? official : Uri.parse('$p$official')
    ];
  }

  Future<WindowsRelease?> check() async {
    if (releaseLoader != null) {
      return selectWindowsRelease(await releaseLoader!());
    }
    await loadLines();
    Object? lastError;
    for (final base in routes(Uri.https('api.github.com',
        '/repos/paramita1949/JiemeiQR/releases', {'per_page': '100'}))) {
      try {
        final data =
            await _getReleases(base).timeout(const Duration(seconds: 14));
        final result = selectWindowsRelease(data);
        if (result == null) throw const FormatException('线路未返回有效Windows发布');
        lastRoute = base.host;
        return result;
      } catch (e) {
        lastError = e;
      }
    }
    throw HttpException('所有更新线路不可用：$lastError');
  }

  Future<List<dynamic>> _getReleases(Uri first) async {
    if (jsonLoader != null) return jsonLoader!(first);
    final client = (clientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final releases = <dynamic>[];
      for (var page = 1; page <= 3; page++) {
        final request = await client.getUrl(page == 1
            ? first
            : first.replace(
                queryParameters: {...first.queryParameters, 'page': '$page'}));
        request.headers.set('User-Agent', 'JiemeiQR-Windows/$currentVersion');
        request.headers.set('Accept', 'application/vnd.github+json');
        final response =
            await request.close().timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          throw HttpException('检查失败：HTTP ${response.statusCode}');
        }
        final chunks =
            await response.timeout(const Duration(seconds: 20)).toList();
        final bytes = chunks.expand((c) => c).toList();
        if (bytes.length > 4194304) throw const FormatException('更新信息过大');
        final data = jsonDecode(utf8.decode(bytes));
        if (data is! List) throw const FormatException('更新信息无效');
        releases.addAll(data);
        if (data.length < 100) break;
      }
      return releases;
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download(
      WindowsRelease release, ValueChanged<double> progress) async {
    await loadLines();
    Object? lastError;
    for (final uri in routes(release.url)) {
      if (uri.host != release.url.host && release.digest == null) continue;
      try {
        final file = await _downloadFrom(release, progress, uri);
        lastRoute = uri.host;
        return file;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? const HttpException('无可用下载线路');
  }

  Future<File> _downloadFrom(
      WindowsRelease release, ValueChanged<double> progress, Uri uri) async {
    final directory = downloadDirectory == null
        ? Directory('${(await appDocumentsDirectory()).path}/updates')
        : await downloadDirectory!();
    await directory.create(recursive: true);
    final temporary = await directory.createTemp('.download-');
    final part = File('${temporary.path}/update.part');
    final client = (clientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 15);
    // A continuously slow stream must not prevent trying the next route.
    final deadline = Timer(downloadTimeout, () => client.close(force: true));
    try {
      final response = await (await client.getUrl(uri))
          .close()
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HttpException('下载失败：HTTP ${response.statusCode}');
      }
      var received = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk
            in response.timeout(const Duration(seconds: 30))) {
          received += chunk.length;
          if (received > release.size) throw const FormatException('更新包大小不符');
          sink.add(chunk);
          progress(received / release.size);
        }
      } finally {
        await sink.close();
      }
      if (received != release.size) throw const FormatException('更新包下载不完整');
      final bytes = await part.readAsBytes();
      if (release.digest != null &&
          'sha256:${sha256.convert(bytes)}' != release.digest!.toLowerCase()) {
        throw const FormatException('更新包校验失败');
      }
      validateWindowsArchive(bytes);
      final target = File('${directory.path}/${release.name}');
      if (await target.exists()) {
        final old = await target.readAsBytes();
        if (sha256.convert(old).toString() ==
            sha256.convert(bytes).toString()) {
          return target;
        }
        throw const FileSystemException('同名更新包已存在，请先移走后重试');
      }
      return await part.rename(target.path);
    } finally {
      deadline.cancel();
      client.close(force: true);
      await temporary.delete(recursive: true);
    }
  }

  Future<void> open(String target) async {
    if (openExternal != null) return openExternal!(target);
    await Process.start('explorer.exe', [target],
        mode: ProcessStartMode.detached);
  }
}

void validateWindowsArchive(List<int> bytes) {
  final archive = ZipDecoder().decodeBytes(bytes, verify: true);
  final names = <String>{};
  for (final file in archive.files) {
    final name = file.name.replaceAll(String.fromCharCode(92), '/');
    if (name.startsWith('/') ||
        name.contains(':') ||
        name.split('/').contains('..') ||
        file.isSymbolicLink) {
      throw const FormatException('更新包路径不安全');
    }
    names.add(name);
  }
  if (!names.containsAll(['洁美管家.exe', 'flutter_windows.dll', 'data/app.so'])) {
    throw const FormatException('不是完整的 Windows 更新包');
  }
}

class WindowsUpdateController extends ChangeNotifier {
  WindowsUpdateController(this.service);
  final WindowsUpdateService service;
  WindowsRelease? release;
  String? error;
  bool checking = false;
  bool _disposed = false;
  bool get hasUpdate =>
      release != null &&
      compareWindowsVersions(release!.version, service.currentVersion) > 0;
  Future<void> check() async {
    if (checking || _disposed) return;
    checking = true;
    error = null;
    notifyListeners();
    try {
      final next = await service.check();
      if (!_disposed) {
        release = next;
        error = next == null ? '尚未找到可用的电脑版更新包' : null;
      }
    } catch (_) {
      if (!_disposed) error = '检查更新失败，请检查网络后重试';
    } finally {
      if (!_disposed) {
        checking = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class WindowsUpdateDialog extends StatefulWidget {
  const WindowsUpdateDialog({super.key, required this.controller});
  final WindowsUpdateController controller;
  @override
  State<WindowsUpdateDialog> createState() => _WindowsUpdateDialogState();
}

class _WindowsUpdateDialogState extends State<WindowsUpdateDialog> {
  bool downloading = false;
  double progress = 0;
  String? error;
  File? package;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        return AlertDialog(
            title: const Text('程序更新'),
            content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      Text('当前版本 ${c.service.currentVersion}'),
                      if (c.service.lastRoute != null)
                        Text('线路 ${c.service.lastRoute}'),
                      const SizedBox(height: 12),
                      Text(c.checking
                          ? '正在检查更新…'
                          : c.hasUpdate
                              ? '发现新版本 ${c.release!.version}'
                              : c.error ?? '当前已是最新版本'),
                      if (c.hasUpdate) ...[
                        const SizedBox(height: 12),
                        Text(c.release!.notes.isEmpty
                            ? '暂无更新说明'
                            : c.release!.notes),
                        const SizedBox(height: 12),
                        const Text(
                            '下载后解压到新文件夹，退出旧程序再运行新版。保留旧程序可回退；订单、库存和布局仍保存在文档/JiemeiQR，不要删除数据目录。')
                      ],
                      if (downloading) ...[
                        const SizedBox(height: 12),
                        LinearProgressIndicator(value: progress),
                        Text('下载 ${(progress * 100).toStringAsFixed(0)}%')
                      ],
                      if (package != null) Text('已校验更新包：${package!.path}'),
                      if (error != null)
                        Text(error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                    ]))),
            actions: [
              TextButton(
                  onPressed: downloading ? null : () => Navigator.pop(context),
                  child: const Text('关闭')),
              TextButton(
                  onPressed: c.checking || downloading ? null : c.check,
                  child: const Text('重新检查')),
              if (c.hasUpdate)
                TextButton(
                    onPressed: () async {
                      try {
                        await c.service.open(c.release!.page.toString());
                      } catch (_) {
                        if (mounted) setState(() => error = '无法打开发布页');
                      }
                    },
                    child: const Text('发布页')),
              if (package != null)
                FilledButton(
                    onPressed: () => c.service.open(package!.parent.path),
                    child: const Text('打开下载目录'))
              else if (c.hasUpdate)
                FilledButton(
                    onPressed: downloading
                        ? null
                        : () async {
                            setState(() {
                              downloading = true;
                              error = null;
                            });
                            try {
                              final file =
                                  await c.service.download(c.release!, (v) {
                                if (mounted) setState(() => progress = v);
                              });
                              if (mounted) setState(() => package = file);
                            } catch (_) {
                              if (mounted) {
                                setState(() =>
                                    error = '下载或校验失败，未改动程序和数据；可重试或打开发布页下载');
                              }
                            } finally {
                              if (mounted) setState(() => downloading = false);
                            }
                          },
                    child: const Text('下载更新包'))
            ]);
      });
}
