import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:qrscan_windows/shared/platform/app_storage_paths.dart';
import 'windows_version.dart';
import 'windows_update_installer.dart';
import 'windows_update_sources.dart';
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
              '/Booyong/JIEMEI/releases/download/windows-v$version/') ||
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
            page: Uri.https(
                'github.com', '/Booyong/JIEMEI/releases/tag/windows-v$version'),
            url: url,
            name: name,
            size: size,
            digest: digest);
      }
    }
  }
  return latest;
}

class WindowsUpdateLine {
  const WindowsUpdateLine(
      {required this.id, required this.name, required this.prefix});
  final String id, name, prefix;
  Map<String, String> toJson() => {'id': id, 'name': name, 'prefix': prefix};
}

class WindowsSourceProbe {
  const WindowsSourceProbe(this.version, this.host);
  final String version, host;
}

class WindowsUpdateCancelled implements Exception {
  const WindowsUpdateCancelled();
  @override
  String toString() => '已取消下载';
}

class _DownloadOperation {
  final stopped = Completer<void>();
  HttpClient? client;
  bool cancelled = false;
  void cancel() {
    cancelled = true;
    client?.close(force: true);
    if (!stopped.isCompleted) stopped.complete();
  }

  void ensureActive() {
    if (cancelled) throw const WindowsUpdateCancelled();
  }

  Future<T> wait<T>(Future<T> task) => Future.any<T>([
        task,
        stopped.future.then<T>((_) => throw const WindowsUpdateCancelled())
      ]);
}

class WindowsUpdateService {
  WindowsUpdateService(
      {this.currentVersion = windowsVersion,
      this.releaseLoader,
      this.downloadDirectory,
      this.openExternal,
      this.clientFactory,
      this.jsonLoader,
      this.sourceTextLoader,
      this.lineStore,
      this.installPackage,
      this.quitApplication,
      this.downloadTimeout = const Duration(minutes: 2)});
  final String currentVersion;
  final Future<List<dynamic>> Function()? releaseLoader;
  final Future<Directory> Function()? downloadDirectory;
  final Future<void> Function(String)? openExternal;
  final HttpClient Function()? clientFactory;
  final Future<List<dynamic>> Function(Uri)? jsonLoader;
  final Future<String> Function(Uri)? sourceTextLoader;
  final DesktopPreferenceStore? lineStore;
  final Duration downloadTimeout;
  final Future<void> Function(File, String, String)? installPackage;
  final void Function()? quitApplication;
  static const acceleratorPrefixes = [
    'https://githubproxy.cc/',
    'https://githubcdn.com/',
    'https://cdn.akaere.online/',
    'https://v4.gh-proxy.org/',
    'https://ghproxy.net/',
    // Retain existing routes and saved selections as secondary fallbacks.
    'https://gh-proxy.com/',
    'https://github.akams.cn/',
  ];
  static List<WindowsUpdateLine> defaultLines() => [
        for (var i = 0; i < acceleratorPrefixes.length; i++)
          WindowsUpdateLine(
              id: 'builtin-$i',
              name: Uri.parse(acceleratorPrefixes[i]).host,
              prefix: acceleratorPrefixes[i]),
        const WindowsUpdateLine(id: 'official', name: 'GitHub直连', prefix: ''),
      ];
  List<WindowsUpdateLine> _lines = defaultLines();
  List<WindowsUpdateLine> get lines => List.unmodifiable(_lines);
  String get selectedPrefix => _lines.first.prefix;
  String? lastRoute;
  String? lastCheckRoute, lastDownloadRoute, activeDownloadRoute;
  bool _linesLoaded = false;
  String? _resolvedSource, _resolvedFor;
  _DownloadOperation? _downloadOperation;
  void cancelDownload() {
    _downloadOperation?.cancel();
  }

  Future<void> loadLines() async {
    if (_linesLoaded) return;
    try {
      final raw = await (lineStore ?? FileDesktopPreferenceStore())
          .read('update-lines');
      if (raw != null) {
        final data = jsonDecode(raw);
        if (data is Map && data['lines'] is List) {
          _lines = _validateLines([
            for (final row in data['lines'])
              WindowsUpdateLine(
                  id: row['id'] as String,
                  name: row['name'] as String,
                  prefix: row['prefix'] as String),
          ]);
        } else if (data is Map && data['prefix'] is String) {
          final prefix = _normalizePrefix(data['prefix']);
          final existing = _lines.where((x) => x.prefix == prefix).firstOrNull;
          _lines = [
            existing ??
                WindowsUpdateLine(
                    id: 'legacy',
                    name: prefix.isEmpty ? 'GitHub直连' : Uri.parse(prefix).host,
                    prefix: prefix),
            ..._lines.where((x) => x.prefix != prefix)
          ];
        }
      }
    } catch (_) {}
    _linesLoaded = true;
  }

