import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_config.dart';

class LocalToolResult {
  const LocalToolResult({
    required this.ok,
    required this.output,
    this.binaryPath,
  });

  final bool ok;
  final String output;
  final String? binaryPath;
}

class LocalTools {
  static final RegExp _ansiEscape = RegExp(r'\x1B\[[0-9;]*[A-Za-z]');

  static const Set<String> allowedRtkSubcommands = {
    'gain',
    'ls',
    'tree',
    'find',
    'read',
    'smart',
    'json',
    'deps',
    'wc',
    'summary',
    'grep',
    'rg',
  };

  static const Set<String> allowedRtkGitSubcommands = {
    'status',
    'diff',
    'log',
    'show',
  };

  static String stripAnsi(String input) => input.replaceAll(_ansiEscape, '');

  static String truncate(String input, int maxChars) {
    final clean = stripAnsi(input).trim();
    if (clean.length <= maxChars) return clean;
    return '${clean.substring(0, maxChars)}\n... (truncated)';
  }

  static Future<String?> resolveBinary(String name) async {
    final home = AppConfig.homeDir;
    final names = Platform.isWindows
        ? <String>['$name.exe', '$name.cmd', name]
        : <String>[name];
    final candidates = <String>[
      for (final n in names) ...[
        p.join(home, '.local', 'bin', n),
        p.join(home, '.cargo', 'bin', n),
      ],
      if (!Platform.isWindows) ...[
        if (Platform.isMacOS) '/opt/homebrew/bin/$name',
        '/usr/local/bin/$name',
        '/usr/bin/$name',
      ],
    ];

    final nvmNodeDir = Directory(p.join(home, '.nvm', 'versions', 'node'));
    if (!Platform.isWindows && await nvmNodeDir.exists()) {
      try {
        final versions = await nvmNodeDir
            .list()
            .where((e) => e is Directory)
            .cast<Directory>()
            .toList();
        versions.sort((a, b) => b.path.compareTo(a.path));
        for (final v in versions) {
          candidates.add(p.join(v.path, 'bin', name));
        }
      } catch (_) {}
    }

    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }

