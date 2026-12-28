import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'local_tools.dart';

class WebSearchResult {
  const WebSearchResult({
    required this.title,
    required this.url,
    required this.snippet,
  });

  final String title;
  final String url;
  final String snippet;
}

typedef WebGetHandler = Future<String> Function(Uri uri);
typedef ScraplingFetchHandler = Future<String?> Function(Uri uri);

class WebSearchService {
  WebSearchService({
    WebGetHandler? getHandler,
    ScraplingFetchHandler? scraplingHandler,
  })  : _getHandler = getHandler,
        _scraplingHandler = scraplingHandler;

  final WebGetHandler? _getHandler;
  final ScraplingFetchHandler? _scraplingHandler;

  static bool _isPublicIpv4Bytes(List<int> b) {
    if (b.length != 4) return false;
    if (b[0] == 0 || b[0] == 10 || b[0] == 127) return false;
    if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return false;
    if (b[0] == 169 && b[1] == 254) return false;
    if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return false;
    if (b[0] == 192 && b[1] == 168) return false;
    if (b[0] >= 224) return false;
    return true;
  }

  static bool isPublicAddress(InternetAddress ip) {
    if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return false;
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
      return _isPublicIpv4Bytes(b);
    }
    if (ip.type == InternetAddressType.IPv6 && b.length == 16) {
      final isUnspecified = b.every((byte) => byte == 0);
      if (isUnspecified) return false;
      if ((b[0] & 0xfe) == 0xfc) return false;
      if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return false;
      final isIpv4Mapped = b.sublist(0, 10).every((byte) => byte == 0) &&
          b[10] == 0xff &&
          b[11] == 0xff;
      if (isIpv4Mapped) {
        return _isPublicIpv4Bytes(b.sublist(12, 16));
      }
      return true;
    }
    return false;
  }

  static bool isPublicHttpUrl(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    var host = uri.host.toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.isEmpty) return false;
    if (host == 'localhost' ||
        host.endsWith('.local') ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '0.0.0.0') {
      return false;
    }
    final ip = InternetAddress.tryParse(host);
    if (ip != null && !isPublicAddress(ip)) return false;
    return true;
  }

  static Future<bool> resolvesToPublicAddress(Uri uri) async {
    if (!isPublicHttpUrl(uri)) return false;
    var host = uri.host.toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final parsed = InternetAddress.tryParse(host);
    if (parsed != null) return isPublicAddress(parsed);
    try {
      final addresses = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 4));
      if (addresses.isEmpty) return false;
      return addresses.every(isPublicAddress);
    } catch (_) {
      return false;
    }
  }

  static bool needsWebContext(String prompt) {
    final lower = prompt.toLowerCase();
    if (RegExp(r'https?://\S+').hasMatch(lower)) return true;
    const triggers = [
      'search the web',
      'search online',
      'look up ',
      'latest ',
      'today ',
      'current price',
      'news about',
      'release notes',
    ];
    return triggers.any(lower.contains);
  }

  static Uri? extractFirstUrl(String text) {
    final m = RegExp(r'https?://[^\s<>")\]]+').firstMatch(text);
    if (m == null) return null;
    final uri = Uri.tryParse(m.group(0)!);
    if (uri == null || !isPublicHttpUrl(uri)) return null;
    return uri;
  }

  Future<String> _get(Uri uri) async {
    final handler = _getHandler;
    if (handler != null) return handler(uri);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      var current = uri;
      for (var hop = 0; hop <= 5; hop++) {
        if (!await resolvesToPublicAddress(current)) {
          throw const HttpException('Blocked non-public or unsupported URL');
        }
        final req = await client.getUrl(current);
        req.followRedirects = false;
        req.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (X11; Linux x86_64) AndyDesktop/1.0',
        );
        final res = await req.close().timeout(const Duration(seconds: 8));
        if (res.isRedirect &&
            res.headers.value(HttpHeaders.locationHeader) != null) {
          await res.drain<void>();
          if (hop == 5) {
            throw HttpException('Too many redirects', uri: current);
          }
          final loc = res.headers.value(HttpHeaders.locationHeader)!;
          current = current.resolve(loc);
          continue;
        }
        if (res.statusCode < 200 || res.statusCode >= 400) {
          throw HttpException('HTTP ${res.statusCode}', uri: current);
        }
        final chunks = <int>[];
        const maxBytes = 512 * 1024;
        await for (final chunk in res) {
          final remaining = maxBytes - chunks.length;
          if (remaining <= 0) break;
          if (chunk.length <= remaining) {
            chunks.addAll(chunk);
          } else {
            chunks.addAll(chunk.sublist(0, remaining));
            break;
          }
        }
        return utf8.decode(chunks, allowMalformed: true);
      }
      throw HttpException('Too many redirects', uri: current);
    } finally {
      client.close(force: true);
    }
  }

  Future<List<WebSearchResult>> search(
    String query, {
    int maxResults = 5,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final uri = Uri.https('html.duckduckgo.com', '/html/', {'q': trimmed});
    final html = await _get(uri);
    return parseDuckDuckGoHtml(html, maxResults: maxResults);
  }

  Future<String?> _fetchWithScrapling(Uri uri) async {
    final handler = _scraplingHandler;
    if (handler != null) return handler(uri);
    if (_getHandler != null) return null;
    final bin = await LocalTools.resolveBinary('scrapling');
    if (bin == null) return null;
    Directory? tmpDir;
    try {
      tmpDir = await Directory.systemTemp.createTemp('andy_scrapling_');
      final outPath = p.join(tmpDir.path, 'page.md');
      final res = await Process.run(
        bin,
        ['extract', 'get', uri.toString(), outPath, '--ai-targeted'],
      ).timeout(const Duration(seconds: 12));
      if (res.exitCode != 0) return null;
      final outFile = File(outPath);
      if (!await outFile.exists()) return null;
      final md = (await outFile.readAsString()).trim();
      return md.isEmpty ? null : md;
    } catch (_) {
      return null;
    } finally {
      if (tmpDir != null) {
        try {
          await tmpDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<Uri> _resolvePublicRedirects(Uri uri, {int maxHops = 5}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      var current = uri;
      for (var hop = 0; hop <= maxHops; hop++) {
        if (!await resolvesToPublicAddress(current)) {
          throw ArgumentError('Blocked non-public or unsupported URL.');
        }
        final req = await client.getUrl(current);
        req.followRedirects = false;
        req.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (X11; Linux x86_64) AndyDesktop/1.0',
        );
        final res = await req.close().timeout(const Duration(seconds: 8));
        final location = res.headers.value(HttpHeaders.locationHeader);
        if (res.isRedirect && location != null) {
          await res.drain<void>();
          if (hop == maxHops) {
            throw HttpException('Too many redirects', uri: current);
          }
          current = current.resolve(location);
          continue;
        }
        await res.drain<void>();
        return current;
      }
      throw HttpException('Too many redirects', uri: current);
    } finally {
      client.close(force: true);
    }
  }

  Future<String> fetchPageText(String url, {int maxChars = 5000}) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !isPublicHttpUrl(uri)) {
      throw ArgumentError('Only public http/https URLs are supported.');
    }
    var targetUri = uri;
    if (_scraplingHandler == null && _getHandler == null) {
      targetUri = await _resolvePublicRedirects(uri);
    }
    final md = await _fetchWithScrapling(targetUri);
    final text =
        (md != null && md.isNotEmpty) ? md : stripHtml(await _get(targetUri));
    return text.length > maxChars ? '${text.substring(0, maxChars)}...' : text;
  }

  static List<WebSearchResult> parseDuckDuckGoHtml(
    String html, {
    int maxResults = 5,
  }) {
    final results = <WebSearchResult>[];
    final linkRe = RegExp(
      r'<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>',
      caseSensitive: false,
    );
    final snippetRe = RegExp(
      r'class="[^"]*result__snippet[^"]*"[^>]*>([\s\S]*?)</(?:a|div)>',
      caseSensitive: false,
    );
    final links = linkRe.allMatches(html).toList();
    final snippets = snippetRe.allMatches(html).toList();
    for (var i = 0; i < links.length && results.length < maxResults; i++) {
      final rawHref = _decodeEntities(links[i].group(1) ?? '');
      final resolved = _unwrapDuckDuckGoUrl(rawHref);
      final title = stripHtml(links[i].group(2) ?? '');
      final snippet = i < snippets.length
          ? stripHtml(snippets[i].group(1) ?? '')
          : '';
      if (title.isEmpty || resolved.isEmpty) continue;
      results.add(
        WebSearchResult(title: title, url: resolved, snippet: snippet),
      );
    }
    return results;
  }

  static String _unwrapDuckDuckGoUrl(String href) {
    final normalized = href.startsWith('//') ? 'https:$href' : href;
    final uri = Uri.tryParse(normalized);
    if (uri == null) return href;
    final uddg = uri.queryParameters['uddg'];
    if (uddg != null && uddg.isNotEmpty) return uddg;
    return normalized;
  }

  static String stripHtml(String html) {
    var out = html.replaceAll(
      RegExp(
        r'<(script|style|noscript|svg)[^>]*>[\s\S]*?</\1>',
        caseSensitive: false,
      ),
      ' ',
    );
    out = out.replaceAll(RegExp(r'<[^>]+>'), ' ');
    out = _decodeEntities(out);
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    return out;
  }

  static String _decodeEntities(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&nbsp;', ' ');
  }

  static String formatSearchContext(
    String query,
    List<WebSearchResult> results,
  ) {
    if (results.isEmpty) return '';
    final buf = StringBuffer('Web search results for "$query":\n');
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      buf.writeln('${i + 1}. ${r.title} (${r.url})');
      if (r.snippet.isNotEmpty) buf.writeln('   ${r.snippet}');
    }
    return buf.toString().trim();
  }
}
