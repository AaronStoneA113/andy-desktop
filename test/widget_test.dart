import 'dart:io';

import 'package:andy/models/chat_models.dart';
import 'package:andy/services/app_config.dart';
import 'package:andy/services/askpass_server.dart';
import 'package:andy/services/session_state_store.dart';
import 'package:andy/services/smart_model_router.dart';
import 'package:andy/services/web_search_service.dart';
import 'package:andy/state/chat_controller.dart';
import 'package:andy/widgets/markdown_view.dart';
import 'package:andy/widgets/message_list.dart';
import 'package:andy/widgets/meta_accordion.dart';
import 'package:andy/widgets/welcome_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SmartModelRouter', () {
    test('routes short chat to Low', () {
      final decision = SmartModelRouter.route(prompt: 'hey andy');
      expect(decision.modelId, SmartModelRouter.lowModelId);
      expect(decision.tierLabel, 'Low');
    });

    test('routes small UI fix to Medium', () {
      final decision = SmartModelRouter.route(
        prompt: 'tweak the button padding in top bar',
      );
      expect(decision.modelId, SmartModelRouter.mediumModelId);
      expect(decision.tierLabel, 'Medium');
    });

    test('routes multi-file flutter debugging to High', () {
      final decision = SmartModelRouter.route(
        prompt: 'refactor and debug the flutter acp client across files',
      );
      expect(decision.modelId, SmartModelRouter.highModelId);
      expect(decision.tierLabel, 'High');
    });

    test('routes architecture or /boost to XHigh', () {
      final decision = SmartModelRouter.route(
        prompt: '/boost design distributed architecture migration',
      );
      expect(decision.modelId, SmartModelRouter.xHighModelId);
      expect(decision.tierLabel, 'XHigh');
    });

    test('routes code attachments conservatively', () {
      final decision = SmartModelRouter.route(
        prompt: 'check this',
        attachments: [
          AttachmentItem(
            category: AttachmentCategory.code,
            name: 'main.dart',
            path: '/tmp/main.dart',
          ),
        ],
      );
      expect(decision.modelId, SmartModelRouter.mediumModelId);
    });
  });

  testWidgets('AndyMarkdownView renders heading, bold, and copyable code card', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AndyMarkdownView(
            markdown: '### Ready\nHello **world**.\n```bash\necho ok\n```',
          ),
        ),
      ),
    );

    expect(find.textContaining('Ready'), findsOneWidget);
    expect(find.text('bash'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);

    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(find.text('✓ Copied'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1300));
    expect(find.text('Copy'), findsOneWidget);
  });

  testWidgets('ThinkingMetaBox and ChangesMetaBox expand on tap', (
    tester,
  ) async {
    final thinking = ThinkingState(
      isLive: false,
      elapsedSeconds: 1.8,
      steps: ['Verify adb path'],
      thoughtBuffer: 'Checking device state before running tests.',
    );
    final tools = [
      ToolStep(
        id: 't1',
        name: 'edit_file',
        title: 'edit_file',
        kind: 'edit',
        status: ToolStatus.completed,
        filePath: '/tmp/notes.md',
        diffs: const [
          DiffLine(text: '- old line', isAdd: false),
          DiffLine(text: '+ new line', isAdd: true),
        ],
      ),
    ];
    final perm = PermissionRequestItem(
      rpcId: 1,
      toolCallId: 't1',
      title: 'Edit notes.md',
      commandSummary: 'edit_file',
      ruleKey: 'edit',
      ruleLabel: 'edit',
      options: const [],
    )
      ..isResolved = true
      ..decisionText = 'Allowed once';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ThinkingMetaBox(thinking: thinking),
              ChangesMetaBox(toolSteps: tools, permissionRequests: [perm]),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Thought for 1.8s'), findsOneWidget);
    expect(find.text('1 tool run, 1 file modified, 1 prompt resolved'), findsOneWidget);

    await tester.tap(find.text('Thought for 1.8s'));
    await tester.pumpAndSettle();
    expect(find.text('ACTIONS'), findsOneWidget);
    expect(find.text('REASONING'), findsOneWidget);

    await tester.tap(find.text('ACTIONS'));
    await tester.pumpAndSettle();
    expect(find.text('Verify adb path'), findsOneWidget);

    await tester.tap(find.text('REASONING'));
    await tester.pumpAndSettle();
    expect(find.text('Checking device state before running tests.'), findsOneWidget);

    await tester.tap(find.text('1 tool run, 1 file modified, 1 prompt resolved'));
    await tester.pumpAndSettle();
    expect(find.text('+ new line'), findsOneWidget);
    expect(find.textContaining('[Allowed once]'), findsOneWidget);
  });

  testWidgets('WelcomeScreen renders greeting and populates starter', (
    tester,
  ) async {
    final controller = ChatController(
      config: AppConfig(userName: 'ALEX', defaultWorkspace: '/tmp'),
    );
    String? picked;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WelcomeScreen(
            controller: controller,
            onSelectStarter: (v) => picked = v,
          ),
        ),
      ),
    );

    expect(find.text('Hey Alex, what are we building?'), findsOneWidget);
    await tester.tap(find.text('Check git diff'));
    await tester.pump();
    expect(picked, '/diff');
    controller.dispose();
  });

  testWidgets('ChatMessageList aligns user right and Andy left', (tester) async {
    tester.view.physicalSize = const Size(1100, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = _FakeChatController(
      [
        ChatMessage(id: '1', isUser: true, text: 'hi'),
        ChatMessage(id: '2', isUser: false, text: 'hello'),
      ],
      config: AppConfig(userName: 'ALEX', defaultWorkspace: '/tmp'),
    );
    final scrollController = ScrollController();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatMessageList(
            controller: controller,
            scrollController: scrollController,
          ),
        ),
      ),
    );

    final userBox = tester.getRect(find.text('ALEX'));
    final andyBox = tester.getRect(find.text('ANDY'));
    expect(userBox.right, greaterThan(800));
    expect(andyBox.left, lessThan(200));

    scrollController.dispose();
    controller.dispose();
  });

  test('AskpassServer communicates with andy-askpass script over Unix socket', () async {
    final server = AskpassServer(
      onPrompt: (prompt) async => prompt.contains('sudo') ? 'test-pass' : null,
    );
    await server.start();
    expect(server.socketPath, isNotNull);

    final askpassScript = File('scripts/andy-askpass').absolute.path;
    final okRes = await Process.run(
      'python3',
      [
        askpassScript,
        '[sudo] password for alex:',
      ],
      environment: {'ANDY_ASKPASS_SOCK': server.socketPath!},
    );
    expect(okRes.exitCode, 0);
    expect((okRes.stdout as String).trim(), 'test-pass');

    final cancelRes = await Process.run(
      'python3',
      [
        askpassScript,
        'other prompt',
      ],
      environment: {'ANDY_ASKPASS_SOCK': server.socketPath!},
    );
    expect(cancelRes.exitCode, 1);

    await server.dispose();
  });

  test('SessionStateStore saves, loads, and clears per-cwd sessionId', () async {
    final tmpDir = await Directory.systemTemp.createTemp('andy_state_test_');
    addTearDown(() => tmpDir.delete(recursive: true));
    final store = SessionStateStore(filePath: '${tmpDir.path}/state.json');

    expect(await store.getLastSessionId('/tmp/projA'), isNull);
    await store.setLastSessionId('/tmp/projA/', 'sess-123');
    await store.setLastSessionId('/tmp/projB', 'sess-456');

    expect(await store.getLastSessionId('/tmp/projA'), 'sess-123');
    expect(await store.getLastSessionId('/tmp/projB'), 'sess-456');

    await store.setLastSessionId('/tmp/projA', null);
    expect(await store.getLastSessionId('/tmp/projA'), isNull);
    expect(await store.getLastSessionId('/tmp/projB'), 'sess-456');
  });

  test('SessionStateStore records daily usage and prunes old entries', () async {
    final tmpDir = await Directory.systemTemp.createTemp('andy_usage_test_');
    addTearDown(() => tmpDir.delete(recursive: true));
    final store = SessionStateStore(filePath: '${tmpDir.path}/state.json');

    final today = DateTime(2026, 12, 28, 12);
    await store.recordUsage(
      backend: 'freellmapi',
      promptTokens: 120,
      completionTokens: 80,
      now: today,
    );
    await store.recordUsage(
      backend: 'ollama',
      promptTokens: 50,
      completionTokens: 25,
      now: today,
    );

    final stats = await store.getTodayUsage(today);
    expect(stats.requests, 2);
    expect(stats.promptTokens, 170);
    expect(stats.completionTokens, 105);
    expect(stats.totalTokens, 275);
    expect(stats.byBackend['freellmapi'], 200);
    expect(stats.byBackend['ollama'], 75);
  });

  test('WebSearchService validates URLs and parses DuckDuckGo HTML', () async {
    expect(WebSearchService.isPublicHttpUrl(Uri.parse('https://example.com')), isTrue);
    expect(WebSearchService.isPublicHttpUrl(Uri.parse('http://127.0.0.1:8080')), isFalse);
    expect(WebSearchService.isPublicHttpUrl(Uri.parse('http://192.168.1.5')), isFalse);
    expect(WebSearchService.isPublicHttpUrl(Uri.parse('file:///etc/passwd')), isFalse);
    expect(WebSearchService.needsWebContext('search the web for dart 3'), isTrue);
    expect(WebSearchService.needsWebContext('fix padding in top bar'), isFalse);

    const sampleHtml = '''
      <div class="result">
        <a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fdocs">Example Docs</a>
        <a class="result__snippet">Clean &amp; fast reference guide.</a>
      </div>
    ''';
    final svc = WebSearchService(getHandler: (_) async => sampleHtml);
    final results = await svc.search('example');
    expect(results.length, 1);
    expect(results.first.title, 'Example Docs');
    expect(results.first.url, 'https://example.com/docs');
    expect(results.first.snippet, 'Clean & fast reference guide.');
  });

  test('ChatController shouldAutoCompact checks 70% usage threshold', () {
    final ctrl = _OnlineFakeController();
    ctrl.updateContextUsageForTest(500, 1000);
    expect(ctrl.shouldAutoCompact(), isFalse);

    ctrl.updateContextUsageForTest(700, 1000);
    expect(ctrl.shouldAutoCompact(), isTrue);
    ctrl.dispose();
  });
}

class _OnlineFakeController extends ChatController {
  @override
  bool get isOnline => true;

  @override
  String? get sessionId => 'fake-sess';
}

class _FakeChatController extends ChatController {
  _FakeChatController(this._presetMessages, {super.config});

  final List<ChatMessage> _presetMessages;

  @override
  List<ChatMessage> get messages => _presetMessages;
}