  static String _normalizePrefix(String raw) {
    final prefix = raw.trim();
    if (prefix.isNotEmpty && !validPrefix(prefix)) {
      throw const FormatException('加速地址须为HTTPS且不含账号或查询参数');
    }
    return prefix.isEmpty || prefix.endsWith('/') ? prefix : '$prefix/';
  }

  static List<WindowsUpdateLine> _validateLines(
      List<WindowsUpdateLine> values) {
    if (values.isEmpty || values.length > 32) {
      throw const FormatException('至少保留一条线路，最多32条');
    }
    final ids = <String>{}, prefixes = <String>{};
    return [for (final x in values) _validatedLine(x, ids, prefixes)];
  }

  static WindowsUpdateLine _validatedLine(
      WindowsUpdateLine x, Set<String> ids, Set<String> prefixes) {
    final prefix = _normalizePrefix(x.prefix), name = x.name.trim();
    if (x.id.isEmpty ||
        name.isEmpty ||
        name.length > 80 ||
        !ids.add(x.id) ||
        !prefixes.add(prefix)) {
      throw const FormatException('线路名称不能为空，地址不能重复');
    }
    return WindowsUpdateLine(id: x.id, name: name, prefix: prefix);
  }

  Future<void> setLines(List<WindowsUpdateLine> values) async {
    final next = _validateLines(values);
    await (lineStore ?? FileDesktopPreferenceStore()).write(
        'update-lines',
        jsonEncode(
            {'version': 2, 'lines': next.map((x) => x.toJson()).toList()}));
    _lines = next;
    _resolvedSource = _resolvedFor = null;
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

  Future<void> setLine(String raw) async {
    await loadLines();
    final prefix = _normalizePrefix(raw);
    final existing = _lines.where((x) => x.prefix == prefix).firstOrNull;
    await setLines([
      existing ??
          WindowsUpdateLine(
              id: 'custom-${DateTime.now().microsecondsSinceEpoch}',
              name: prefix.isEmpty ? 'GitHub直连' : Uri.parse(prefix).host,
              prefix: prefix),
      ..._lines.where((x) => x.prefix != prefix)
    ]);
  }

  List<Uri> routes(Uri official) {
    if (!['api.github.com', 'github.com', 'raw.githubusercontent.com']
        .contains(official.host)) {
      return [official];
    }
    return [for (final x in _lines) windowsSourceRoute(x.prefix, official)];
  }

  Future<WindowsRelease?> check() async {
    lastRoute = null;
    lastCheckRoute = null;
    if (releaseLoader != null) {
      return selectWindowsRelease(await releaseLoader!());
    }
    await loadLines();
    final prefix = await _resolveSource();
    final official = windowsSourceUsesChannel(selectedPrefix)
        ? Uri.parse(windowsChannelUrl).replace(queryParameters: {
            'current': currentVersion,
            't': '${DateTime.now().millisecondsSinceEpoch ~/ 60000}'
          })
        : Uri.https('api.github.com', '/repos/Booyong/JIEMEI/releases',
            {'per_page': '20'});
    final base = windowsSourceRoute(prefix, official);
    final data = await _getReleases(base).timeout(const Duration(seconds: 14));
    final result = selectWindowsRelease(data);
    if (result == null) throw const FormatException('当前源未返回有效Windows发布，请换源重试');
    lastRoute = lastCheckRoute = base.host;
    return result;
  }

  Future<String> _resolveSource() async {
    final selected = selectedPrefix;
    if (_resolvedFor == selected && _resolvedSource != null) {
      return _resolvedSource!;
    }
    final resolved = await resolveWindowsSource(
        selected, sourceTextLoader ?? _readSourceText);
    // A selection may change while the station is loading.
    if (selected != selectedPrefix) {
      throw const WindowsUpdateCancelled();
    }
    _resolvedFor = selected;
    return _resolvedSource = resolved;
  }

  /// Test a draft line without changing priority or downloading a whole ZIP.
  Future<WindowsSourceProbe> probeLine(WindowsUpdateLine line) async {
    final probe = WindowsUpdateService(
        currentVersion: currentVersion,
        clientFactory: clientFactory,
        jsonLoader: jsonLoader,
        sourceTextLoader: sourceTextLoader)
      .._lines = _validateLines([line])
      .._linesLoaded = true;
    final release = await probe.check();
    if (release == null || release.digest == null) {
      throw const FormatException('版本信息缺少官方校验值');
    }
    final prefix = await probe._resolveSource();
    final uri = windowsSourceRoute(prefix, release.url);
    final client = (clientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 8);
    final deadline =
        Timer(const Duration(seconds: 18), () => client.close(force: true));
    try {
      final request = await client.getUrl(uri);
      request.headers.set('User-Agent', 'JiemeiQR-Windows/$currentVersion');
      request.headers.set('Range', 'bytes=0-511');
      final response = await request.close();
      if (response.statusCode != 200 && response.statusCode != 206) {
        throw HttpException('下载检测失败：HTTP ${response.statusCode}');
      }
      final range = response.headers.value('content-range');
      if (response.statusCode == 206 &&
          range != null &&
          range != 'bytes 0-511/${release.size}') {
        throw const FormatException('下载检测返回了错误的文件范围');
      }
      if (response.statusCode == 200 &&
          response.contentLength >= 0 &&
          response.contentLength != release.size) {
        throw const FormatException('下载检测返回的文件大小不符');
      }
      final start = <int>[];
      await for (final part in response) {
        start.addAll(part.take(4 - start.length));
        if (start.length == 4) break;
      }
      if (start.length != 4 ||
          start[0] != 80 ||
          start[1] != 75 ||
          start[2] != 3 ||
          start[3] != 4) {
        throw const FormatException('下载源未返回ZIP更新包，可能返回了网页');
      }
      return WindowsSourceProbe(release.version, uri.host);
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }

  Future<String> _readSourceText(Uri uri) async {
    final client = (clientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 8);
    final deadline =
        Timer(const Duration(seconds: 12), () => client.close(force: true));
    try {
      final request = await client.getUrl(uri);
      request.headers.set('User-Agent', 'JiemeiQR-Windows/$currentVersion');
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('聚合节点读取失败：HTTP ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final part in response) {
        bytes.addAll(part);
        if (bytes.length > 1048576) {
          throw const FormatException('聚合站信息过大');
        }
      }
      return utf8.decode(bytes);
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }

  Future<List<dynamic>> _getReleases(Uri first) async {
    if (jsonLoader != null) return jsonLoader!(first);
    final client = (clientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 12);
    final deadline =
        Timer(const Duration(seconds: 14), () => client.close(force: true));
    try {
      final releases = <dynamic>[];
      for (var page = 1; page <= 15; page++) {
        final request = await client.getUrl(page == 1
            ? first
            : first.replace(
                queryParameters: {...first.queryParameters, 'page': '$page'}));
        request.headers.set('User-Agent', 'JiemeiQR-Windows/$currentVersion');
        request.headers.set('Accept', 'application/vnd.github+json');
        request.headers.set('Cache-Control', 'no-cache');
        final response =
            await request.close().timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          throw HttpException(response.statusCode == 403
              ? '版本接口被限流或拒绝访问，请稍后重试或手动换源'
              : '检查失败：HTTP ${response.statusCode}');
        }
        final chunks =
            await response.timeout(const Duration(seconds: 20)).toList();
        final bytes = chunks.expand((c) => c).toList();
        if (bytes.length > 4194304) throw const FormatException('更新信息过大');
        final text = utf8.decode(bytes);
        if (text.trimLeft().startsWith('<')) {
          throw const FormatException('版本接口返回了网页，不是更新信息');
        }
        final data = jsonDecode(text);
        if (data is! List) throw const FormatException('更新信息无效');
        releases.addAll(data);
        if (first.toString().contains('windows-update.json') ||
            selectWindowsRelease(data) != null ||
            data.length < 20) {
          break;
        }
      }
      return releases;
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }

  Future<File> download(
      WindowsRelease release, ValueChanged<double> progress) async {
    cancelDownload();
    final operation = _DownloadOperation();
    _downloadOperation = operation;
    lastRoute = lastDownloadRoute = activeDownloadRoute = null;
    try {
      // Cancellation also owns the asynchronous preference-loading phase.
      await operation.wait(loadLines());
      operation.ensureActive();
      final prefix = await operation.wait(_resolveSource());
      final uri = ['github.com', 'api.github.com', 'raw.githubusercontent.com']
              .contains(release.url.host)
          ? windowsSourceRoute(prefix, release.url)
          : release.url;
      if (uri.host != release.url.host && release.digest == null) {
        throw const FormatException('缺少官方SHA256，不能通过加速源下载');
      }
      activeDownloadRoute = uri.host;
      progress(0);
      final file = await _downloadFrom(release, progress, uri, operation);
      operation.ensureActive();
      lastRoute = lastDownloadRoute = uri.host;
      return file;
    } finally {
      if (identical(operation, _downloadOperation)) activeDownloadRoute = null;
    }
  }

  Future<File> _downloadFrom(
      WindowsRelease release,
      ValueChanged<double> progress,
      Uri uri,
      _DownloadOperation operation) async {
    final directory = downloadDirectory == null
        ? Directory('${(await appDocumentsDirectory()).path}/updates')
        : await downloadDirectory!();
    await directory.create(recursive: true);
    final temporary = await directory.createTemp('.download-');
    final part = File('${temporary.path}/update.part');
    final client = (clientFactory?.call() ?? HttpClient())
      ..connectionTimeout = const Duration(seconds: 15);
    operation.client = client;
    // Bound this source without probing or silently switching to other sources.
    final deadline = Timer(downloadTimeout, () => client.close(force: true));
    try {
      operation.ensureActive();
      final request = await operation.wait(client.getUrl(uri));
      request.headers.set('User-Agent', 'JiemeiQR-Windows/$currentVersion');
      final response = await operation
          .wait(request.close())
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HttpException('下载失败：HTTP ${response.statusCode}');
      }
      var received = 0;
      final sink = part.openWrite();
      try {
        final chunks = StreamIterator<List<int>>(
            response.timeout(const Duration(seconds: 30)));
        try {
          while (await operation.wait(chunks.moveNext())) {
            operation.ensureActive();
            final chunk = chunks.current;
            received += chunk.length;
            if (received > release.size) throw const FormatException('更新包大小不符');
            sink.add(chunk);
            progress(received / release.size);
          }
        } finally {
          await chunks.cancel();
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
      operation.ensureActive();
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
    } on Object {
      operation.ensureActive();
      rethrow;
    } finally {
      deadline.cancel();
      client.close(force: true);
      await temporary.delete(recursive: true);
    }
  }

  Future<void> upgrade(WindowsRelease release, ValueChanged<double> progress,
      {VoidCallback? onInstalling}) async {
    if (compareWindowsVersions(release.version, currentVersion) <= 0) {
      throw const FormatException('不能自动安装相同或更旧版本');
    }
    if (release.digest == null) {
      throw const FormatException('缺少官方SHA256校验，不能自动覆盖程序');
    }
    final package = await download(release, progress);
    _downloadOperation?.ensureActive();
    onInstalling?.call();
    await (installPackage ?? WindowsUpdateInstaller().install)(
        package, release.version, release.digest!);
    (quitApplication ?? () => exit(0))();
  }

  Future<void> open(String target) async {
    if (openExternal != null) return openExternal!(target);
    await Process.start('explorer.exe', [target],
        mode: ProcessStartMode.detached);
  }
}

void validateWindowsArchive(List<int> bytes) {
  decodeWindowsUpdateArchive(bytes);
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
    } catch (e) {
      if (!_disposed) {
        error = e is FormatException
            ? e.message
            : e is HttpException
                ? e.message
                : '检查更新失败，请检查网络后重试';
      }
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
  bool changingLine = false, downloading = false, installing = false;
  double progress = 0;
  String? error, status;
  Future<void>? _pending;
  bool _closing = false;
  void _close() {
    if (installing) return;
    _closing = true;
    widget.controller.service.cancelDownload();
    Navigator.pop(context);
  }

  Future<void> _start() async {
    final c = widget.controller;
    if (!c.hasUpdate || downloading || installing) return;
    setState(() {
      downloading = true;
      error = null;
      status = null;
      progress = 0;
    });
    try {
      await c.service.upgrade(c.release!, (v) {
        if (mounted) setState(() => progress = v);
      }, onInstalling: () {
        if (mounted) setState(() => installing = true);
      });
    } on WindowsUpdateCancelled {
      if (mounted) {
        setState(() {
          status = '已取消，可重新下载';
          progress = 0;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '未能更新，旧程序未退出，请换源或重试');
    } finally {
      if (mounted) {
        setState(() {
          downloading = false;
          installing = false;
        });
      }
    }
  }

  Future<void> _change(String value) async {
    final resume = downloading;
    setState(() {
      changingLine = true;
      error = null;
    });
    try {
      if (resume) {
        widget.controller.service.cancelDownload();
        await _pending;
      }
      if (!mounted || _closing) return;
      await widget.controller.service.setLine(value);
      if (mounted) setState(() {});
      if (resume && mounted) {
        _pending = _start();
      } else {
        await widget.controller.check();
      }
    } catch (_) {
      if (mounted) setState(() => error = '换源失败，请重试');
    } finally {
      if (mounted) setState(() => changingLine = false);
    }
  }

  @override
  void dispose() {
    widget.controller.service.cancelDownload();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        return PopScope(
            canPop: !installing,
            child: AlertDialog(
                title: Row(children: [
                  const Expanded(child: Text('程序更新')),
                  IconButton(
                      key: const ValueKey('windows-update-close'),
                      tooltip: '关闭更新窗口',
                      onPressed: installing ? null : _close,
                      icon: const Icon(Icons.close, size: 20))
                ]),
                content: SizedBox(
                    width: 480,
                    child: SingleChildScrollView(
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          Text('当前 ${c.service.currentVersion}'),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<String>(
                              key: const ValueKey('windows-update-line'),
                              initialValue: c.service.selectedPrefix,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: '更新源'),
                              items: [
                                for (final line in c.service.lines)
                                  DropdownMenuItem(
                                      value: line.prefix,
                                      child: Text(line.name,
                                          overflow: TextOverflow.ellipsis))
                              ],
                              onChanged:
                                  installing || changingLine || c.checking
                                      ? null
                                      : (v) {
                                          if (v != null) _change(v);
                                        }),
                          Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                  key: const ValueKey('windows-manage-lines'),
                                  onPressed: installing ||
                                          downloading ||
                                          changingLine ||
                                          c.checking
                                      ? null
                                      : () async {
                                          final saved = await showDialog<bool>(
                                              context: context,
                                              builder: (_) =>
                                                  WindowsUpdateLinesDialog(
                                                      service: c.service));
                                          if (mounted && saved == true) {
                                            setState(() {});
                                            await c.check();
                                          }
                                        },
                                  child: const Text('管理源'))),
                          if (c.service.lastCheckRoute != null)
                            Text('检查源：${c.service.lastCheckRoute}'),
                          if (c.service.activeDownloadRoute != null)
                            Text('下载源：${c.service.activeDownloadRoute}'),
                          const SizedBox(height: 8),
                          Text(c.checking
                              ? '检查中…'
                              : c.hasUpdate
                                  ? '发现新版本 ${c.release!.version}'
                                  : c.error ?? '当前已是最新版本'),
                          if (c.hasUpdate) ...[
                            const SizedBox(height: 12),
                            Text(c.release!.notes.isEmpty
                                ? '暂无更新说明'
                                : c.release!.notes),
                            const SizedBox(height: 12),
                            const Text('保存编辑后再更新；完成后自动重启，业务数据保留。')
                          ],
                          if (downloading) ...[
                            const SizedBox(height: 12),
                            LinearProgressIndicator(value: progress),
                            Text(installing
                                ? '正在安装，请勿退出…'
                                : '下载 ${(progress * 100).toStringAsFixed(0)}%')
                          ],
                          if (status != null) Text(status!),
                          if (error != null)
                            Text(error!,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                        ]))),
                actions: [
                  if (downloading)
                    TextButton(
                        onPressed: installing ? null : _close,
                        child: const Text('取消并关闭')),
                  TextButton(
                      key: const ValueKey('windows-update-cancel'),
                      onPressed: installing
                          ? null
                          : downloading
                              ? () => c.service.cancelDownload()
                              : _close,
                      child: Text(downloading ? '取消下载' : '关闭')),
                  if (!downloading)
                    TextButton(
                        onPressed: c.checking || changingLine ? null : c.check,
                        child: const Text('检查更新')),
                  if (c.hasUpdate && !downloading)
                    FilledButton(
                        key: const ValueKey('windows-update-start'),
                        onPressed: c.checking || changingLine
                            ? null
                            : () {
                                _pending = _start();
                              },
                        child: const Text('更新')),
                ]));
      });
}

class WindowsUpdateLinesDialog extends StatefulWidget {
  const WindowsUpdateLinesDialog({super.key, required this.service});
  final WindowsUpdateService service;
  @override
  State<WindowsUpdateLinesDialog> createState() =>
      _WindowsUpdateLinesDialogState();
}

class _WindowsUpdateLinesDialogState extends State<WindowsUpdateLinesDialog> {
  late final List<WindowsUpdateLine> draft = widget.service.lines.toList();
  bool saving = false;
  String? error;
  String? testing;
  final tested = <String, String>{};
  Future<void> testLine(WindowsUpdateLine line) async {
    setState(() {
      testing = line.id;
      tested.remove(line.id);
    });
    try {
      final result = await widget.service.probeLine(line);
      if (mounted) {
        setState(() =>
            tested[line.id] = '检测通过 · ${result.version} · ${result.host}');
      }
    } catch (e) {
      if (mounted) {
        setState(() => tested[line.id] = e is FormatException
            ? e.message
            : e is HttpException
                ? e.message
                : '检测失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => testing = null);
    }
  }

  void reorder(int from, int to) => setState(() {
        if (to > from) to--;
        draft.insert(to, draft.removeAt(from));
      });
  Future<void> edit(WindowsUpdateLine? line) async {
    final name = TextEditingController(text: line?.name ?? ''),
        prefix = TextEditingController(text: line?.prefix ?? '');
    String? message;
    final result = await showDialog<WindowsUpdateLine>(
        context: context,
        builder: (c) => StatefulBuilder(
            builder: (c, update) => AlertDialog(
                    title: Text(line == null ? '添加线路' : '编辑线路'),
                    content: SizedBox(
                        width: 420,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          TextField(
                              key: const ValueKey('line-name'),
                              controller: name,
                              decoration:
                                  const InputDecoration(labelText: '名称')),
                          const SizedBox(height: 12),
                          TextField(
                              key: const ValueKey('line-prefix'),
                              controller: prefix,
                              decoration: InputDecoration(
                                  labelText: 'HTTPS加速前缀（留空为直连）',
                                  errorText: message)),
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c),
                          child: const Text('取消')),
                      FilledButton(
                          key: const ValueKey('line-editor-save'),
                          onPressed: () {
                            try {
                              final value = WindowsUpdateLine(
                                  id: line?.id ??
                                      'line-${DateTime.now().microsecondsSinceEpoch}',
                                  name: name.text,
                                  prefix: prefix.text);
                              final normalized =
                                  WindowsUpdateService._validateLines([
                                for (final x in draft)
                                  if (x.id != line?.id) x,
                                value
                              ]);
                              Navigator.pop(c, normalized.last);
                            } on FormatException catch (e) {
                              update(() => message = e.message);
                            }
                          },
                          child: const Text('确定'))
                    ])));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    name.dispose();
    prefix.dispose();
    if (result != null && mounted) {
      setState(() {
        tested.remove(result.id);
        final i = draft.indexWhere((x) => x.id == result.id);
        if (i < 0) {
          draft.add(result);
        } else {
          draft[i] = result;
        }
      });
    }
  }

