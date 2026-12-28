import 'dart:convert';
import 'dart:io';

import 'package:andy/services/fallback_llm_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('OpenAI-compatible SSE requests include_usage and reports exact counts', () async {
    Map<String, dynamic>? capturedBody;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    server.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      capturedBody = jsonDecode(raw) as Map<String, dynamic>;
      req.response.headers.contentType = ContentType('text', 'event-stream');
      req.response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'Hello '},
              },
            ],
          })}\n\n');
      req.response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': 'world'},
              },
            ],
          })}\n\n');
      req.response.write('data: ${jsonEncode({
            'choices': [],
            'usage': {'prompt_tokens': 42, 'completion_tokens': 17},
          })}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });

    final client = FallbackLlmClient(
      freellmapiBaseUrl: 'http://127.0.0.1:${server.port}',
      ollamaBaseUrl: 'http://127.0.0.1:1',
    );
    final chunks = <String>[];
    int? promptTok;
    int? compTok;
    bool? isEstimated;

    final provider = await client.streamChat(
      messages: const [FallbackMessage(role: 'user', content: 'Say hi')],
      onChunk: chunks.add,
      onUsage: (pt, ct, {required estimated}) {
        promptTok = pt;
        compTok = ct;
        isEstimated = estimated;
      },
    );

    expect(provider, FallbackProvider.freellmapi);
    expect(chunks.join(), 'Hello world');
    expect(capturedBody?['stream_options'], {'include_usage': true});
    expect(promptTok, 42);
    expect(compTok, 17);
    expect(isEstimated, isFalse);
  });

  test('OpenAI-compatible SSE falls back to char estimate when usage omitted', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    server.listen((req) async {
      await req.drain<void>();
      req.response.headers.contentType = ContentType('text', 'event-stream');
      req.response.write('data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': '12345678'},
              },
            ],
          })}\n\n');
      req.response.write('data: [DONE]\n\n');
      await req.response.close();
    });

    final client = FallbackLlmClient(
      freellmapiBaseUrl: 'http://127.0.0.1:${server.port}',
      ollamaBaseUrl: 'http://127.0.0.1:1',
    );
    int? promptTok;
    int? compTok;
    bool? isEstimated;

    await client.streamChat(
      messages: const [FallbackMessage(role: 'user', content: '123456789012')],
      onChunk: (_) {},
      onUsage: (pt, ct, {required estimated}) {
        promptTok = pt;
        compTok = ct;
        isEstimated = estimated;
      },
    );

    expect(promptTok, 3);
    expect(compTok, 2);
    expect(isEstimated, isTrue);
  });

  test('Ollama NDJSON parses prompt_eval_count and eval_count', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);

    server.listen((req) async {
      await req.drain<void>();
      req.response.headers.contentType = ContentType.json;
      req.response.write('${jsonEncode({
            'message': {'content': 'Hi '},
            'done': false,
          })}\n');
      req.response.write('${jsonEncode({
            'message': {'content': 'there'},
            'done': true,
            'prompt_eval_count': 25,
            'eval_count': 9,
          })}\n');
      await req.response.close();
    });

    final client = FallbackLlmClient(
      freellmapiBaseUrl: 'http://127.0.0.1:1',
      ollamaBaseUrl: 'http://127.0.0.1:${server.port}',
    );
    final chunks = <String>[];
    int? promptTok;
    int? compTok;
    bool? isEstimated;

    final provider = await client.streamChat(
      preferredProvider: FallbackProvider.ollama,
      messages: const [FallbackMessage(role: 'user', content: 'ping')],
      onChunk: chunks.add,
      onUsage: (pt, ct, {required estimated}) {
        promptTok = pt;
        compTok = ct;
        isEstimated = estimated;
      },
    );

    expect(provider, FallbackProvider.ollama);
    expect(chunks.join(), 'Hi there');
    expect(promptTok, 25);
    expect(compTok, 9);
    expect(isEstimated, isFalse);
  });

  test('streamChat falls back from failing FreeLLMAPI to Ollama', () async {
    final primary = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final secondary = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(primary.close);
    addTearDown(secondary.close);

    primary.listen((req) async {
      await req.drain<void>();
      req.response.statusCode = 500;
      req.response.write('upstream down');
      await req.response.close();
    });
    secondary.listen((req) async {
      await req.drain<void>();
      req.response.headers.contentType = ContentType.json;
      req.response.write('${jsonEncode({
            'message': {'content': 'backup ok'},
            'done': true,
            'prompt_eval_count': 10,
            'eval_count': 4,
          })}\n');
      await req.response.close();
    });

    final client = FallbackLlmClient(
      freellmapiBaseUrl: 'http://127.0.0.1:${primary.port}',
      ollamaBaseUrl: 'http://127.0.0.1:${secondary.port}',
    );
    final chunks = <String>[];
    final provider = await client.streamChat(
      messages: const [FallbackMessage(role: 'user', content: 'hello')],
      onChunk: chunks.add,
    );

    expect(provider, FallbackProvider.ollama);
    expect(chunks.join(), 'backup ok');
  });
}
