import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class SessionStateStore {
  SessionStateStore({String? filePath}) : _overrideFilePath = filePath;

  final String? _overrideFilePath;

  File _resolveFile() {
    if (_overrideFilePath != null) {
      return File(_overrideFilePath);
    }
    final home = Platform.environment['HOME'] ?? '/tmp';
    return File(p.join(home, '.local', 'state', 'andy', 'state.json'));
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
}