  Future<void> remove(WindowsUpdateLine line) async {
    if (draft.length == 1) {
      setState(() => error = '至少保留一条线路');
      return;
    }
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) =>
            AlertDialog(title: Text('删除线路“${line.name}”？'), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('删除'))
            ]));
    if (mounted && yes == true) {
      setState(() {
        tested.remove(line.id);
        draft.removeWhere((x) => x.id == line.id);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !saving,
      child: AlertDialog(
          title: const Text('更新线路'),
          content: SizedBox(
              width: 540,
              height: (MediaQuery.sizeOf(context).height - 220).clamp(160, 420),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      const Expanded(child: Text('使用排序第一源，失败时手动换源')),
                      IconButton(
                          key: const ValueKey('line-add'),
                          tooltip: '添加线路',
                          onPressed: saving ? null : () => edit(null),
                          icon: const Icon(Icons.add))
                    ]),
                    if (error != null)
                      Text(error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    Expanded(
                        child: ReorderableListView.builder(
                            buildDefaultDragHandles: false,
                            itemCount: draft.length,
                            onReorder: saving ? (_, __) {} : reorder,
                            itemBuilder: (c, i) {
                              final line = draft[i];
                              return Material(
                                  key: ValueKey('line-row-${line.id}'),
                                  color: Colors.transparent,
                                  child: ListTile(
                                      contentPadding: EdgeInsets.zero,
                                      leading: ReorderableDragStartListener(
                                          index: i,
                                          enabled: !saving,
                                          child: Tooltip(
                                              message: '拖动调整优先级',
                                              child: Padding(
                                                  padding:
                                                      const EdgeInsets.all(8),
                                                  child: Icon(Icons.drag_handle,
                                                      key: ValueKey(
                                                          'line-drag-${line.id}'))))),
                                      title: Text('${i + 1}. ${line.name}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      subtitle: Text(
                                          tested[line.id] ??
                                              (line.prefix.isEmpty
                                                  ? 'GitHub直连'
                                                  : line.prefix),
                                          maxLines: tested.containsKey(line.id)
                                              ? 2
                                              : 1,
                                          overflow: TextOverflow.ellipsis),
                                      trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                                key: ValueKey(
                                                    'line-test-${line.id}'),
                                                tooltip: '检测线路',
                                                onPressed:
                                                    saving || testing != null
                                                        ? null
                                                        : () => testLine(line),
                                                icon: testing == line.id
                                                    ? const SizedBox(
                                                        width: 18,
                                                        height: 18,
                                                        child:
                                                            CircularProgressIndicator(
                                                                strokeWidth: 2))
                                                    : const Icon(
                                                        Icons.network_check,
                                                        size: 18)),
                                            IconButton(
                                                tooltip: '上移线路',
                                                onPressed: saving || i == 0
                                                    ? null
                                                    : () => reorder(i, i - 1),
                                                icon: const Icon(
                                                    Icons.arrow_upward,
                                                    size: 16)),
                                            IconButton(
                                                tooltip: '下移线路',
                                                onPressed: saving ||
                                                        i == draft.length - 1
                                                    ? null
                                                    : () => reorder(i, i + 2),
                                                icon: const Icon(
                                                    Icons.arrow_downward,
                                                    size: 16)),
                                            IconButton(
                                                key: ValueKey(
                                                    'line-edit-${line.id}'),
                                                tooltip: '编辑线路',
                                                onPressed: saving
                                                    ? null
                                                    : () => edit(line),
                                                icon: const Icon(
                                                    Icons.edit_outlined,
                                                    size: 18)),
                                            IconButton(
                                                key: ValueKey(
                                                    'line-delete-${line.id}'),
                                                tooltip: '删除线路',
                                                onPressed: saving
                                                    ? null
                                                    : () => remove(line),
                                                icon: const Icon(
                                                    Icons.delete_outline,
                                                    size: 18)),
                                          ])));
                            }))
                  ])),
          actions: [
            TextButton(
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('取消')),
            TextButton(
                onPressed: saving
                    ? null
                    : () async {
                        final yes = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                                    title: const Text('恢复默认线路？'),
                                    actions: [
                                      TextButton(
                                          onPressed: () =>
                                              Navigator.pop(c, false),
                                          child: const Text('取消')),
                                      FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(c, true),
                                          child: const Text('恢复'))
                                    ]));
                        if (mounted && yes == true) {
                          setState(() {
                            draft
                              ..clear()
                              ..addAll(WindowsUpdateService.defaultLines());
                          });
                        }
                      },
                child: const Text('恢复默认')),
            FilledButton(
                key: const ValueKey('line-manager-save'),
                onPressed: saving
                    ? null
                    : () async {
                        setState(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await widget.service.setLines(draft);
                          if (context.mounted) Navigator.pop(context, true);
                        } catch (_) {
                          if (mounted) setState(() => error = '线路保存失败，请重试');
                        } finally {
                          if (mounted) setState(() => saving = false);
                        }
                      },
                child: Text(saving ? '保存中…' : '保存'))
          ]));
}
