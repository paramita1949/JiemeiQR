/// Providers use different public interfaces; a landing page is not a proxy.
const windowsChannelUrl =
    'https://raw.githubusercontent.com/Booyong/JIEMEI/main/windows-update.json';
const akamsNodesUrl =
    'https://raw.githubusercontent.com/oopsunix/ghproxy-next/main/components/nodes.ts';
const _maxAkamsSourceBytes = 65536;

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
  if (text.length >= _maxAkamsSourceBytes) return const [];
  final table = RegExp(
    r'export\s+const\s+PROXY_NODES\b[^=]*=\s*\[([\s\S]*?)\]\s*;',
  ).firstMatch(text)?.group(1);
  if (table == null) return const [];
  final values = <String>{};
  for (final match
      in RegExp(r'''\bvalue\s*:\s*["']([^"'\r\n]+)["']''').allMatches(table)) {
    final host = match[1]!;
    if (RegExp(r'^[^\s/:@?#\\]+$').hasMatch(host)) {
      final uri = Uri.tryParse('https://$host/');
      if (uri == null ||
          uri.host.length > 253 ||
          uri.host.split('.').length < 2 ||
          uri.host.split('.').any((label) =>
              !RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$')
                  .hasMatch(label)) ||
          !RegExp(r'^(?:[a-zA-Z]{2,63}|xn--[a-zA-Z0-9-]+)$')
              .hasMatch(uri.host.split('.').last) ||
          RegExp(r'(?:^|\.)(?:localhost|local|internal|lan|home|github\.com|githubusercontent\.com)$')
              .hasMatch(uri.host) ||
          uri.host == 'github.akams.cn' ||
          uri.host == 'ghfast.top') {
        continue;
      }
      values.add(uri.toString());
    }
  }
  return values.take(32).toList();
}

Future<String> resolveWindowsSource(
    String prefix, Future<String> Function(Uri) read) async {
  if (Uri.tryParse(prefix)?.host != 'github.akams.cn') return prefix;
  final nodes = await read(Uri.parse(akamsNodesUrl));
  String choose(List<String> nodes) =>
      nodes.firstWhere((n) => windowsSourceUsesChannel(n),
          orElse: () => nodes.first);
  final parsed = windowsAggregateNodes(nodes);
  if (parsed.isNotEmpty) {
    return choose(parsed);
  }
  throw const FormatException('聚合站未提供可用节点，未切换其他更新源');
}
