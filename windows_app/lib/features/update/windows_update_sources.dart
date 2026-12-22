/// Providers use different public interfaces; a landing page is not a proxy.
const windowsChannelUrl =
    'https://raw.githubusercontent.com/Booyong/JIEMEI/main/windows-update.json';

bool windowsSourceUsesChannel(String prefix) => {
      'githubcdn.com',
      'download.githubcdn.com',
      'githubproxy.cc',
      'cdn.akaere.online',
      'github.akams.cn'
    }.contains(Uri.tryParse(prefix)?.host);

Uri windowsSourceRoute(String prefix, Uri target) {
  if (prefix.isEmpty) return target;
  final host = Uri.parse(prefix).host;
  if (host == 'githubcdn.com' || host == 'download.githubcdn.com') {
    return Uri.https('download.githubcdn.com', '', {'url': target.toString()});
  }
  return Uri.parse('$prefix$target');
}

List<String> windowsAggregateNodes(String text) {
  final values = <String>{};
  for (final match
      in RegExp('label:"contribute",value:"([^"]+)"').allMatches(text)) {
    final host = match[1]!;
    if (host.contains('.') &&
        RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(host) &&
        !RegExp(r'^[0-9.]+$').hasMatch(host) &&
        !host.endsWith('.local') &&
        !host.endsWith('.localhost') &&
        host != 'github.akams.cn') {
      values.add('https://$host/');
    }
  }
  return values.take(32).toList();
}

Future<String> resolveWindowsSource(
    String prefix, Future<String> Function(Uri) read) async {
  if (Uri.tryParse(prefix)?.host != 'github.akams.cn') return prefix;
  final home = Uri.parse('https://github.akams.cn/');
  final html = await read(home);
  final embedded = windowsAggregateNodes(html);
  String choose(List<String> nodes) =>
      nodes.firstWhere((n) => windowsSourceUsesChannel(n),
          orElse: () => nodes.first);
  // Prefer a published node with a supported interface; do not speed-rank,
  // invent a host, or silently switch to another saved source.
  if (embedded.isNotEmpty) return choose(embedded);
  final scripts = RegExp('src="([^"]+[.]js)"')
      .allMatches(html)
      .map((m) => home.resolve(m[1]!))
      .where((u) =>
          u.scheme == 'https' &&
          u.host == home.host &&
          u.userInfo.isEmpty &&
          u.path.startsWith('/_next/static/chunks/'))
      .toSet()
      .take(12)
      .toList();
  final bodies = await Future.wait(scripts.map((u) async {
    try {
      return await read(u);
    } catch (_) {
      return '';
    }
  }));
  for (final body in bodies) {
    final nodes = windowsAggregateNodes(body);
    if (nodes.isNotEmpty) return choose(nodes);
  }
  throw const FormatException('聚合站未提供可用节点，未切换其他更新源');
}
