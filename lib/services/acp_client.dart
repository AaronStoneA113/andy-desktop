import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/chat_models.dart';
import 'app_config.dart';

typedef AcpNotificationHandler = void Function(
  String method,
  Map<String, dynamic> params,
);
typedef AcpServerRequestHandler = Future<Map<String, dynamic>> Function(
  Object id,
  String method,
  Map<String, dynamic> params,
);
typedef AcpDisconnectHandler = void Function(String reason);

class AcpException implements Exception {
  AcpException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => code != null ? 'AcpException($code): $message' : message;
}

class AcpClient {
  AcpClient({
    required this.onNotification,
    required this.onServerRequest,
    required this.onDisconnect,
  });

  final AcpNotificationHandler onNotification;
  final AcpServerRequestHandler onServerRequest;
  final AcpDisconnectHandler onDisconnect;

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  final List<String> _recentStderr = [];
  bool _disposed = false;
  bool _isConnected = false;

  bool get isConnected => _isConnected && _process != null;
  String get lastStderr => _recentStderr.isEmpty ? '' : _recentStderr.last;

  Future<String> _resolveAgyBinary() async {
    final home = AppConfig.homeDir;
    final candidates = <String>[
      if (Platform.isWindows) ...[
        if (home.isNotEmpty) '$home\\.local\\bin\\agy.exe',
        if (home.isNotEmpty) '$home\\.local\\bin\\agy.cmd',
        if ((Platform.environment['LOCALAPPDATA'] ?? '').isNotEmpty)
          '${Platform.environment['LOCALAPPDATA']}\\Programs\\agy\\agy.exe',
        if ((Platform.environment['LOCALAPPDATA'] ?? '').isNotEmpty)
          '${Platform.environment['LOCALAPPDATA']}\\Programs\\Antigravity\\agy.exe',
      ] else ...[
        if (home.isNotEmpty) '$home/.local/bin/agy',
        if (Platform.isMacOS) '/opt/homebrew/bin/agy',
        '/usr/local/bin/agy',
        '/usr/bin/agy',
      ],
    ];
    for (final path in candidates) {
      if (await File(path).exists()) {
        return path;
      }
    }
    try {
      final lookup = Platform.isWindows ? 'where' : 'which';
      final res = await Process.run(lookup, const ['agy']);
      if (res.exitCode == 0) {
        final found = (res.stdout as String)
            .split(RegExp(r'\r?\n'))
            .map((s) => s.trim())
            .firstWhere((s) => s.isNotEmpty, orElse: () => '');
        if (found.isNotEmpty) return found;
      }
    } catch (_) {}
    return Platform.isWindows ? 'agy.exe' : 'agy';
  }

