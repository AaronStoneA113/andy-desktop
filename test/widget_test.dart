import 'dart:io';

import 'package:andy/models/chat_models.dart';
import 'package:andy/services/askpass_server.dart';
import 'package:andy/services/session_state_store.dart';
import 'package:andy/services/smart_model_router.dart';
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
            markdown: '### Ready\nHello **Roy**.\n```bash\necho ok\n```',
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
    final controller = ChatController();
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

    expect(find.text('Hey Roy, what are we building?'), findsOneWidget);
    await tester.tap(find.text('Check git diff'));
    await tester.pump();
    expect(picked, '/diff');
    controller.dispose();
  });

  testWidgets('ChatMessageList aligns Roy right and Andy left', (tester) async {
    tester.view.physicalSize = const Size(1100, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = _FakeChatController([
      ChatMessage(id: '1', isUser: true, text: 'hi'),
      ChatMessage(id: '2', isUser: false, text: 'hello'),
    ]);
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

    final royBox = tester.getRect(find.text('ROY'));
    final andyBox = tester.getRect(find.text('ANDY'));
    expect(royBox.right, greaterThan(800));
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
        '[sudo] password for roy:',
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
  _FakeChatController(this._presetMessages);

  final List<ChatMessage> _presetMessages;

  @override
  List<ChatMessage> get messages => _presetMessages;
}
