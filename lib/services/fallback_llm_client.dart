import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_config.dart';

enum FallbackProvider { freellmapi, ollama }

typedef FallbackUsageCallback = void Function(
  int promptTokens,
  int completionTokens, {
  required bool estimated,
});

class FallbackMessage {
  const FallbackMessage({required this.role, required this.content});

  final String role;
  final String content;

  Map<String, dynamic> toJson() => {'role': role, 'content': content};
}

class FallbackLlmClient {
  FallbackLlmClient({
    this.freellmapiBaseUrl = 'http://127.0.0.1:3001',
    this.ollamaBaseUrl = 'http://127.0.0.1:11434',
    this.ollamaModel = 'qwen2.5:3b',
  });

  final String freellmapiBaseUrl;
  final String ollamaBaseUrl;
  final String ollamaModel;

  static bool isQuotaOrConnectionError(Object error) {
    final msg = error.toString().toLowerCase();
    return msg.contains('quota') ||
        msg.contains('rate limit') ||
        msg.contains('rate_limit') ||
        msg.contains('429') ||
        msg.contains('503') ||
        msg.contains('capacity') ||
        msg.contains('exhausted') ||
        msg.contains('usage limit') ||
        msg.contains('weekly limit') ||
        msg.contains('limit reached') ||
        msg.contains('overloaded') ||
        msg.contains('not connected') ||
        msg.contains('broken pipe') ||
        msg.contains('connection refused') ||
        msg.contains('timed out');
  }

  static bool isQuotaBannerText(String text) {
    final msg = text.toLowerCase();
    return msg.contains('individual quota reached') ||
        (msg.contains('quota reached') && msg.contains('resets in'));
  }

  Future<bool> isFreellmapiAvailable() async {
    return _ping('$freellmapiBaseUrl/api/ping');
  }

  Future<bool> isOllamaAvailable() async {
    return _ping('$ollamaBaseUrl/api/tags');
  }

  Future<bool> _ping(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 2));
      await res.drain<void>();
      return res.statusCode >= 200 && res.statusCode < 400;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<FallbackProvider> streamChat({
    required List<FallbackMessage> messages,
    required void Function(String chunk) onChunk,
    FallbackProvider? preferredProvider,
    FallbackUsageCallback? onUsage,
  }) async {
    final order = preferredProvider == FallbackProvider.ollama
        ? const [FallbackProvider.ollama, FallbackProvider.freellmapi]
        : const [FallbackProvider.freellmapi, FallbackProvider.ollama];

    Object? lastError;
    for (final provider in order) {
      try {
        if (provider == FallbackProvider.freellmapi) {
          await _streamOpenAiCompatible(
            url: '$freellmapiBaseUrl/v1/chat/completions',
            model: 'auto',
            messages: messages,
            onChunk: onChunk,
            onUsage: onUsage,
          );
          return FallbackProvider.freellmapi;
        } else {
          await _streamOllama(
            url: '$ollamaBaseUrl/api/chat',
            model: ollamaModel,
            messages: messages,
            onChunk: onChunk,
            onUsage: onUsage,
          );
          return FallbackProvider.ollama;
        }
      } catch (e) {
        lastError = e;
      }
    }

    throw Exception(
      'All fallback backends failed (FreeLLMAPI & Ollama): $lastError',
    );
  }

  Future<String?> _readFreellmapiKey() async {
    final file = File(p.join(AppConfig.stateDir, 'freellmapi_key'));
    if (!await file.exists()) return null;
    final key = (await file.readAsString()).trim();
    return key.isEmpty ? null : key;
  }

  int _estimateTokens(String text) => text.isEmpty ? 0 : (text.length / 4).ceil();

  Future<void> _streamOpenAiCompatible({
    required String url,
    required String model,
    required List<FallbackMessage> messages,
    required void Function(String chunk) onChunk,
    FallbackUsageCallback? onUsage,
  }) async {
    final apiKey = await _readFreellmapiKey();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    var reportedUsage = false;
    final completionBuf = StringBuffer();
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType.json;
      if (apiKey != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      }
      req.write(
        jsonEncode({
          'model': model,
          'stream': true,
          'stream_options': {'include_usage': true},
          'messages': messages.map((m) => m.toJson()).toList(),
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final body = await res.transform(utf8.decoder).join();
        throw HttpException(
          'FreeLLMAPI HTTP ${res.statusCode}: $body',
          uri: Uri.parse(url),
        );
      }

      await for (final line
          in res.transform(utf8.decoder).transform(const LineSplitter())) {
        final trimmed = line.trim();
        if (!trimmed.startsWith('data:')) continue;
        final data = trimmed.substring(5).trim();
        if (data == '[DONE]') break;
        try {
          final json = jsonDecode(data) as Map<String, dynamic>;
          final usage = json['usage'];
          if (usage is Map<String, dynamic> && onUsage != null) {
            final pt = (usage['prompt_tokens'] as num?)?.toInt() ?? 0;
            final ct = (usage['completion_tokens'] as num?)?.toInt() ?? 0;
            if (pt > 0 || ct > 0) {
              reportedUsage = true;
              onUsage(pt, ct, estimated: false);
            }
          }
          final choices = json['choices'] as List<dynamic>?;
          if (choices == null || choices.isEmpty) continue;
          final delta =
              (choices.first as Map<String, dynamic>)['delta']
                  as Map<String, dynamic>?;
          final content = delta?['content'] as String?;
          if (content != null && content.isNotEmpty) {
            completionBuf.write(content);
            onChunk(content);
          }
        } catch (_) {}
      }
      if (!reportedUsage && onUsage != null) {
        final promptChars = messages.fold<int>(
          0,
          (sum, m) => sum + m.content.length,
        );
        onUsage(
          (promptChars / 4).ceil(),
          _estimateTokens(completionBuf.toString()),
          estimated: true,
        );
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _streamOllama({
    required String url,
    required String model,
    required List<FallbackMessage> messages,
    required void Function(String chunk) onChunk,
    FallbackUsageCallback? onUsage,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    var reportedUsage = false;
    final completionBuf = StringBuffer();
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'model': model,
          'stream': true,
          'messages': messages.map((m) => m.toJson()).toList(),
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final body = await res.transform(utf8.decoder).join();
        throw HttpException(
          'Ollama HTTP ${res.statusCode}: $body',
          uri: Uri.parse(url),
        );
      }

      await for (final line
          in res.transform(utf8.decoder).transform(const LineSplitter())) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        try {
          final json = jsonDecode(trimmed) as Map<String, dynamic>;
          final msg = json['message'] as Map<String, dynamic>?;
          final content = msg?['content'] as String?;
          if (content != null && content.isNotEmpty) {
            completionBuf.write(content);
            onChunk(content);
          }
          if (json['done'] == true) {
            if (onUsage != null) {
              final pt = (json['prompt_eval_count'] as num?)?.toInt() ?? 0;
              final ct = (json['eval_count'] as num?)?.toInt() ?? 0;
              if (pt > 0 || ct > 0) {
                reportedUsage = true;
                onUsage(pt, ct, estimated: false);
              }
            }
            break;
          }
        } catch (_) {}
      }
      if (!reportedUsage && onUsage != null) {
        final promptChars = messages.fold<int>(
          0,
          (sum, m) => sum + m.content.length,
        );
        onUsage(
          (promptChars / 4).ceil(),
          _estimateTokens(completionBuf.toString()),
          estimated: true,
        );
      }
    } finally {
      client.close(force: true);
    }
  }
}
