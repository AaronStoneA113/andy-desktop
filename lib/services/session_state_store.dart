import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_config.dart';

class DailyUsageStats {
  const DailyUsageStats({
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.requests = 0,
    this.byBackend = const {},
  });

  final int promptTokens;
  final int completionTokens;
  final int requests;
  final Map<String, int> byBackend;

  int get totalTokens => promptTokens + completionTokens;
}

class SessionStateStore {
  SessionStateStore({String? filePath}) : _overrideFilePath = filePath;

  final String? _overrideFilePath;

  File _resolveFile() {
    if (_overrideFilePath != null) {
      return File(_overrideFilePath);
    }
    return File(p.join(AppConfig.stateDir, 'state.json'));
  }

  static String _todayKey([DateTime? now]) {
    final dt = (now ?? DateTime.now()).toLocal();
    return '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  Future<Map<String, dynamic>> _readMap() async {
    try {
      final file = _resolveFile();
      if (!await file.exists()) return <String, dynamic>{};
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _writeMap(Map<String, dynamic> data) async {
    try {
      final file = _resolveFile();
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(data));
    } catch (_) {}
  }

  Future<String?> getLastSessionId(String cwd) async {
    final data = await _readMap();
    final map = data['lastSessionByCwd'];
    if (map is Map<String, dynamic>) {
      final val = map[p.normalize(cwd)];
      if (val is String && val.isNotEmpty) return val;
    }
    return null;
  }

  Future<void> setLastSessionId(String cwd, String? sessionId) async {
    final data = await _readMap();
    final rawMap = data['lastSessionByCwd'];
    final map = rawMap is Map<String, dynamic>
        ? Map<String, dynamic>.from(rawMap)
        : <String, dynamic>{};

    final key = p.normalize(cwd);
    if (sessionId == null || sessionId.isEmpty) {
      map.remove(key);
    } else {
      map[key] = sessionId;
    }
    data['lastSessionByCwd'] = map;
    await _writeMap(data);
  }

  Future<({String? mode, DateTime? until})> getFallbackState() async {
    final data = await _readMap();
    final mode = data['fallbackMode'] is String
        ? data['fallbackMode'] as String
        : null;
    DateTime? until;
    if (data['fallbackUntil'] is String) {
      until = DateTime.tryParse(data['fallbackUntil'] as String);
    }
    return (mode: mode, until: until);
  }

  Future<void> setFallbackState({String? mode, DateTime? until}) async {
    final data = await _readMap();
    if (mode == null) {
      data.remove('fallbackMode');
    } else {
      data['fallbackMode'] = mode;
    }
    if (until == null) {
      data.remove('fallbackUntil');
    } else {
      data['fallbackUntil'] = until.toIso8601String();
    }
    await _writeMap(data);
  }

  Future<DailyUsageStats> getTodayUsage([DateTime? now]) async {
    final data = await _readMap();
    final usage = data['usage'];
    if (usage is! Map<String, dynamic>) return const DailyUsageStats();
    final entry = usage[_todayKey(now)];
    if (entry is! Map<String, dynamic>) return const DailyUsageStats();
    final rawByBackend = entry['byBackend'];
    final byBackend = <String, int>{};
    if (rawByBackend is Map) {
      for (final e in rawByBackend.entries) {
        if (e.key is String && e.value is num) {
          byBackend[e.key as String] = (e.value as num).toInt();
        }
      }
    }
    return DailyUsageStats(
      promptTokens: (entry['promptTokens'] as num?)?.toInt() ?? 0,
      completionTokens: (entry['completionTokens'] as num?)?.toInt() ?? 0,
      requests: (entry['requests'] as num?)?.toInt() ?? 0,
      byBackend: byBackend,
    );
  }

  Future<DailyUsageStats> recordUsage({
    required String backend,
    required int promptTokens,
    required int completionTokens,
    DateTime? now,
  }) async {
    final data = await _readMap();
    final rawUsage = data['usage'];
    final usage = rawUsage is Map<String, dynamic>
        ? Map<String, dynamic>.from(rawUsage)
        : <String, dynamic>{};

    final today = _todayKey(now);
    final rawEntry = usage[today];
    final entry = rawEntry is Map<String, dynamic>
        ? Map<String, dynamic>.from(rawEntry)
        : <String, dynamic>{};

    final nextPrompt =
        ((entry['promptTokens'] as num?)?.toInt() ?? 0) + promptTokens;
    final nextCompletion =
        ((entry['completionTokens'] as num?)?.toInt() ?? 0) + completionTokens;
    final nextRequests = ((entry['requests'] as num?)?.toInt() ?? 0) + 1;

    final rawByBackend = entry['byBackend'];
    final byBackend = rawByBackend is Map
        ? Map<String, dynamic>.from(rawByBackend)
        : <String, dynamic>{};
    byBackend[backend] = ((byBackend[backend] as num?)?.toInt() ?? 0) +
        promptTokens +
        completionTokens;

    entry['promptTokens'] = nextPrompt;
    entry['completionTokens'] = nextCompletion;
    entry['requests'] = nextRequests;
    entry['byBackend'] = byBackend;
    usage[today] = entry;

    final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 30));
    usage.removeWhere((key, _) {
      final parsed = DateTime.tryParse(key);
      return parsed != null && parsed.isBefore(cutoff);
    });

    data['usage'] = usage;
    await _writeMap(data);

    return DailyUsageStats(
      promptTokens: nextPrompt,
      completionTokens: nextCompletion,
      requests: nextRequests,
      byBackend: byBackend.map((k, v) => MapEntry(k, (v as num).toInt())),
    );
  }
}