    try {
      final lookup = Platform.isWindows ? 'where' : 'which';
      final res = await Process.run(lookup, [name]);
      if (res.exitCode == 0) {
        final found = (res.stdout as String)
            .split(RegExp(r'\r?\n'))
            .map((s) => s.trim())
            .firstWhere((s) => s.isNotEmpty, orElse: () => '');
        if (found.isNotEmpty) return found;
      }
    } catch (_) {}
    return null;
  }

  static bool isAllowedRtkArgs(List<String> args) {
    if (args.isEmpty) return false;
    final cmd = args.first.toLowerCase();
    if (cmd == 'git') {
      return args.length >= 2 &&
          allowedRtkGitSubcommands.contains(args[1].toLowerCase());
    }
    return allowedRtkSubcommands.contains(cmd);
  }

  static List<String> splitArgs(String raw) {
    final args = <String>[];
    final buf = StringBuffer();
    String? quote;
    var escaping = false;

    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (escaping) {
        buf.write(ch);
        escaping = false;
        continue;
      }
      if (ch == '\\' && quote != "'") {
        escaping = true;
        continue;
      }
      if (quote != null) {
        if (ch == quote) {
          quote = null;
        } else {
          buf.write(ch);
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
        continue;
      }
      if (ch.trim().isEmpty) {
        if (buf.isNotEmpty) {
          args.add(buf.toString());
          buf.clear();
        }
        continue;
      }
      buf.write(ch);
    }
    if (buf.isNotEmpty) args.add(buf.toString());
    return args;
  }

  static String _resolveExistingRealPath(String path) {
    var current = p.normalize(p.absolute(path));
    final trailing = <String>[];
    while (true) {
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        try {
          final real = File(current).resolveSymbolicLinksSync();
          return trailing.isEmpty
              ? real
              : p.normalize(p.joinAll([real, ...trailing.reversed]));
        } catch (_) {
          return path;
        }
      }
      final parent = p.dirname(current);
      if (parent == current) return path;
      trailing.add(p.basename(current));
      current = parent;
    }
  }

  static String? resolveWithinWorkspace(String cwd, String rawTarget) {
    final base = p.normalize(p.absolute(cwd));
    final trimmed = rawTarget.trim().isEmpty ? '.' : rawTarget.trim();
    final resolved = p.normalize(
      p.isAbsolute(trimmed) ? trimmed : p.join(base, trimmed),
    );
    if (resolved != base && !p.isWithin(base, resolved)) {
      return null;
    }
    final realBase = _resolveExistingRealPath(base);
    final realResolved = _resolveExistingRealPath(resolved);
    if (realResolved == realBase || p.isWithin(realBase, realResolved)) {
      return resolved;
    }
    return null;
  }

  static Future<LocalToolResult> runRtk(
    List<String> args, {
    required String cwd,
    Duration timeout = const Duration(seconds: 20),
    int maxChars = 4000,
  }) async {
    final bin = await resolveBinary('rtk');
    if (bin == null) {
      return const LocalToolResult(
        ok: false,
        output: '`rtk` is not installed in `~/.local/bin/` or `PATH`.',
      );
    }
    if (!isAllowedRtkArgs(args)) {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output:
            'Blocked `/rtk` subcommand. Allowed: `${allowedRtkSubcommands.join(', ')}`, or `git ${allowedRtkGitSubcommands.join('/')}`.',
      );
    }
    try {
      final res = await Process.run(
        bin,
        args,
        workingDirectory: cwd,
      ).timeout(timeout);
      final stdout = (res.stdout as String).trim();
      final stderr = (res.stderr as String).trim();
      final combined = stdout.isNotEmpty ? stdout : stderr;
      return LocalToolResult(
        ok: res.exitCode == 0,
        binaryPath: bin,
        output: truncate(
          combined.isEmpty ? '(no output)' : combined,
          maxChars,
        ),
      );
    } catch (e) {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output: 'Failed to run `rtk`: $e',
      );
    }
  }

  static Future<LocalToolResult> runSkylosScan(
    String rawTarget, {
    required String cwd,
    Duration timeout = const Duration(seconds: 45),
    int maxChars = 6000,
  }) async {
    final bin = await resolveBinary('skylos');
    if (bin == null) {
      return const LocalToolResult(
        ok: false,
        output: '`skylos` is not installed in `~/.local/bin/` or `PATH`.',
      );
    }
    final target = resolveWithinWorkspace(cwd, rawTarget);
    if (target == null) {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output: 'Blocked path outside workspace: `$rawTarget`.',
      );
    }
    try {
      final res = await Process.run(
        bin,
        [target, '-a'],
        workingDirectory: cwd,
      ).timeout(timeout);
      final stdout = (res.stdout as String).trim();
      final stderr = (res.stderr as String).trim();
      final combined = [
        if (stdout.isNotEmpty) stdout,
        if (stderr.isNotEmpty && stdout.isEmpty) stderr,
      ].join('\n');
      return LocalToolResult(
        ok: res.exitCode == 0,
        binaryPath: bin,
        output: truncate(
          combined.isEmpty ? 'No findings reported.' : combined,
          maxChars,
        ),
      );
    } on TimeoutException {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output: 'Skylos scan timed out after ${timeout.inSeconds}s.',
      );
    } catch (e) {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output: 'Skylos scan failed: $e',
      );
    }
  }

  static Future<LocalToolResult> checkAiMemory({String query = ''}) async {
    final bin = await resolveBinary('ai-memory');
    if (bin == null) {
      return const LocalToolResult(
        ok: false,
        output: 'Not installed.',
      );
    }
    try {
      final args = query.trim().isEmpty
          ? const ['status']
          : ['search', query.trim()];
      final res = await Process.run(
        bin,
        args,
      ).timeout(const Duration(seconds: 5));
      final combined = '${res.stdout}\n${res.stderr}'.trim();
      if (res.exitCode != 0) {
        if (combined.contains('Connection refused') ||
            combined.contains('could not reach')) {
          return LocalToolResult(
            ok: false,
            binaryPath: bin,
            output:
                'Installed, server offline (`127.0.0.1:49374`). Start `ai-memory serve` or `ai-memory setup` when you want cross-session search.',
          );
        }
        return LocalToolResult(
          ok: false,
          binaryPath: bin,
          output: truncate(combined, 1200),
        );
      }
      return LocalToolResult(
        ok: true,
        binaryPath: bin,
        output: truncate(combined.isEmpty ? '(no results)' : combined, 2000),
      );
    } catch (e) {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output: 'ai-memory check failed: $e',
      );
    }
  }

  static Future<LocalToolResult> runCodeburnToday({
    String provider = 'antigravity',
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final bin = await resolveBinary('codeburn');
    if (bin == null) {
      return const LocalToolResult(
        ok: false,
        output: '`codeburn` is not installed.',
      );
    }
    try {
      final res = await Process.run(
        bin,
        ['today', '--provider', provider, '--format', 'json'],
      ).timeout(timeout);
      final stdout = (res.stdout as String).trim();
      final stderr = (res.stderr as String).trim();
      if (res.exitCode != 0) {
        return LocalToolResult(
          ok: false,
          binaryPath: bin,
          output: truncate(stderr.isNotEmpty ? stderr : stdout, 800),
        );
      }
      if (stdout.isEmpty) {
        return LocalToolResult(
          ok: true,
          binaryPath: bin,
          output: 'No usage recorded today for `$provider`.',
        );
      }
      try {
        final decoded = jsonDecode(stdout);
        return LocalToolResult(
          ok: true,
          binaryPath: bin,
          output: formatCodeburnSummary(decoded, provider: provider),
        );
      } catch (_) {
        return LocalToolResult(
          ok: true,
          binaryPath: bin,
          output: truncate(stdout, 1500),
        );
      }
    } catch (e) {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output: 'codeburn check failed: $e',
      );
    }
  }

  static String formatCodeburnSummary(
    dynamic decoded, {
    required String provider,
  }) {
    if (decoded is Map<String, dynamic>) {
      final overview = decoded['overview'];
      if (overview is Map<String, dynamic>) {
        final tokens = overview['tokens'] is Map<String, dynamic>
            ? overview['tokens'] as Map<String, dynamic>
            : const <String, dynamic>{};
        final parts = <String>[];
        final calls = overview['calls'];
        final sessions = overview['sessions'];
        final cacheHit = overview['cacheHitPercent'];
        final input = tokens['input'];
        final output = tokens['output'];
        final cacheRead = tokens['cacheRead'];
        if (sessions != null) parts.add('sessions `$sessions`');
        if (calls != null) parts.add('calls `$calls`');
        if (input != null) parts.add('in `$input`');
        if (output != null) parts.add('out `$output`');
        if (cacheRead != null) parts.add('cache `$cacheRead`');
        if (cacheHit != null) parts.add('hit `$cacheHit%`');
        if (parts.isNotEmpty) {
          return 'codeburn (`$provider`, today): ${parts.join(', ')}';
        }
      }
      final totals = decoded['totals'] is Map<String, dynamic>
          ? decoded['totals'] as Map<String, dynamic>
          : decoded;
      final input = totals['inputTokens'] ?? totals['input_tokens'];
      final output = totals['outputTokens'] ?? totals['output_tokens'];
      final cache = totals['cacheReadTokens'] ??
          totals['cache_read_tokens'] ??
          totals['cachedTokens'];
      final total = totals['totalTokens'] ?? totals['total_tokens'];
      final cost = totals['cost'] ?? totals['costUsd'] ?? totals['estimatedCost'];
      final parts = <String>[];
      if (total != null) parts.add('total `$total`');
      if (input != null) parts.add('in `$input`');
      if (output != null) parts.add('out `$output`');
      if (cache != null) parts.add('cache `$cache`');
      if (cost != null) parts.add('est. `\$$cost`');
      if (parts.isNotEmpty) {
        return 'codeburn (`$provider`, today): ${parts.join(', ')}';
      }
    }
    return truncate(const JsonEncoder.withIndent('  ').convert(decoded), 1200);
  }

  static Future<LocalToolResult> toggleHandyVoice() async {
    final bin = await resolveBinary('handy');
    if (bin == null) {
      final hint = Platform.isMacOS
          ? 'Download the macOS `.dmg` from https://github.com/cjpais/Handy/releases and add `handy` to `PATH`.'
          : Platform.isWindows
              ? 'Download the Windows installer from https://github.com/cjpais/Handy/releases and add `handy.exe` to `PATH`.'
              : 'Download the Linux AppImage from https://github.com/cjpais/Handy/releases into `~/.local/opt/handy/` and symlink `~/.local/bin/handy`.';
      return LocalToolResult(
        ok: false,
        output: '`handy` is not installed. $hint',
      );
    }
    try {
      await Process.start(
        bin,
        const ['--toggle-transcription'],
        mode: ProcessStartMode.detached,
      );
      return LocalToolResult(
        ok: true,
        binaryPath: bin,
        output: 'Toggled Handy voice dictation (`$bin --toggle-transcription`).',
      );
    } catch (e) {
      return LocalToolResult(
        ok: false,
        binaryPath: bin,
        output: 'Failed to toggle Handy: $e',
      );
    }
  }
}
