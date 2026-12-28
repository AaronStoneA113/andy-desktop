import 'package:flutter_test/flutter_test.dart';
import 'package:andy/services/local_tools.dart';
import 'package:andy/services/web_search_service.dart';

void main() {
  group('LocalTools', () {
    test('splitArgs handles quotes and escapes', () {
      expect(
        LocalTools.splitArgs('rg "hello world" lib/services'),
        ['rg', 'hello world', 'lib/services'],
      );
      expect(LocalTools.splitArgs("git status --short"), [
        'git',
        'status',
        '--short',
      ]);
    });

    test('isAllowedRtkArgs enforces read-only allowlist', () {
      expect(LocalTools.isAllowedRtkArgs(['gain']), isTrue);
      expect(LocalTools.isAllowedRtkArgs(['git', 'status', '--short']), isTrue);
      expect(LocalTools.isAllowedRtkArgs(['git', 'diff', '--stat']), isTrue);
      expect(LocalTools.isAllowedRtkArgs(['git', 'push']), isFalse);
      expect(LocalTools.isAllowedRtkArgs(['docker', 'rm', '-f', 'x']), isFalse);
      expect(LocalTools.isAllowedRtkArgs([]), isFalse);
    });

    test('resolveWithinWorkspace blocks traversal outside cwd', () {
      expect(
        LocalTools.resolveWithinWorkspace('/tmp/proj', 'lib/main.dart'),
        '/tmp/proj/lib/main.dart',
      );
      expect(
        LocalTools.resolveWithinWorkspace('/tmp/proj', '.'),
        '/tmp/proj',
      );
      expect(
        LocalTools.resolveWithinWorkspace('/tmp/proj', '../../etc/passwd'),
        isNull,
      );
      expect(
        LocalTools.resolveWithinWorkspace('/tmp/proj', '/etc/passwd'),
        isNull,
      );
    });

    test('formatCodeburnSummary parses codeburn overview JSON', () {
      final summary = LocalTools.formatCodeburnSummary({
        'overview': {
          'sessions': 4,
          'calls': 351,
          'cacheHitPercent': 94.4,
          'tokens': {
            'input': 1000,
            'output': 200,
            'cacheRead': 5000,
          },
        },
      }, provider: 'antigravity');
      expect(summary, contains('sessions `4`'));
      expect(summary, contains('calls `351`'));
      expect(summary, contains('in `1000`'));
      expect(summary, contains('out `200`'));
      expect(summary, contains('cache `5000`'));
      expect(summary, contains('hit `94.4%`'));
    });

    test('stripAnsi removes ANSI color sequences', () {
      expect(LocalTools.stripAnsi('\x1B[32mOK\x1B[0m done'), 'OK done');
    });
  });

  group('WebSearchService Scrapling integration', () {
    test('prefers Scrapling markdown when available', () async {
      final svc = WebSearchService(
        scraplingHandler: (uri) async => '# Clean Markdown\nFrom ${uri.host}',
        getHandler: (uri) async => '<html><body>Fallback</body></html>',
      );
      final text = await svc.fetchPageText('https://example.com/post');
      expect(text, '# Clean Markdown\nFrom example.com');
    });

    test('falls back to Dart HTTP stripHtml when Scrapling returns null', () async {
      final svc = WebSearchService(
        scraplingHandler: (uri) async => null,
        getHandler: (uri) async => '<html><body><p>Fallback text</p></body></html>',
      );
      final text = await svc.fetchPageText('https://example.com/post');
      expect(text, 'Fallback text');
    });

    test('blocks private URLs before calling Scrapling', () async {
      var called = false;
      final svc = WebSearchService(
        scraplingHandler: (uri) async {
          called = true;
          return 'should not happen';
        },
      );
      await expectLater(
        svc.fetchPageText('http://127.0.0.1:8080/secret'),
        throwsArgumentError,
      );
      expect(called, isFalse);
    });
  });
}