  Future<String?> _resolveAskpassBinary() async {
    if (Platform.isWindows) return null;
    final home = AppConfig.homeDir;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      if (home.isNotEmpty) '$home/.local/opt/andy/andy-askpass',
      if (home.isNotEmpty) '$home/.local/bin/andy-askpass',
      '$exeDir/andy-askpass',
      '${Directory.current.path}/scripts/andy-askpass',
    ];
    for (final path in candidates) {
      if (await File(path).exists()) {
        return path;
      }
    }
    return null;
  }

  Future<Map<String, dynamic>> startAndInitialize({
    String? askpassSocketPath,
  }) async {
    if (_disposed) {
      throw AcpException('ACP client has been disposed');
    }
    await stop();

    final binary = await _resolveAgyBinary();
    final askpass = await _resolveAskpassBinary();
    final env = <String, String>{
      ...Platform.environment,
      if (askpassSocketPath != null && askpassSocketPath.isNotEmpty)
        'ANDY_ASKPASS_SOCK': askpassSocketPath,
      if (askpass != null) ...{
        'SUDO_ASKPASS': askpass,
        'SSH_ASKPASS': askpass,
      },
    };
    _process = await Process.start(
      binary,
      const ['acp', '--stdio'],
      environment: env,
      runInShell: Platform.isWindows,
    );

    _stdoutSub = _process!.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          _handleStdoutLine,
          onError: (Object err) {
            _handleProcessExit('ACP stdout error: $err');
          },
        );

    _stderrSub = _process!.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (line.trim().isEmpty) return;
          _recentStderr.add(line);
          if (_recentStderr.length > 20) {
            _recentStderr.removeAt(0);
          }
        });

    unawaited(
      _process!.exitCode.then((code) {
        _handleProcessExit('ACP process exited with code $code');
      }),
    );

    final result = await _request('initialize', {
      'protocolVersion': 1,
      'clientCapabilities': <String, dynamic>{},
      'clientInfo': {
        'name': 'andy-desktop',
        'version': '1.0.0',
      },
    });
    _isConnected = true;
    return result;
  }

  Future<Map<String, dynamic>> newSession(String cwd) {
    return _request('session/new', {
      'cwd': cwd,
      'mcpServers': <dynamic>[],
    });
  }

  Future<Map<String, dynamic>> loadSession(String sessionId, String cwd) {
    return _request('session/load', {
      'sessionId': sessionId,
      'cwd': cwd,
      'mcpServers': <dynamic>[],
    });
  }

  Future<List<SessionSummary>> listSessions({String? cwd}) async {
    final res = await _request('session/list', {
      if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
    });
    final rawList = res['sessions'] as List<dynamic>? ?? const [];
    return rawList.whereType<Map<String, dynamic>>().map((item) {
      return SessionSummary(
        sessionId: item['sessionId'] as String? ?? '',
        cwd: item['cwd'] as String? ?? '',
        title: item['title'] as String? ?? 'Untitled Session',
        updatedAt: item['updatedAt'] as String? ?? '',
      );
    }).where((s) => s.sessionId.isNotEmpty).toList();
  }

  Future<void> setMode(String sessionId, String modeId) async {
    await _request('session/set_mode', {
      'sessionId': sessionId,
      'modeId': modeId,
    });
  }

  Future<void> setModel(String sessionId, String modelId) async {
    await _request('session/set_model', {
      'sessionId': sessionId,
      'modelId': modelId,
    });
  }

  Future<Map<String, dynamic>> sendPrompt(
    String sessionId,
    List<Map<String, dynamic>> promptBlocks,
  ) {
    return _request('session/prompt', {
      'sessionId': sessionId,
      'prompt': promptBlocks,
    });
  }

  void cancelSession(String sessionId) {
    _sendRaw({
      'jsonrpc': '2.0',
      'method': 'session/cancel',
      'params': {'sessionId': sessionId},
    });
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Map<String, dynamic> params,
  ) {
    final proc = _process;
    if (proc == null) {
      return Future.error(AcpException('ACP server is not running'));
    }

    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;

    _sendRaw({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    });

    return completer.future;
  }

  void _sendRaw(Map<String, dynamic> payload) {
    final proc = _process;
    if (proc == null) return;
    try {
      proc.stdin.writeln(jsonEncode(payload));
    } catch (e) {
      _handleProcessExit('Failed writing to ACP stdin: $e');
    }
  }

  void _handleStdoutLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;

    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (_) {
      return;
    }

    final hasMethod = msg.containsKey('method');
    final hasId = msg.containsKey('id') && msg['id'] != null;

    if (hasMethod && hasId) {
      final reqId = msg['id'] as Object;
      final method = msg['method'] as String? ?? '';
      final params = msg['params'] is Map<String, dynamic>
          ? msg['params'] as Map<String, dynamic>
          : <String, dynamic>{};
      unawaited(_dispatchServerRequest(reqId, method, params));
      return;
    }

    if (hasMethod && !hasId) {
      final method = msg['method'] as String? ?? '';
      final params = msg['params'] is Map<String, dynamic>
          ? msg['params'] as Map<String, dynamic>
          : <String, dynamic>{};
      onNotification(method, params);
      return;
    }

    if (hasId) {
      final rawId = msg['id'];
      final int? id = rawId is int ? rawId : int.tryParse('$rawId');
      if (id == null) return;
      final completer = _pending.remove(id);
      if (completer == null || completer.isCompleted) return;

      if (msg['error'] is Map<String, dynamic>) {
        final err = msg['error'] as Map<String, dynamic>;
        completer.completeError(
          AcpException(
            err['message'] as String? ?? 'Unknown ACP error',
            code: err['code'] as int?,
          ),
        );
      } else {
        final result = msg['result'] is Map<String, dynamic>
            ? msg['result'] as Map<String, dynamic>
            : <String, dynamic>{};
        completer.complete(result);
      }
    }
  }

  Future<void> _dispatchServerRequest(
    Object id,
    String method,
    Map<String, dynamic> params,
  ) async {
    try {
      final result = await onServerRequest(id, method, params);
      _sendRaw({
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      });
    } catch (e) {
      _sendRaw({
        'jsonrpc': '2.0',
        'id': id,
        'error': {
          'code': -32603,
          'message': e.toString(),
        },
      });
    }
  }

  void _handleProcessExit(String reason) {
    final wasConnected = _isConnected || _process != null;
    _isConnected = false;
    _process = null;
    unawaited(_stdoutSub?.cancel());
    unawaited(_stderrSub?.cancel());
    _stdoutSub = null;
    _stderrSub = null;

    if (_pending.isNotEmpty) {
      final pendingCopy = Map<int, Completer<Map<String, dynamic>>>.from(
        _pending,
      );
      _pending.clear();
      for (final c in pendingCopy.values) {
        if (!c.isCompleted) {
          c.completeError(AcpException(reason));
        }
      }
    }

    if (wasConnected && !_disposed) {
      onDisconnect(reason);
    }
  }

  Future<void> stop() async {
    _isConnected = false;
    final proc = _process;
    _process = null;
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    if (proc != null) {
      proc.kill();
    }
    if (_pending.isNotEmpty) {
      final pendingCopy = Map<int, Completer<Map<String, dynamic>>>.from(
        _pending,
      );
      _pending.clear();
      for (final c in pendingCopy.values) {
        if (!c.isCompleted) {
          c.completeError(AcpException('ACP connection closed'));
        }
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await stop();
  }
}
