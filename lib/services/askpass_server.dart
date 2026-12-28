import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef AskpassPromptHandler = Future<String?> Function(String prompt);

class AskpassServer {
  AskpassServer({required this.onPrompt});

  final AskpassPromptHandler onPrompt;

  Directory? _socketDir;
  ServerSocket? _server;
  String? _socketPath;

  String? get socketPath => _socketPath;

  Future<void> start() async {
    if (_server != null || Platform.isWindows) return;
    final runtimeDir = Platform.environment['XDG_RUNTIME_DIR'];
    final baseDir = (runtimeDir != null &&
            runtimeDir.isNotEmpty &&
            await Directory(runtimeDir).exists())
        ? Directory(runtimeDir)
        : Directory.systemTemp;
    final dir = await baseDir.createTemp('andy_askpass_');
    await Process.run('chmod', ['700', dir.path]);
    final sockPath = '${dir.path}/askpass.sock';
    final server = await ServerSocket.bind(
      InternetAddress(sockPath, type: InternetAddressType.unix),
      0,
    );
    _socketDir = dir;
    _socketPath = sockPath;
    _server = server;

    server.listen(_handleClient);
  }

  Future<void> _handleClient(Socket client) async {
    try {
      final line = await utf8.decoder
          .bind(client)
          .transform(const LineSplitter())
          .first
          .timeout(
            const Duration(seconds: 5),
            onTimeout: () => 'Password:',
          );
      final prompt = line.trim().isEmpty ? 'Password:' : line.trim();
      final password = await onPrompt(prompt);
      if (password == null) {
        client.write('CANCEL\n');
      } else {
        client.write('OK:${base64Encode(utf8.encode(password))}\n');
      }
      await client.flush();
    } catch (_) {
      try {
        client.write('CANCEL\n');
      } catch (_) {}
    } finally {
      await client.close();
    }
  }

  Future<void> dispose() async {
    await _server?.close();
    _server = null;
    _socketPath = null;
    final dir = _socketDir;
    _socketDir = null;
    if (dir != null && await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}
