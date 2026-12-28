import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/chat_models.dart';
import '../services/acp_client.dart';
import '../services/app_config.dart';
import '../services/askpass_server.dart';
import '../services/chat_history_store.dart';
import '../services/clipboard_image.dart';
import '../services/fallback_llm_client.dart';
import '../services/local_tools.dart';
import '../services/remote_web_server.dart';
import '../services/session_state_store.dart';
import '../services/smart_model_router.dart';
import '../services/web_search_service.dart';

enum BackendMode { antigravity, freellmapi, ollama, offline }

class ChatController extends ChangeNotifier {
  ChatController({
    String? initialCwd,
    AskpassPromptHandler? onAskpassPrompt,
    VoidCallback? onOpenSetup,
    SessionStateStore? stateStore,
    AppConfig? config,
    WebSearchService? webSearchService,
  }) : _config = config ?? AppConfig.defaults(),
       defaultWorkspace = (config ?? AppConfig.defaults()).defaultWorkspace,
       _cwd = initialCwd ?? (config ?? AppConfig.defaults()).defaultWorkspace,
       _onAskpassPrompt = onAskpassPrompt,
       _onOpenSetup = onOpenSetup,
       _stateStore = stateStore ?? SessionStateStore(),
       _webSearch = webSearchService ?? WebSearchService() {
    _fallbackClient = FallbackLlmClient(
      freellmapiBaseUrl: _config.freellmapiUrl,
      ollamaBaseUrl: _config.ollamaUrl,
      ollamaModel: _config.ollamaModel,
    );
    _client = AcpClient(
      onNotification: _handleNotification,
      onServerRequest: _handleServerRequest,
      onDisconnect: _handleDisconnect,
    );
  }

  AppConfig _config;
  final String defaultWorkspace;
  late final AcpClient _client;
  final AskpassPromptHandler? _onAskpassPrompt;
  final VoidCallback? _onOpenSetup;
  final SessionStateStore _stateStore;
  final WebSearchService _webSearch;
  late FallbackLlmClient _fallbackClient;
  AskpassServer? _askpassServer;

  String _cwd;
  String? _sessionId;
  bool _isOnline = false;
  BackendMode _backendMode = BackendMode.offline;
  bool _isConnecting = false;
  bool _isBusy = false;
  bool _isReplaying = false;
  bool _suppressReplayUpdates = false;
  String? _connectionError;
  String? _lastAppliedModelId;
  int _contextUsed = 0;
  int _contextSize = 0;
  int _autoCompactedAtUsed = 0;
  bool _isAutoCompacting = false;
  int _sessionPromptTokens = 0;
  int _sessionCompletionTokens = 0;
  DailyUsageStats _todayUsage = const DailyUsageStats();

  ModelPreset _selectedModel = ModelPreset.autoSmart;
  String? _lastRoutedSummary;

  final List<ChatMessage> _messages = [];
  final List<AttachmentItem> _attachments = [];
  final List<QueuedPrompt> _queuedPrompts = [];
  final ChatHistoryStore _historyStore = ChatHistoryStore();
  String _chatId = '${DateTime.now().millisecondsSinceEpoch}';
  String _chatTitle = 'New Chat';
  bool _isCustomTitle = false;
  bool _isChatArchived = false;
  List<String> _chatTags = const [];
  List<SavedChatSummary> _savedChats = const [];
  List<SlashCommandItem> _availableCommands = const [
    SlashCommandItem(name: 'new', description: 'Start a fresh chat'),
    SlashCommandItem(name: 'compact', description: 'Summarize context'),
    SlashCommandItem(name: 'usage', description: 'Show context and token usage'),
    SlashCommandItem(name: 'web', description: 'Search the web via fallback'),
    SlashCommandItem(name: 'fetch', description: 'Fetch text from a public URL'),
    SlashCommandItem(name: 'handoff', description: 'Save session handoff note'),
    SlashCommandItem(name: 'memory', description: 'Inspect workspace memory files'),
    SlashCommandItem(name: 'rtk', description: 'Compact read, diff, or gain via rtk'),
    SlashCommandItem(name: 'scan', description: 'Run Skylos static and security scan'),
    SlashCommandItem(name: 'voice', description: 'Toggle Handy offline voice dictation'),
    SlashCommandItem(name: 'remote', description: 'Show or toggle mobile web remote'),
    SlashCommandItem(name: 'setup', description: 'Open Andy Setup Wizard'),
    SlashCommandItem(name: 'plan', description: 'Plan carefully first'),
    SlashCommandItem(name: 'diff', description: 'View workspace changes'),
    SlashCommandItem(name: 'model', description: 'Switch model tier'),
    SlashCommandItem(name: 'goal', description: 'Run until goal finishes'),
    SlashCommandItem(name: 'boost', description: 'Complex multi-agent mode'),
  ];

  // Strictly scoped to the active session; cleared on + New Chat or session switch.
  final Set<String> _sessionAlwaysAllowedRules = {};
  bool _sessionAllowAll = false;
  final Map<String, Completer<Map<String, dynamic>>> _pendingPermissions = {};

  Timer? _thinkingTimer;
  Timer? _fallbackResetTimer;
  RemoteWebServer? _remoteServer;
  DateTime? _fallbackUntil;
  Stopwatch? _thinkingStopwatch;
  final ValueNotifier<double> elapsedSecondsNotifier = ValueNotifier<double>(0.0);
  ChatMessage? _activeAssistantMsg;
  int _msgSeq = 0;

  String get cwd => _cwd;
  String get workspaceLabel {
    final home = AppConfig.homeDir;
    if (home.isNotEmpty && _cwd.startsWith(home)) {
      final rel = _cwd.substring(home.length);
      return rel.isEmpty ? '~' : '~$rel';
    }
    return p.basename(_cwd);
  }

  String get workspaceFolderName {
    final normalized = p.normalize(_cwd);
    final home = AppConfig.homeDir;
    if (home.isNotEmpty && normalized == p.normalize(home)) return '~';
    final name = p.basename(normalized);
    return name.isEmpty ? normalized : name;
  }

  bool get showWorkspacePill => p.normalize(_cwd) != p.normalize(defaultWorkspace);
  bool get isOnline => _isOnline;
  BackendMode get backendMode {
    if (_fallbackUntil != null &&
        DateTime.now().isBefore(_fallbackUntil!) &&
        _backendMode != BackendMode.antigravity) {
      return _backendMode;
    }
    return _isOnline
        ? BackendMode.antigravity
        : (_backendMode == BackendMode.antigravity
              ? BackendMode.offline
              : _backendMode);
  }

  String get activeBackendLabel => switch (backendMode) {
    BackendMode.antigravity => 'Antigravity',
    BackendMode.freellmapi => 'FreeLLMAPI',
    BackendMode.ollama => 'Ollama 3B',
    BackendMode.offline => 'Offline',
  };

  Duration? get fallbackRemaining {
    if (_fallbackUntil == null) return null;
    final diff = _fallbackUntil!.difference(DateTime.now());
    return diff.isNegative ? null : diff;
  }
  bool get isConnecting => _isConnecting;
  bool get isBusy => _isBusy;
  String get busyPhaseLabel {
    final raw = _activeAssistantMsg?.thinking?.phaseLabel.trim() ?? '';
    return raw.isEmpty ? 'Working' : raw;
  }
  double get busyElapsedSeconds {
    final elapsed = _activeAssistantMsg?.thinking?.elapsedSeconds;
    if (elapsed != null && elapsed > 0) return elapsed;
    final sw = _thinkingStopwatch;
    if (sw != null) return sw.elapsedMilliseconds / 1000.0;
    return 0;
  }
  int get activeChatCount => _savedChats.where((c) => !c.archived).length;
  String? get connectionError => _connectionError;
  String? get sessionId => _sessionId;
  ModelPreset get selectedModel => _selectedModel;
  String? get lastRoutedSummary => _lastRoutedSummary;
  List<ChatMessage> get messages => List.unmodifiable(_messages);
  List<AttachmentItem> get attachments => List.unmodifiable(_attachments);
  List<QueuedPrompt> get queuedPrompts => List.unmodifiable(_queuedPrompts);
  String get chatId => _chatId;
  String get chatTitle => _chatTitle;
  List<SavedChatSummary> get savedChats => List.unmodifiable(_savedChats);
  List<SlashCommandItem> get availableCommands =>
      List.unmodifiable(_availableCommands);
  int get contextUsed => _contextUsed;
  int get contextSize => _contextSize;
  double get contextRatio =>
      _contextSize > 0 ? (_contextUsed / _contextSize).clamp(0.0, 1.0) : 0.0;
  int get sessionPromptTokens => _sessionPromptTokens;
  int get sessionCompletionTokens => _sessionCompletionTokens;
  DailyUsageStats get todayUsage => _todayUsage;
  String get userDisplayName => _config.userName.trim().isNotEmpty
      ? _config.userName.trim().toUpperCase()
      : 'YOU';
  String get userGreetingName {
    final raw = _config.userName.trim();
    if (raw.isEmpty) return 'there';
    if (raw == raw.toUpperCase() && raw.length > 1) {
      return raw[0] + raw.substring(1).toLowerCase();
    }
    return raw;
  }

  bool get isRemoteRunning => _remoteServer?.isRunning ?? false;
  int get remotePort => _remoteServer?.port ?? _config.remotePort;
  String get remoteLocalUrl =>
      _remoteServer?.localUrl ?? 'http://127.0.0.1:$remotePort/';
  String? get remoteTailscaleUrl => _remoteServer?.tailscaleUrl;

  Future<void> toggleRemoteServer() async {
    _remoteServer ??= RemoteWebServer(
      controller: this,
      port: _config.remotePort,
      onStateChanged: notifyListeners,
    );
    if (_remoteServer!.isRunning) {
      await _remoteServer!.stop();
    } else {
      await _remoteServer!.start();
    }
    notifyListeners();
  }

  Future<void> init() async {
    _config = await AppConfig.load();
    _fallbackClient = FallbackLlmClient(
      freellmapiBaseUrl: _config.freellmapiUrl,
      ollamaBaseUrl: _config.ollamaUrl,
      ollamaModel: _config.ollamaModel,
    );
    _todayUsage = await _stateStore.getTodayUsage();
    unawaited(refreshSavedChats());
    if (_config.enableRemote) {
      _remoteServer ??= RemoteWebServer(
        controller: this,
        port: _config.remotePort,
        onStateChanged: notifyListeners,
      );
      unawaited(_remoteServer!.start());
    }
    final fallbackState = await _stateStore.getFallbackState();
    if (fallbackState.until != null &&
        DateTime.now().isBefore(fallbackState.until!)) {
      _fallbackUntil = fallbackState.until;
      _backendMode = fallbackState.mode == BackendMode.ollama.name
          ? BackendMode.ollama
          : BackendMode.freellmapi;
      _scheduleFallbackReset(fallbackState.until!.difference(DateTime.now()));
    } else if (fallbackState.mode == BackendMode.freellmapi.name) {
      _backendMode = BackendMode.freellmapi;
    } else if (fallbackState.mode == BackendMode.ollama.name) {
      _backendMode = BackendMode.ollama;
    }
    final savedSessionId = await _stateStore.getLastSessionId(_cwd);
    if (savedSessionId != null) {
      final resumed = await _ensureConnectedAndSession(
        resumeSessionId: savedSessionId,
      );
      if (resumed) return;
      await _stateStore.setLastSessionId(_cwd, null);
      _sessionId = null;
      _messages.clear();
    }
    await _ensureConnectedAndSession();
  }

  Future<bool> _ensureConnectedAndSession({String? resumeSessionId}) async {
    if (_isConnecting) return false;
    _isConnecting = true;
    _connectionError = null;
    notifyListeners();

    try {
      final askpassHandler = _onAskpassPrompt;
      if (_askpassServer == null &&
          askpassHandler != null &&
          _config.enableAskpass) {
        _askpassServer = AskpassServer(onPrompt: askpassHandler);
        await _askpassServer!.start();
      }
      if (!_client.isConnected) {
        await _client.startAndInitialize(
          askpassSocketPath: _askpassServer?.socketPath,
        );
      }
      _isOnline = true;

      if (resumeSessionId != null) {
        _isReplaying = true;
        _messages.clear();
        _sessionAlwaysAllowedRules.clear();
        _sessionAllowAll = false;
        _cancelPendingPermissions();
        final res = await _client.loadSession(resumeSessionId, _cwd);
        _sessionId = res['sessionId'] as String? ?? resumeSessionId;
        _isReplaying = false;
      } else if (_sessionId == null) {
        final res = await _client.newSession(_cwd);
        _sessionId = res['sessionId'] as String?;
      }

      if (_sessionId != null) {
        await _client.setMode(_sessionId!, 'accept-edits');
        _lastAppliedModelId = null;
        if (!_selectedModel.isAuto) {
          await _client.setModel(_sessionId!, _selectedModel.id);
          _lastAppliedModelId = _selectedModel.id;
        }
      }

      if (_messages.isEmpty && resumeSessionId != null) {
        _addResumedNotice();
      }
      _isConnecting = false;
      notifyListeners();
      return true;
    } catch (e) {
      _isReplaying = false;
      _isOnline = false;
      _isConnecting = false;
      _connectionError = e.toString();
      notifyListeners();
      return false;
    }
  }

  void _addResumedNotice() {
    final folderName = p.basename(_cwd);
    _messages.add(
      ChatMessage(
        id: _nextMsgId(),
        isUser: false,
        text:
            '### Session Resumed\nLoaded your previous conversation in **$folderName**.',
      ),
    );
  }

  Future<void> selectModel(ModelPreset preset) async {
    _selectedModel = preset;
    if (!preset.isAuto) {
      _lastRoutedSummary = null;
      if (_isOnline && _sessionId != null) {
        try {
          await _client.setModel(_sessionId!, preset.id);
          _lastAppliedModelId = preset.id;
        } catch (_) {}
      }
    }
    notifyListeners();
  }

  void addAttachment(AttachmentItem item) {
    final duplicate = _attachments.any((a) => a.path == item.path && a.name == item.name);
    if (duplicate) return;
    _attachments.add(item);
    notifyListeners();
  }

  Future<bool> pasteClipboardImage() async {
    final imgPath = await ClipboardImageService.saveClipboardImage();
    if (imgPath == null) return false;
    addAttachment(
      AttachmentItem(
        category: AttachmentCategory.img,
        name: p.basename(imgPath),
        path: imgPath,
      ),
    );
    return true;
  }

  void removeAttachmentAt(int index) {
    if (index < 0 || index >= _attachments.length) return;
    _attachments.removeAt(index);
    notifyListeners();
  }

  void removeQueuedPrompt(int index) {
    if (index < 0 || index >= _queuedPrompts.length) return;
    _queuedPrompts.removeAt(index);
    notifyListeners();
  }

  Future<void> refreshSavedChats() async {
    _savedChats = await _historyStore.listChats();
    notifyListeners();
  }

  void _upsertSavedChatSummary(SavedChatSummary summary) {
    final next = _savedChats.where((c) => c.id != summary.id).toList()
      ..add(summary);
    next.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    _savedChats = next;
    notifyListeners();
  }

  Future<void> _saveCurrentChat() async {
    if (_messages.isEmpty) return;
    if (!_isCustomTitle) {
      _chatTitle = SmartChatNamer.generateTitle(_messages, cwd: _cwd);
    }
    final now = DateTime.now();
    await _historyStore.saveChat(
      SavedChatRecord(
        id: _chatId,
        title: _chatTitle,
        cwd: _cwd,
        updatedAt: now,
        messages: List.of(_messages),
        sessionId: _sessionId,
        isCustomTitle: _isCustomTitle,
        archived: _isChatArchived,
        tags: List.of(_chatTags),
      ),
    );
    _upsertSavedChatSummary(
      SavedChatSummary(
        id: _chatId,
        title: _chatTitle,
        cwd: _cwd,
        updatedAt: now,
        messageCount: _messages.length,
        isCustomTitle: _isCustomTitle,
        archived: _isChatArchived,
        tags: List.of(_chatTags),
      ),
    );
  }

  Future<void> loadSavedChat(String id) async {
    final rec = await _historyStore.loadChat(id);
    if (rec == null) return;
    if (_isBusy && _sessionId != null) {
      _client.cancelSession(_sessionId!);
    }
    _stopBusyState();
    _cancelPendingPermissions();
    _queuedPrompts.clear();
    _attachments.clear();

    _chatId = rec.id;
    _chatTitle = rec.title;
    _isCustomTitle = rec.isCustomTitle;
    _isChatArchived = rec.archived;
    _chatTags = List.of(rec.tags);
    if (rec.cwd.isNotEmpty && await Directory(rec.cwd).exists()) {
      _cwd = rec.cwd;
    }
    _messages
      ..clear()
      ..addAll(rec.messages);
    _sessionId = rec.sessionId;
    notifyListeners();

    if (rec.sessionId != null && _isOnline) {
      await _stateStore.setLastSessionId(_cwd, rec.sessionId);
    }
  }

  Future<void> renameSavedChat(String id, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    if (id == _chatId) {
      _chatTitle = trimmed;
      _isCustomTitle = true;
    }
    final idx = _savedChats.indexWhere((c) => c.id == id);
    if (idx >= 0) {
      final prev = _savedChats[idx];
      final next = List<SavedChatSummary>.of(_savedChats);
      next[idx] = SavedChatSummary(
        id: prev.id,
        title: trimmed,
        cwd: prev.cwd,
        updatedAt: prev.updatedAt,
        messageCount: prev.messageCount,
        isCustomTitle: true,
        archived: prev.archived,
        tags: prev.tags,
      );
      _savedChats = next;
    }
    notifyListeners();
    await _historyStore.renameChat(id, trimmed);
  }

  Future<void> setChatArchived(String id, bool archived) async {
    if (id == _chatId) {
      _isChatArchived = archived;
    }
    final idx = _savedChats.indexWhere((c) => c.id == id);
    if (idx >= 0) {
      final prev = _savedChats[idx];
      final next = List<SavedChatSummary>.of(_savedChats);
      next[idx] = SavedChatSummary(
        id: prev.id,
        title: prev.title,
        cwd: prev.cwd,
        updatedAt: prev.updatedAt,
        messageCount: prev.messageCount,
        isCustomTitle: prev.isCustomTitle,
        archived: archived,
        tags: prev.tags,
      );
      _savedChats = next;
    }
    notifyListeners();
    await _historyStore.setArchived(id, archived);
  }

  Future<void> setChatTags(String id, List<String> tags) async {
    final clean = <String>[];
    final seen = <String>{};
    for (final raw in tags) {
      final t = raw.trim().toLowerCase();
      if (t.isNotEmpty && seen.add(t)) clean.add(t);
    }
    if (id == _chatId) {
      _chatTags = clean;
    }
    final idx = _savedChats.indexWhere((c) => c.id == id);
    if (idx >= 0) {
      final prev = _savedChats[idx];
      final next = List<SavedChatSummary>.of(_savedChats);
      next[idx] = SavedChatSummary(
        id: prev.id,
        title: prev.title,
        cwd: prev.cwd,
        updatedAt: prev.updatedAt,
        messageCount: prev.messageCount,
        isCustomTitle: prev.isCustomTitle,
        archived: prev.archived,
        tags: clean,
      );
      _savedChats = next;
    }
    notifyListeners();
    await _historyStore.setTags(id, clean);
  }

  Future<void> deleteSavedChat(String id) async {
    await _historyStore.deleteChat(id);
    _savedChats = _savedChats.where((c) => c.id != id).toList();
    if (id == _chatId) {
      await newChat();
      return;
    }
    notifyListeners();
  }

  Future<void> editAndResend(String messageId, String newText) async {
    if (_isBusy) return;
    final idx = _messages.indexWhere((m) => m.id == messageId && m.isUser);
    if (idx < 0) return;
    final oldAttachments = List<AttachmentItem>.of(_messages[idx].attachments);
    _messages.removeRange(idx, _messages.length);
    _attachments
      ..clear()
      ..addAll(oldAttachments);
    notifyListeners();
    await sendPrompt(newText);
  }

  Future<void> regenerateFrom(String assistantMessageId) async {
    if (_isBusy) return;
    final idx = _messages.indexWhere(
      (m) => m.id == assistantMessageId && !m.isUser,
    );
    if (idx < 0) return;
    int userIdx = -1;
    for (int i = idx - 1; i >= 0; i--) {
      if (_messages[i].isUser) {
        userIdx = i;
        break;
      }
    }
    if (userIdx < 0) return;
    final promptText = _messages[userIdx].text;
    final oldAttachments = List<AttachmentItem>.of(_messages[userIdx].attachments);
    _messages.removeRange(userIdx, _messages.length);
    _attachments
      ..clear()
      ..addAll(oldAttachments);
    notifyListeners();
    await sendPrompt(promptText);
  }

  Future<void> newChat() async {
    if (_isBusy && _sessionId != null) {
      _client.cancelSession(_sessionId!);
    }
    _stopBusyState();
    _cancelPendingPermissions();
    _sessionAlwaysAllowedRules.clear();
    _sessionAllowAll = false;
    _forgetSudoCredentials();
    _attachments.clear();
    _queuedPrompts.clear();
    _messages.clear();
    _chatId = '${DateTime.now().millisecondsSinceEpoch}';
    _chatTitle = 'New Chat';
    _isCustomTitle = false;
    _isChatArchived = false;
    _chatTags = const [];
    _sessionId = null;
    _lastAppliedModelId = null;
    _lastRoutedSummary = null;
    _contextUsed = 0;
    _contextSize = 0;
    _autoCompactedAtUsed = 0;
    await _stateStore.setLastSessionId(_cwd, null);
    notifyListeners();
    await _ensureConnectedAndSession();
  }

  Future<void> resumeLast() async {
    if (_isBusy && _sessionId != null) {
      _client.cancelSession(_sessionId!);
    }
    _stopBusyState();
    _cancelPendingPermissions();
    _sessionAlwaysAllowedRules.clear();
    _sessionAllowAll = false;
    _forgetSudoCredentials();
    _attachments.clear();

    try {
      if (!_client.isConnected) {
        final askpassHandler = _onAskpassPrompt;
        if (_askpassServer == null && askpassHandler != null) {
          _askpassServer = AskpassServer(onPrompt: askpassHandler);
          await _askpassServer!.start();
        }
        await _client.startAndInitialize(
          askpassSocketPath: _askpassServer?.socketPath,
        );
        _isOnline = true;
      }
      final sessions = await _client.listSessions(cwd: _cwd);
      SessionSummary? target;
      for (final s in sessions) {
        if (s.sessionId != _sessionId &&
            s.title.trim().isNotEmpty &&
            s.title != 'New Conversation') {
          target = s;
          break;
        }
      }
      target ??= sessions.where((s) => s.sessionId != _sessionId).isNotEmpty
          ? sessions.firstWhere((s) => s.sessionId != _sessionId)
          : (sessions.isNotEmpty ? sessions.first : null);
      if (target == null) {
        _messages.add(
          ChatMessage(
            id: _nextMsgId(),
            isUser: false,
            text: 'No previous saved sessions found for **$workspaceLabel**.',
          ),
        );
        notifyListeners();
        return;
      }
      await _stateStore.setLastSessionId(_cwd, target.sessionId);
      await _ensureConnectedAndSession(resumeSessionId: target.sessionId);
    } catch (e) {
      _isOnline = false;
      _messages.add(
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          text: 'Could not resume last session: `$e`',
        ),
      );
      notifyListeners();
    }
  }

  Future<void> changeWorkspace(String newCwd) async {
    final normalized = p.normalize(newCwd);
    if (normalized == p.normalize(_cwd)) return;
    if (!await Directory(normalized).exists()) return;
    _cwd = normalized;
    await newChat();
  }

  Future<void> sendPrompt(String rawInput, {String? sourceLabel}) async {
    final text = rawInput.trim();
    if (text.isEmpty && _attachments.isEmpty) return;

    if (text == '/setup') {
      _onOpenSetup?.call();
      return;
    }

    if (_isBusy) {
      _queuedPrompts.add(
        QueuedPrompt(
          text: text,
          attachments: List.of(_attachments),
        ),
      );
      _attachments.clear();
      notifyListeners();
      return;
    }

    if (text.toLowerCase().startsWith('/remote')) {
      final arg = text.substring(7).trim().toLowerCase();
      _remoteServer ??= RemoteWebServer(
        controller: this,
        onStateChanged: notifyListeners,
      );
      if (arg == 'off') {
        await _remoteServer!.stop();
      } else if (arg == 'on' || !_remoteServer!.isRunning) {
        await _remoteServer!.start();
      }
      _messages.add(ChatMessage(id: _nextMsgId(), isUser: true, text: text));
      final running = _remoteServer!.isRunning;
      _messages.add(
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          text: running
              ? 'Remote Web UI is **active** on port `${_remoteServer!.port}`.\n\n- Local URL: `${_remoteServer!.localUrl}`${_remoteServer!.tailscaleUrl != null ? '\n- Tailscale URL: `${_remoteServer!.tailscaleUrl}`' : ''}\n- Quick Cloudflare tunnel: `cloudflared tunnel --url http://127.0.0.1:${_remoteServer!.port}`'
              : 'Remote Web UI is **stopped**. Run `/remote on` to start it.',
        ),
      );
      notifyListeners();
      return;
    }

    // Local quick command: /model <tier>
    if (text.toLowerCase().startsWith('/model')) {
      final arg = text.substring(6).trim().toLowerCase();
      if (arg.isNotEmpty) {
        final match = ModelPreset.presets.where(
          (m) =>
              m.id.toLowerCase().contains(arg) ||
              m.label.toLowerCase().contains(arg),
        );
        if (match.isNotEmpty) {
          await selectModel(match.first);
          _messages.add(
            ChatMessage(id: _nextMsgId(), isUser: true, text: text),
          );
          _messages.add(
            ChatMessage(
              id: _nextMsgId(),
              isUser: false,
              text: 'Switched model to **${match.first.label}**.',
            ),
          );
          notifyListeners();
          return;
        }
      }
    }

    if (text.toLowerCase() == '/clear' || text.toLowerCase() == '/new') {
      await newChat();
      return;
    }

    if (text.toLowerCase() == '/handoff') {
      await _runLocalHandoff();
      return;
    }

    if (text.toLowerCase() == '/memory' ||
        text.toLowerCase().startsWith('/memory ')) {
      final query = text.length > 7 ? text.substring(7).trim() : '';
      await _runLocalMemoryList(query: query);
      return;
    }

    if (text.toLowerCase() == '/rtk' ||
        text.toLowerCase().startsWith('/rtk ')) {
      final rawArgs = text.length > 4 ? text.substring(4).trim() : '';
      await _runLocalRtk(rawArgs);
      return;
    }

    if (text.toLowerCase() == '/scan' ||
        text.toLowerCase().startsWith('/scan ')) {
      final target = text.length > 5 ? text.substring(5).trim() : '.';
      await _runLocalScan(target);
      return;
    }

    if (text.toLowerCase() == '/voice') {
      await _runLocalVoiceToggle();
      return;
    }

    if (text.toLowerCase() == '/usage') {
      await _runLocalUsage();
      return;
    }

    if (text.toLowerCase().startsWith('/web ')) {
      final query = text.substring(5).trim();
      await _runLocalWebSearch(query);
      return;
    }

    if (text.toLowerCase().startsWith('/fetch ')) {
      final url = text.substring(7).trim();
      await _runLocalFetch(url);
      return;
    }

    const cliOnlyCommands = {
      '/mcp',
      '/plugin',
      '/plugins',
      '/settings',
      '/theme',
      '/credits',
      '/help',
      '/login',
      '/logout',
      '/doctor',
    };
    final firstToken = text.split(RegExp(r'\s+')).first.toLowerCase();
    if (cliOnlyCommands.contains(firstToken)) {
      _messages.add(ChatMessage(id: _nextMsgId(), isUser: true, text: text));
      _messages.add(
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          text:
              '`$firstToken` is an interactive **`agy` terminal command** and is not handled over Andy Desktop ACP.\n\nOpen a terminal and run:\n```bash\nagy\n```\nThen run `$firstToken` inside the terminal session.',
        ),
      );
      notifyListeners();
      return;
    }

    final currentAttachments = List<AttachmentItem>.from(_attachments);
    _attachments.clear();

    _messages.add(
      ChatMessage(
        id: _nextMsgId(),
        isUser: true,
        text: text,
        attachments: currentAttachments,
      ),
    );

    if (_fallbackUntil != null && DateTime.now().isAfter(_fallbackUntil!)) {
      _fallbackUntil = null;
      _fallbackResetTimer?.cancel();
      if (_backendMode != BackendMode.antigravity) {
        _backendMode = BackendMode.antigravity;
      }
    }

    if (backendMode != BackendMode.antigravity) {
      await _sendViaFallback(
        text,
        currentAttachments,
        reason: 'Fallback active until reset',
      );
      return;
    }

    if (!_isOnline || _sessionId == null) {
      notifyListeners();
      final ok = await _ensureConnectedAndSession();
      if (!ok || _sessionId == null) {
        _scheduleFallbackReset(const Duration(minutes: 2));
        await _sendViaFallback(
          text,
          currentAttachments,
          reason: 'Antigravity offline',
        );
        return;
      }
    }

    await _stateStore.setLastSessionId(_cwd, _sessionId);

    if (text.toLowerCase() == '/diff' &&
        !_availableCommands.any((c) => c.name == 'diff')) {
      await _runLocalDiff();
      return;
    }

    String activeModelId = _selectedModel.id;
    String modelDisplay = _selectedModel.label;

    if (_selectedModel.isAuto) {
      final decision = SmartModelRouter.route(
        prompt: text,
        attachments: currentAttachments,
      );
      activeModelId = decision.modelId;
      _lastRoutedSummary = decision.tierLabel;
      modelDisplay = 'Auto (${decision.tierLabel})';
    }

    if (activeModelId != _lastAppliedModelId) {
      try {
        await _client.setModel(_sessionId!, activeModelId);
        _lastAppliedModelId = activeModelId;
      } catch (_) {}
    }

    final assistantMsg = ChatMessage(
      id: _nextMsgId(),
      isUser: false,
      isStreaming: true,
      modelLabel: modelDisplay,
      thinking: ThinkingState(
        isLive: true,
        phaseLabel: 'Analyzing prompt...',
        steps: [
          'Selected $modelDisplay',
          if (currentAttachments.isNotEmpty)
            'Prepared ${currentAttachments.length} attachment(s)',
        ],
      ),
    );
    _activeAssistantMsg = assistantMsg;
    _messages.add(assistantMsg);
    _startBusyState(assistantMsg);
    notifyListeners();

    try {
      final isSlashCommand = text.startsWith('/') && currentAttachments.isEmpty;
      final taggedPrompt = isSlashCommand
          ? text
          : '[Client: ${sourceLabel ?? 'Andy Desktop'}]\n$text';
      final blocks = await _buildPromptBlocks(taggedPrompt, currentAttachments);
      await _sendPromptWithSessionRecovery(blocks);
      if (FallbackLlmClient.isQuotaBannerText(assistantMsg.text)) {
        final bannerText = assistantMsg.text;
        assistantMsg.text = '';
        _scheduleFallbackReset(_parseResetCooldown(bannerText));
        await _sendViaFallback(
          text,
          currentAttachments,
          existingAssistantMsg: assistantMsg,
          reason: 'Antigravity quota reached',
        );
        return;
      }
      _finishAssistantTurn(assistantMsg);
    } catch (e) {
      if (FallbackLlmClient.isQuotaOrConnectionError(e) &&
          (assistantMsg.text.isEmpty ||
              FallbackLlmClient.isQuotaBannerText(assistantMsg.text))) {
        assistantMsg.text = '';
        _scheduleFallbackReset(_parseResetCooldown(e));
        await _sendViaFallback(
          text,
          currentAttachments,
          existingAssistantMsg: assistantMsg,
          reason: 'Antigravity quota/connection limit',
        );
        return;
      }
      if (_isBusy) {
        if (assistantMsg.text.isEmpty) {
          assistantMsg.text = 'Request failed: `$e`';
        } else {
          assistantMsg.text += '\n\n*Error: $e*';
        }
      }
      _finishAssistantTurn(assistantMsg);
    }
  }

  Future<void> _sendPromptWithSessionRecovery(
    List<Map<String, dynamic>> blocks,
  ) async {
    try {
      await _client.sendPrompt(_sessionId!, blocks);
    } on AcpException catch (e) {
      if (e.code != -32002) rethrow;
      final staleSessionId = _sessionId;
      var recovered = false;
      if (staleSessionId != null) {
        _isReplaying = true;
        _suppressReplayUpdates = true;
        try {
          final res = await _client.loadSession(staleSessionId, _cwd);
          _sessionId = res['sessionId'] as String? ?? staleSessionId;
          recovered = true;
        } catch (_) {
        } finally {
          _suppressReplayUpdates = false;
          _isReplaying = false;
        }
      }
      if (!recovered) {
        final res = await _client.newSession(_cwd);
        _sessionId = res['sessionId'] as String?;
      }
      if (_sessionId != null) {
        await _client.setMode(_sessionId!, 'accept-edits');
        _lastAppliedModelId = null;
        if (!_selectedModel.isAuto) {
          await _client.setModel(_sessionId!, _selectedModel.id);
          _lastAppliedModelId = _selectedModel.id;
        }
      }
      await _client.sendPrompt(_sessionId!, blocks);
    }
  }

  Future<void> _sendViaFallback(
    String text,
    List<AttachmentItem> currentAttachments, {
    ChatMessage? existingAssistantMsg,
    required String reason,
  }) async {
    final assistantMsg =
        existingAssistantMsg ??
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          isStreaming: true,
          modelLabel: 'Fallback (FreeLLMAPI / Ollama)',
          thinking: ThinkingState(
            isLive: true,
            phaseLabel: 'Routing to fallback...',
            steps: [reason],
          ),
        );

    if (existingAssistantMsg == null) {
      _activeAssistantMsg = assistantMsg;
      _messages.add(assistantMsg);
      _startBusyState(assistantMsg);
    } else {
      assistantMsg.thinking = ThinkingState(
        isLive: true,
        phaseLabel: 'Routing to fallback...',
        steps: [...assistantMsg.thinking?.steps ?? const [], reason],
      );
    }
    notifyListeners();

    try {
      final sysPrompt = await _buildFallbackSystemPrompt();
      final history = <FallbackMessage>[
        FallbackMessage(role: 'system', content: sysPrompt),
      ];
      final webCtx = await _maybeFetchWebContext(text, assistantMsg);
      if (webCtx.isNotEmpty) {
        history.add(FallbackMessage(role: 'system', content: webCtx));
      }
      final recent = _messages
          .where((m) => m != assistantMsg && m.text.trim().isNotEmpty)
          .toList();
      final startIdx = recent.length > 12 ? recent.length - 12 : 0;
      for (final m in recent.sublist(startIdx)) {
        history.add(
          FallbackMessage(
            role: m.isUser ? 'user' : 'assistant',
            content: m.text,
          ),
        );
      }

      int usedPrompt = 0;
      int usedCompletion = 0;
      bool usedEstimated = false;
      final provider = await _fallbackClient.streamChat(
        messages: history,
        preferredProvider: _backendMode == BackendMode.ollama
            ? FallbackProvider.ollama
            : FallbackProvider.freellmapi,
        onUsage: (pt, ct, {required estimated}) {
          usedPrompt = pt;
          usedCompletion = ct;
          usedEstimated = estimated;
        },
        onChunk: (chunk) {
          assistantMsg.text += chunk;
          notifyListeners();
        },
      );

      _backendMode = provider == FallbackProvider.freellmapi
          ? BackendMode.freellmapi
          : BackendMode.ollama;
      if (usedPrompt > 0 || usedCompletion > 0) {
        _sessionPromptTokens += usedPrompt;
        _sessionCompletionTokens += usedCompletion;
        _todayUsage = await _stateStore.recordUsage(
          backend: _backendMode.name,
          promptTokens: usedPrompt,
          completionTokens: usedCompletion,
        );
        final tag = usedEstimated ? ' (est.)' : '';
        assistantMsg.thinking?.steps.add(
          'Tokens: $usedPrompt in / $usedCompletion out$tag',
        );
      }
    } catch (e) {
      _backendMode = BackendMode.offline;
      if (assistantMsg.text.isEmpty) {
        assistantMsg.text = 'Fallback failed: `$e`';
      } else {
        assistantMsg.text += '\n\n*Fallback error: $e*';
      }
    }

    _finishAssistantTurn(assistantMsg);
  }

  static Duration _parseResetCooldown(Object error) {
    final msg = error.toString().toLowerCase();
    final hmsMatch = RegExp(
      r'(\d+)\s*h(?:\s*(\d+)\s*m)?(?:\s*(\d+)\s*s)?',
    ).firstMatch(msg);
    if (hmsMatch != null) {
      final hours = int.tryParse(hmsMatch.group(1) ?? '') ?? 0;
      final mins = int.tryParse(hmsMatch.group(2) ?? '') ?? 0;
      final secs = int.tryParse(hmsMatch.group(3) ?? '') ?? 0;
      final totalSecs = (hours * 3600) + (mins * 60) + secs;
      if (totalSecs > 0) {
        return Duration(seconds: totalSecs.clamp(30, 14 * 24 * 3600));
      }
    }
    final secMatch = RegExp(
      r'(?:retry|reset|wait)[^0-9]*(\d+)\s*s',
    ).firstMatch(msg);
    if (secMatch != null) {
      final secs = int.tryParse(secMatch.group(1) ?? '') ?? 300;
      return Duration(seconds: secs.clamp(30, 14 * 24 * 3600));
    }
    final minMatch = RegExp(r'(\d+)\s*min').firstMatch(msg);
    if (minMatch != null) {
      final mins = int.tryParse(minMatch.group(1) ?? '') ?? 5;
      return Duration(minutes: mins.clamp(1, 14 * 24 * 60));
    }
    return const Duration(minutes: 5);
  }

  void _scheduleFallbackReset(Duration cooldown) {
    _fallbackResetTimer?.cancel();
    _fallbackUntil = DateTime.now().add(cooldown);
    if (_backendMode == BackendMode.antigravity) {
      _backendMode = BackendMode.freellmapi;
    }
    unawaited(
      _stateStore.setFallbackState(
        mode: _backendMode.name,
        until: _fallbackUntil,
      ),
    );
    _fallbackResetTimer = Timer(cooldown, () {
      unawaited(switchBackToPrimary(auto: true));
    });
  }

  Future<void> setBackendMode(BackendMode mode) async {
    if (mode == BackendMode.antigravity) {
      await switchBackToPrimary();
      return;
    }
    if (mode != BackendMode.freellmapi && mode != BackendMode.ollama) return;
    _fallbackResetTimer?.cancel();
    _fallbackUntil = null;
    _backendMode = mode;
    await _stateStore.setFallbackState(mode: mode.name, until: null);
    notifyListeners();
  }

  Future<void> switchBackToPrimary({bool auto = false}) async {
    _fallbackResetTimer?.cancel();
    _fallbackUntil = null;
    await _stateStore.setFallbackState(mode: null, until: null);
    final ok = await _ensureConnectedAndSession();
    if (ok && _sessionId != null) {
      _backendMode = BackendMode.antigravity;
      notifyListeners();
    } else if (!auto) {
      notifyListeners();
    }
  }

  Future<String> _buildFallbackSystemPrompt() async {
    final buf = StringBuffer()
      ..writeln('You are Andy, a concise, practical coding assistant.')
      ..writeln('Workspace: $_cwd');
    final geminiFile = File(p.join(_cwd, 'GEMINI.md'));
    if (await geminiFile.exists()) {
      try {
        final content = await geminiFile.readAsString();
        final snippet =
            content.length > 1500 ? content.substring(0, 1500) : content;
        buf.writeln('\nWorkspace rules summary:\n$snippet');
      } catch (_) {}
    }
    return buf.toString();
  }

  Future<void> _runLocalHandoff() async {
    _messages.add(ChatMessage(id: _nextMsgId(), isUser: true, text: '/handoff'));
    final rtkBin = await LocalTools.resolveBinary('rtk');
    final gitRes = rtkBin != null
        ? await Process.run(
            rtkBin,
            ['git', 'status', '--short'],
            workingDirectory: _cwd,
          )
        : await Process.run(
            'git',
            ['status', '--short'],
            workingDirectory: _cwd,
          );
    final filesTouched = LocalTools.stripAnsi(gitRes.stdout as String).trim();
    final recentUser = _messages
        .where((m) => m.isUser && m.text != '/handoff')
        .map((m) => '- ${m.text.replaceAll('\n', ' ')}')
        .take(5)
        .join('\n');

    final handoff = StringBuffer()
      ..writeln('## Handoff Note')
      ..writeln('**Done:**')
      ..writeln(recentUser.isEmpty ? '- (No prior prompts)' : recentUser)
      ..writeln('\n**Left / Next:**')
      ..writeln('- Continue active task in `$_cwd`')
      ..writeln('\n**Blockers:**')
      ..writeln('- None recorded')
      ..writeln('\n**Files touched:**')
      ..writeln(
        filesTouched.isEmpty ? '- Clean working tree' : '```\n$filesTouched\n```',
      )
      ..writeln('\n**Open questions:**')
      ..writeln('- None');

    final stateDir = Directory(AppConfig.stateDir);
    if (!await stateDir.exists()) await stateDir.create(recursive: true);
    final handoffFile = File(p.join(stateDir.path, 'last_handoff.md'));
    await handoffFile.writeAsString(handoff.toString());

    _messages.add(
      ChatMessage(
        id: _nextMsgId(),
        isUser: false,
        text: '${handoff.toString()}\n\n*Saved to `${handoffFile.path}`*',
      ),
    );
    notifyListeners();
  }

  Future<String> _maybeFetchWebContext(
    String text,
    ChatMessage assistantMsg,
  ) async {
    if (!WebSearchService.needsWebContext(text)) return '';
    try {
      final directUrl = WebSearchService.extractFirstUrl(text);
      if (directUrl != null) {
        assistantMsg.thinking?.steps.add('Fetching ${directUrl.host}');
        notifyListeners();
        final pageText = await _webSearch.fetchPageText(directUrl.toString());
        if (pageText.isEmpty) return '';
        return 'Fetched page content from $directUrl:\n$pageText';
      }
      assistantMsg.thinking?.steps.add('Searching web for context');
      notifyListeners();
      final results = await _webSearch.search(text, maxResults: 4);
      return WebSearchService.formatSearchContext(text, results);
    } catch (_) {
      return '';
    }
  }

  Future<void> _runLocalUsage() async {
    _messages.add(ChatMessage(id: _nextMsgId(), isUser: true, text: '/usage'));
    _todayUsage = await _stateStore.getTodayUsage();
    final buf = StringBuffer('### Usage Summary\n');
    buf.writeln('- **Active backend:** `$activeBackendLabel`');
    if (_contextSize > 0) {
      final pct = (contextRatio * 100).round();
      buf.writeln('- **ACP context:** `$_contextUsed / $_contextSize` ($pct%)');
    } else {
      buf.writeln('- **ACP context:** waiting for first `usage_update`');
    }
    final rem = fallbackRemaining;
    if (rem != null) {
      buf.writeln('- **Fallback cooldown remaining:** `${rem.inMinutes}m ${rem.inSeconds % 60}s`');
    }
    buf.writeln(
      '- **Session fallback tokens:** `$_sessionPromptTokens` in / `$_sessionCompletionTokens` out',
    );
    buf.writeln(
      '- **Today fallback usage:** `${_todayUsage.requests}` requests, `${_todayUsage.totalTokens}` tokens',
    );
    if (_todayUsage.byBackend.isNotEmpty) {
      final parts = _todayUsage.byBackend.entries
          .map((e) => '`${e.key}`: ${e.value}')
          .join(', ');
      buf.writeln('- **By backend today:** $parts');
    }
    final burn = await LocalTools.runCodeburnToday();
    if (burn.ok) {
      buf.writeln('- **Antigravity (local logs):** ${burn.output}');
    }
    buf.writeln('\n*For Antigravity account quota, run `/usage` inside `agy` in a terminal.*');
    _messages.add(
      ChatMessage(id: _nextMsgId(), isUser: false, text: buf.toString()),
    );
    notifyListeners();
  }

  Future<void> _runLocalWebSearch(String query) async {
    _messages.add(
      ChatMessage(id: _nextMsgId(), isUser: true, text: '/web $query'),
    );
    if (query.isEmpty) {
      _messages.add(
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          text: 'Usage: `/web <search query>`',
        ),
      );
      notifyListeners();
      return;
    }
    try {
      final results = await _webSearch.search(query, maxResults: 5);
      if (results.isEmpty) {
        _messages.add(
          ChatMessage(
            id: _nextMsgId(),
            isUser: false,
            text: 'No web results found for `$query`.',
          ),
        );
      } else {
        final buf = StringBuffer('### Web Results: `$query`\n');
        for (var i = 0; i < results.length; i++) {
          final r = results[i];
          buf.writeln('${i + 1}. [${r.title}](${r.url})');
          if (r.snippet.isNotEmpty) buf.writeln('   ${r.snippet}');
        }
        _messages.add(
          ChatMessage(id: _nextMsgId(), isUser: false, text: buf.toString()),
        );
      }
    } catch (e) {
      _messages.add(
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          text: 'Web search failed: `$e`',
        ),
      );
    }
    notifyListeners();
  }

  Future<void> _runLocalFetch(String url) async {
    _messages.add(
      ChatMessage(id: _nextMsgId(), isUser: true, text: '/fetch $url'),
    );
    try {
      final text = await _webSearch.fetchPageText(url, maxChars: 2400);
      _messages.add(
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          text: text.isEmpty
              ? 'No readable text extracted from `$url`.'
              : '### Fetched `$url`\n\n$text',
        ),
      );
    } catch (e) {
      _messages.add(
        ChatMessage(
          id: _nextMsgId(),
          isUser: false,
          text: 'Fetch failed: `$e`',
        ),
      );
    }
    notifyListeners();
  }

  Future<void> _runLocalMemoryList({String query = ''}) async {
    final userCmd = query.isEmpty ? '/memory' : '/memory $query';
    _messages.add(ChatMessage(id: _nextMsgId(), isUser: true, text: userCmd));
    final buf = StringBuffer();
    final memDir = Directory(p.join(_cwd, 'memory'));
    if (!await memDir.exists()) {
      buf.writeln('No `memory/` directory found in `$_cwd`.');
    } else {
      final files = await memDir
          .list()
          .where((e) => e is File && e.path.endsWith('.md'))
          .cast<File>()
          .toList();
      files.sort((a, b) => a.path.compareTo(b.path));
      if (query.isEmpty) {
        if (files.isEmpty) {
          buf.writeln('No `.md` files in `memory/`.');
        } else {
          buf.writeln('**Workspace Memory Files:**');
          for (final f in files) {
            final name = p.basename(f.path);
            final kb = (f.lengthSync() / 1024).toStringAsFixed(1);
            buf.writeln('- `$name` ($kb KB)');
          }
        }
      } else {
        final needle = query.toLowerCase();
        final hits = <String>[];
        for (final f in files) {
          try {
            final lines = await f.readAsLines();
            final name = p.basename(f.path);
            for (var i = 0; i < lines.length; i++) {
              if (lines[i].toLowerCase().contains(needle)) {
                hits.add('- `$name:${i + 1}` ${lines[i].trim()}');
                if (hits.length >= 20) break;
              }
            }
          } catch (_) {}
          if (hits.length >= 20) break;
        }
        buf.writeln(
          hits.isEmpty
              ? 'No workspace `memory/*.md` matches for `$query`.'
              : '**Workspace Memory Matches for `$query`:**\n${hits.join('\n')}',
        );
      }
    }

    final aiMem = await LocalTools.checkAiMemory(query: query);
    buf.writeln('\n**ai-memory:** ${aiMem.ok ? '\n```\n${aiMem.output}\n```' : aiMem.output}');

    _messages.add(
      ChatMessage(id: _nextMsgId(), isUser: false, text: buf.toString().trim()),
    );
    notifyListeners();
  }

  Future<void> _runLocalRtk(String rawArgs) async {
    final trimmed = rawArgs.trim();
    final args = trimmed.isEmpty ? const ['gain'] : LocalTools.splitArgs(trimmed);
    _messages.add(
      ChatMessage(
        id: _nextMsgId(),
        isUser: true,
        text: trimmed.isEmpty ? '/rtk' : '/rtk $trimmed',
      ),
    );
    final res = await LocalTools.runRtk(args, cwd: _cwd);
    _messages.add(
      ChatMessage(
        id: _nextMsgId(),
        isUser: false,
        text: res.ok
            ? '### rtk `${args.join(' ')}`\n```text\n${res.output}\n```'
            : res.output,
      ),
    );
    notifyListeners();
  }

  Future<void> _runLocalScan(String rawTarget) async {
    final target = rawTarget.trim().isEmpty ? '.' : rawTarget.trim();
    _messages.add(
      ChatMessage(
        id: _nextMsgId(),
        isUser: true,
        text: target == '.' ? '/scan' : '/scan $target',
      ),
    );
    final assistantMsg = ChatMessage(
      id: _nextMsgId(),
      isUser: false,
      isStreaming: true,
      thinking: ThinkingState(
        isLive: true,
        phaseLabel: 'Running Skylos scan...',
      ),
    );
    _messages.add(assistantMsg);
    _startBusyState(assistantMsg);
    notifyListeners();

    final res = await LocalTools.runSkylosScan(target, cwd: _cwd);
    assistantMsg.text = res.ok
        ? '### Skylos Scan (`$target`)\n```text\n${res.output}\n```'
        : '### Skylos Scan (`$target`)\n${res.output}';
    _finishAssistantTurn(assistantMsg);
  }

  Future<void> toggleVoice() => _runLocalVoiceToggle();

  Future<void> _runLocalVoiceToggle() async {
    final res = await LocalTools.toggleHandyVoice();
    if (!res.ok) {
      _messages.add(
        ChatMessage(id: _nextMsgId(), isUser: true, text: '/voice'),
      );
      _messages.add(
        ChatMessage(id: _nextMsgId(), isUser: false, text: res.output),
      );
      notifyListeners();
    }
  }

  Future<void> _runLocalDiff() async {
    final assistantMsg = ChatMessage(
      id: _nextMsgId(),
      isUser: false,
      isStreaming: true,
      thinking: ThinkingState(isLive: true, phaseLabel: 'Checking git diff...'),
    );
    _messages.add(assistantMsg);
    _startBusyState(assistantMsg);
    notifyListeners();

    try {
      final rtkBin = await LocalTools.resolveBinary('rtk');
      final statusRes = rtkBin != null
          ? await Process.run(
              rtkBin,
              ['git', 'status', '--short'],
              workingDirectory: _cwd,
            )
          : await Process.run(
              'git',
              ['status', '--short'],
              workingDirectory: _cwd,
            );
      final diffRes = rtkBin != null
          ? await Process.run(
              rtkBin,
              ['git', 'diff', '--stat'],
              workingDirectory: _cwd,
            )
          : await Process.run(
              'git',
              ['diff', '--stat'],
              workingDirectory: _cwd,
            );
      final statusOut = LocalTools.stripAnsi(statusRes.stdout as String).trim();
      final diffOut = LocalTools.stripAnsi(diffRes.stdout as String).trim();
      if (statusRes.exitCode != 0) {
        assistantMsg.text =
            'No Git repository detected in `$workspaceLabel`.';
      } else if (statusOut.isEmpty && diffOut.isEmpty) {
        assistantMsg.text =
            '### Workspace Clean\nNo uncommitted changes in `$workspaceLabel`.';
      } else {
        assistantMsg.text =
            '### Workspace Changes\n```text\n${statusOut.isEmpty ? diffOut : '$statusOut\n\n$diffOut'}\n```';
      }
    } catch (e) {
      assistantMsg.text = 'Could not check diff: `$e`';
    }
    _finishAssistantTurn(assistantMsg);
  }

  Future<List<Map<String, dynamic>>> _buildPromptBlocks(
    String text,
    List<AttachmentItem> items,
  ) async {
    final blocks = <Map<String, dynamic>>[];
    final attachmentNotes = <String>[];

    for (final item in items) {
      if (item.isImage) {
        try {
          final bytes = item.bytes ?? await File(item.path).readAsBytes();
          final mime = item.mimeType ?? _guessImageMime(item.name);
          blocks.add({
            'type': 'image',
            'data': base64Encode(bytes),
            'mimeType': mime,
          });
          attachmentNotes.add('Attached image: `${item.path}`');
        } catch (_) {
          attachmentNotes.add('Attached image path: `${item.path}`');
        }
      } else {
        final file = File(item.path);
        final rel = p.isWithin(_cwd, item.path)
            ? p.relative(item.path, from: _cwd)
            : item.path;
        if (await file.exists()) {
          final size = await file.length();
          if (size <= 64 * 1024 && _looksLikeText(item.name)) {
            try {
              final content = await file.readAsString();
              attachmentNotes.add(
                'Attached file `$rel`:\n```\n$content\n```',
              );
              continue;
            } catch (_) {}
          }
        }
        attachmentNotes.add('Attached file: `$rel`');
      }
    }

    final combined = [
      if (attachmentNotes.isNotEmpty) attachmentNotes.join('\n\n'),
      if (text.isNotEmpty) text else 'Please inspect the attached item(s).',
    ].join('\n\n');

    blocks.insert(0, {'type': 'text', 'text': combined});
    return blocks;
  }

  String _guessImageMime(String name) {
    final ext = p.extension(name).toLowerCase();
    return switch (ext) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      _ => 'image/png',
    };
  }

  bool _looksLikeText(String name) {
    final ext = p.extension(name).toLowerCase();
    const textExts = {
      '.dart', '.py', '.js', '.ts', '.tsx', '.jsx', '.json', '.yaml', '.yml',
      '.md', '.txt', '.csv', '.sh', '.bash', '.zsh', '.html', '.css', '.xml',
      '.cc', '.cpp', '.c', '.h', '.hpp', '.java', '.kt', '.go', '.rs', '.toml',
      '.ini', '.conf', '.env',
    };
    return textExts.contains(ext);
  }

  void stopGeneration() {
    if (!_isBusy) return;
    if (_sessionId != null) {
      _client.cancelSession(_sessionId!);
    }
    _cancelPendingPermissions();
    if (_activeAssistantMsg != null) {
      _finishAssistantTurn(_activeAssistantMsg!);
    } else {
      _stopBusyState();
      notifyListeners();
    }
  }

  void resolvePermission(
    PermissionRequestItem req, {
    required bool allow,
    required bool alwaysForSession,
    bool allowAllForSession = false,
  }) {
    if (req.isResolved) return;

    if (allow && allowAllForSession) {
      _sessionAllowAll = true;
    } else if (allow && alwaysForSession && req.ruleKey.isNotEmpty) {
      _sessionAlwaysAllowedRules.add(req.ruleKey);
    }

    final option = _pickOption(req.options, allow: allow);
    req.isResolved = true;
    req.decisionText = allow
        ? (allowAllForSession
              ? 'Allowed all prompts (this chat)'
              : alwaysForSession
              ? 'Always allowed for ${req.ruleLabel} (this session)'
              : 'Allowed once')
        : 'Denied';

    final completer = _pendingPermissions.remove(req.toolCallId);
    if (completer != null && !completer.isCompleted) {
      completer.complete({
        'outcome': {
          'outcome': 'selected',
          'optionId': option.optionId,
        },
      });
    }
    notifyListeners();
  }

  PermissionOptionItem _pickOption(
    List<PermissionOptionItem> options, {
    required bool allow,
  }) {
    if (allow) {
      return options.firstWhere(
        (o) => o.kind.contains('allow') || o.optionId == 'allow',
        orElse: () => options.isNotEmpty
            ? options.first
            : const PermissionOptionItem(
                optionId: 'allow',
                name: 'Allow',
                kind: 'allow_once',
              ),
      );
    }
    return options.firstWhere(
      (o) => o.kind.contains('reject') || o.kind.contains('deny') || o.optionId == 'deny',
      orElse: () => options.isNotEmpty
          ? options.last
          : const PermissionOptionItem(
              optionId: 'deny',
              name: 'Deny',
              kind: 'reject_once',
            ),
    );
  }

  void _startBusyState(ChatMessage msg) {
    _isBusy = true;
    elapsedSecondsNotifier.value = 0.0;
    _thinkingStopwatch = Stopwatch()..start();
    _thinkingTimer?.cancel();
    _thinkingTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final thinking = msg.thinking;
      if (thinking != null && thinking.isLive && _thinkingStopwatch != null) {
        final secs = _thinkingStopwatch!.elapsedMilliseconds / 1000.0;
        thinking.elapsedSeconds = secs;
        elapsedSecondsNotifier.value = secs;
      }
    });
  }

  void _stopBusyState() {
    _isBusy = false;
    _thinkingTimer?.cancel();
    _thinkingTimer = null;
    _thinkingStopwatch?.stop();
    _thinkingStopwatch = null;
    elapsedSecondsNotifier.value = 0.0;
  }

  void _finishAssistantTurn(
    ChatMessage msg, {
    bool triggerAutoCompact = true,
  }) {
    if (msg.thinking != null) {
      if (_thinkingStopwatch != null) {
        msg.thinking!.elapsedSeconds =
            _thinkingStopwatch!.elapsedMilliseconds / 1000.0;
      }
      msg.thinking!.isLive = false;
    }
    msg.isStreaming = false;
    if (_activeAssistantMsg == msg) {
      _activeAssistantMsg = null;
    }
    _stopBusyState();
    if (!_isCustomTitle && _messages.isNotEmpty) {
      _chatTitle = SmartChatNamer.generateTitle(_messages, cwd: _cwd);
    }
    unawaited(_saveCurrentChat());
    notifyListeners();

    if (triggerAutoCompact && shouldAutoCompact()) {
      unawaited(_runAutoCompact());
      return;
    }
    if (_queuedPrompts.isNotEmpty) {
      final next = _queuedPrompts.removeAt(0);
      _attachments
        ..clear()
        ..addAll(next.attachments);
      unawaited(sendPrompt(next.text));
    }
  }

  @visibleForTesting
  void updateContextUsageForTest(int used, int size) {
    _contextUsed = used;
    _contextSize = size;
  }

  @visibleForTesting
  bool shouldAutoCompact() {
    if (_isAutoCompacting || !isOnline || sessionId == null) return false;
    if (_contextSize <= 0) return false;
    final ratio = _contextUsed / _contextSize;
    if (ratio < 0.70) return false;
    final cooldownDelta = (_contextSize * 0.10).round();
    return _autoCompactedAtUsed == 0 ||
        _contextUsed >= (_autoCompactedAtUsed + cooldownDelta);
  }

  Future<void> _runAutoCompact() async {
    if (_sessionId == null || _isBusy || _isAutoCompacting) return;
    _isAutoCompacting = true;
    _autoCompactedAtUsed = _contextUsed;

    final compactMsg = ChatMessage(
      id: _nextMsgId(),
      isUser: false,
      isStreaming: true,
      modelLabel: 'Auto-Compact',
      thinking: ThinkingState(
        isLive: true,
        phaseLabel: 'Auto-compacting context...',
      ),
    );
    _activeAssistantMsg = compactMsg;
    _messages.add(compactMsg);
    _startBusyState(compactMsg);
    notifyListeners();

    try {
      await _client.sendPrompt(_sessionId!, const [
        {'type': 'text', 'text': '/compact'},
      ]);
    } catch (e) {
      if (compactMsg.text.isEmpty) {
        compactMsg.text = 'Auto-compact skipped: `$e`';
      }
    } finally {
      _isAutoCompacting = false;
      _finishAssistantTurn(compactMsg, triggerAutoCompact: false);
    }
  }

  void _forgetSudoCredentials() {
    if (_askpassServer == null || Platform.isWindows) return;
    try {
      Process.runSync('sudo', const ['-k']);
    } catch (_) {}
  }

  void _cancelPendingPermissions() {
    if (_pendingPermissions.isEmpty) return;
    final copy = Map<String, Completer<Map<String, dynamic>>>.from(
      _pendingPermissions,
    );
    _pendingPermissions.clear();
    for (final completer in copy.values) {
      if (!completer.isCompleted) {
        completer.complete({
          'outcome': {'outcome': 'cancelled'},
        });
      }
    }
    for (final msg in _messages) {
      for (final req in msg.permissionRequests) {
        if (!req.isResolved) {
          req.isResolved = true;
          req.decisionText = 'Cancelled';
        }
      }
    }
  }

  Future<Map<String, dynamic>> _handleServerRequest(
    Object id,
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method != 'session/request_permission') {
      throw AcpException('Unsupported client method: $method', code: -32601);
    }

    final toolCall = params['toolCall'] is Map<String, dynamic>
        ? params['toolCall'] as Map<String, dynamic>
        : <String, dynamic>{};
    final toolCallId =
        toolCall['toolCallId'] as String? ?? 'perm_${_nextMsgId()}';
    final name = toolCall['name'] as String? ?? 'tool';
    final title = toolCall['title'] as String? ?? name;
    final rawInput = toolCall['rawInput'] is Map<String, dynamic>
        ? toolCall['rawInput'] as Map<String, dynamic>
        : <String, dynamic>{};

    final rawOptions = params['options'] as List<dynamic>? ?? const [];
    final options = rawOptions.whereType<Map<String, dynamic>>().map((o) {
      return PermissionOptionItem(
        optionId: o['optionId'] as String? ?? 'allow',
        name: o['name'] as String? ?? 'Allow',
        kind: o['kind'] as String? ?? 'allow_once',
      );
    }).toList();

    final cmdLine =
        (rawInput['CommandLine'] ?? rawInput['command'] ?? title).toString();
    final (ruleKey, ruleLabel) = _derivePermissionRule(name, cmdLine);

    if (_sessionAllowAll || _sessionAlwaysAllowedRules.contains(ruleKey)) {
      final allowOpt = _pickOption(options, allow: true);
      return {
        'outcome': {
          'outcome': 'selected',
          'optionId': allowOpt.optionId,
        },
      };
    }

    final reqItem = PermissionRequestItem(
      rpcId: id,
      toolCallId: toolCallId,
      title: _formatPermissionTitle(name, rawInput),
      commandSummary: cmdLine,
      ruleKey: ruleKey,
      ruleLabel: ruleLabel,
      options: options,
    );

    final targetMsg = _ensureActiveAssistantMessage();
    targetMsg.permissionRequests.add(reqItem);
    if (targetMsg.thinking != null) {
      targetMsg.thinking!.phaseLabel = 'Waiting for permission...';
    }
    notifyListeners();

    final completer = Completer<Map<String, dynamic>>();
    _pendingPermissions[toolCallId] = completer;
    return completer.future;
  }

  (String, String) _derivePermissionRule(String toolName, String cmdLine) {
    if (toolName == 'run_command' || toolName == 'execute') {
      final tokens = cmdLine.trim().split(RegExp(r'\s+'));
      String exe = toolName;
      for (final token in tokens) {
        if (token.isEmpty) continue;
        if (token.contains('=') && !token.startsWith('-')) continue;
        if (token == 'sudo' || token == 'env') continue;
        exe = p.basename(token);
        break;
      }
      return ('cmd:$exe', exe);
    }
    return ('tool:$toolName', toolName);
  }

  String _formatPermissionTitle(String name, Map<String, dynamic> rawInput) {
    if (name == 'run_command') {
      final summary = rawInput['toolSummary'] as String?;
      if (summary != null && summary.isNotEmpty) {
        return 'Permission Required ($summary)';
      }
      return 'Permission Required (Terminal)';
    }
    return 'Permission Required ($name)';
  }

  void _handleNotification(String method, Map<String, dynamic> params) {
    if (method != 'session/update') return;
    if (_suppressReplayUpdates) return;
    final update = params['update'] is Map<String, dynamic>
        ? params['update'] as Map<String, dynamic>
        : <String, dynamic>{};
    final kind = update['sessionUpdate'] as String? ?? '';

    switch (kind) {
      case 'available_commands_update':
        final raw = update['availableCommands'] as List<dynamic>? ?? const [];
        final parsed = raw
            .whereType<Map<String, dynamic>>()
            .map(
              (c) => SlashCommandItem(
                name: c['name'] as String? ?? '',
                description: c['description'] as String? ?? '',
              ),
            )
            .where((c) => c.name.isNotEmpty)
            .toList();
        const localCmds = [
          SlashCommandItem(
            name: 'voice',
            description: 'Toggle Handy offline voice dictation',
          ),
          SlashCommandItem(
            name: 'scan',
            description: 'Run Skylos static and security scan',
          ),
          SlashCommandItem(
            name: 'rtk',
            description: 'Compact read, diff, or gain via rtk',
          ),
          SlashCommandItem(
            name: 'memory',
            description: 'Inspect or search workspace memory',
          ),
          SlashCommandItem(
            name: 'handoff',
            description: 'Save session handoff note',
          ),
          SlashCommandItem(
            name: 'fetch',
            description: 'Fetch text from a public URL',
          ),
          SlashCommandItem(
            name: 'web',
            description: 'Search the web via fallback',
          ),
          SlashCommandItem(
            name: 'usage',
            description: 'Show context and token usage',
          ),
          SlashCommandItem(
            name: 'model',
            description: 'Switch model tier',
          ),
          SlashCommandItem(
            name: 'diff',
            description: 'View workspace changes',
          ),
        ];
        for (final cmd in localCmds) {
          if (!parsed.any((c) => c.name == cmd.name)) {
            parsed.insert(0, cmd);
          }
        }
        _availableCommands = parsed;
        notifyListeners();
        break;

      case 'user_message_chunk':
        if (!_isReplaying) break;
        final content = update['content'] is Map<String, dynamic>
            ? update['content'] as Map<String, dynamic>
            : <String, dynamic>{};
        final chunkText = content['text'] as String? ?? '';
        if (_messages.isNotEmpty && _messages.last.isUser) {
          _messages.last.text += chunkText;
        } else {
          _messages.add(
            ChatMessage(id: _nextMsgId(), isUser: true, text: chunkText),
          );
        }
        _activeAssistantMsg = null;
        notifyListeners();
        break;

      case 'agent_thought_chunk':
        final content = update['content'] is Map<String, dynamic>
            ? update['content'] as Map<String, dynamic>
            : <String, dynamic>{};
        final chunkText = content['text'] as String? ?? '';
        final target = _ensureActiveAssistantMessage();
        target.thinking ??= ThinkingState(isLive: !_isReplaying);
        target.thinking!.phaseLabel = 'Reasoning...';
        target.thinking!.thoughtBuffer += chunkText;
        notifyListeners();
        break;

      case 'tool_call':
      case 'tool_call_update':
        _applyToolUpdate(update);
        break;

      case 'usage_update':
        _contextUsed = (update['used'] as num?)?.toInt() ?? _contextUsed;
        _contextSize = (update['size'] as num?)?.toInt() ?? _contextSize;
        break;

      case 'agent_message_chunk':
        final content = update['content'] is Map<String, dynamic>
            ? update['content'] as Map<String, dynamic>
            : <String, dynamic>{};
        final chunkText = content['text'] as String? ?? '';
        final target = _ensureActiveAssistantMessage();
        if (target.thinking != null && !_isReplaying) {
          target.thinking!.phaseLabel = 'Drafting response...';
        }
        target.text += chunkText;
        notifyListeners();
        break;
    }
  }

  void _applyToolUpdate(Map<String, dynamic> update) {
    final toolCallId = update['toolCallId'] as String? ?? '';
    if (toolCallId.isEmpty) return;

    final target = _ensureActiveAssistantMessage();
    if (target.thinking != null && !_isReplaying) {
      target.thinking!.phaseLabel = 'Running tools...';
    }

    final existingIdx = target.toolSteps.indexWhere((t) => t.id == toolCallId);
    final name = update['name'] as String? ?? 'tool';
    final title = update['title'] as String? ?? name;
    final toolKind = update['kind'] as String? ?? 'tool';
    final rawStatus = update['status'] as String? ?? 'in_progress';
    final status = switch (rawStatus) {
      'completed' => ToolStatus.completed,
      'failed' || 'error' => ToolStatus.failed,
      'pending' => ToolStatus.pending,
      _ => ToolStatus.inProgress,
    };

    final rawInput = update['rawInput'] is Map<String, dynamic>
        ? update['rawInput'] as Map<String, dynamic>
        : <String, dynamic>{};
    final rawOutput = update['rawOutput'] is Map<String, dynamic>
        ? update['rawOutput'] as Map<String, dynamic>
        : <String, dynamic>{};

    final cmdLine =
        (rawInput['CommandLine'] ?? rawInput['command'])?.toString();
    final filePath =
        (rawInput['Path'] ?? rawInput['TargetFile'] ?? rawInput['path'])
            ?.toString();
    final outputText = _extractToolOutput(rawOutput, update['content']);
    final diffs = _extractDiffs(name, rawInput, update['content']);

    if (existingIdx >= 0) {
      final step = target.toolSteps[existingIdx];
      if (title.isNotEmpty) step.title = title;
      if (toolKind.isNotEmpty) step.kind = toolKind;
      step.status = status;
      if (cmdLine != null && cmdLine.isNotEmpty) step.commandLine = cmdLine;
      if (filePath != null && filePath.isNotEmpty) step.filePath = filePath;
      if (outputText != null && outputText.isNotEmpty) step.output = outputText;
      if (diffs.isNotEmpty) step.diffs = diffs;
    } else {
      target.toolSteps.add(
        ToolStep(
          id: toolCallId,
          name: name,
          title: title,
          kind: toolKind,
          status: status,
          commandLine: cmdLine,
          filePath: filePath,
          output: outputText,
          diffs: diffs,
        ),
      );
    }

    if (target.thinking != null) {
      final stepSummary = filePath != null
          ? '$name ${p.basename(filePath)}'
          : title;
      if (stepSummary.isNotEmpty &&
          !target.thinking!.steps.contains(stepSummary)) {
        target.thinking!.steps = [...target.thinking!.steps, stepSummary];
      }
    }
    notifyListeners();
  }

  String? _extractToolOutput(
    Map<String, dynamic> rawOutput,
    dynamic rawContent,
  ) {
    final direct = rawOutput['output'];
    if (direct is String && direct.trim().isNotEmpty) {
      return direct.trim();
    }
    if (rawContent is List) {
      final buffer = StringBuffer();
      for (final item in rawContent) {
        if (item is Map<String, dynamic>) {
          final inner = item['content'];
          if (inner is Map<String, dynamic> && inner['text'] is String) {
            buffer.writeln((inner['text'] as String).trim());
          } else if (item['text'] is String) {
            buffer.writeln((item['text'] as String).trim());
          }
        }
      }
      final result = buffer.toString().trim();
      if (result.isNotEmpty) return result;
    }
    return null;
  }

  List<DiffLine> _extractDiffs(
    String name,
    Map<String, dynamic> rawInput,
    dynamic rawContent,
  ) {
    final lines = <DiffLine>[];
    if (rawContent is List) {
      for (final item in rawContent) {
        if (item is Map<String, dynamic> && item['type'] == 'diff') {
          final oldText = (item['oldText'] as String? ?? '').trim();
          final newText = (item['newText'] as String? ?? '').trim();
          if (oldText.isNotEmpty) {
            for (final l in oldText.split('\n').take(6)) {
              lines.add(DiffLine(text: '- $l', isAdd: false));
            }
          }
          if (newText.isNotEmpty) {
            for (final l in newText.split('\n').take(6)) {
              lines.add(DiffLine(text: '+ $l', isAdd: true));
            }
          }
        }
      }
    }
    if (lines.isEmpty && (name == 'edit_file' || name == 'write_file')) {
      final target = (rawInput['Target'] as String? ?? '').trim();
      final replacement = (rawInput['Replacement'] as String? ?? '').trim();
      if (target.isNotEmpty) {
        for (final l in target.split('\n').take(4)) {
          lines.add(DiffLine(text: '- $l', isAdd: false));
        }
      }
      if (replacement.isNotEmpty) {
        for (final l in replacement.split('\n').take(4)) {
          lines.add(DiffLine(text: '+ $l', isAdd: true));
        }
      }
    }
    return lines;
  }

  ChatMessage _ensureActiveAssistantMessage() {
    if (_activeAssistantMsg != null) return _activeAssistantMsg!;
    if (_messages.isNotEmpty && !_messages.last.isUser && _isReplaying) {
      _activeAssistantMsg = _messages.last;
      return _activeAssistantMsg!;
    }
    final created = ChatMessage(
      id: _nextMsgId(),
      isUser: false,
      isStreaming: !_isReplaying,
      thinking: _isReplaying ? null : ThinkingState(isLive: true),
    );
    _activeAssistantMsg = created;
    _messages.add(created);
    return created;
  }

  void _handleDisconnect(String reason) {
    _isOnline = false;
    _sessionId = null;
    _connectionError = reason;
    _cancelPendingPermissions();
    if (_activeAssistantMsg != null) {
      _finishAssistantTurn(_activeAssistantMsg!);
    } else {
      _stopBusyState();
      notifyListeners();
    }
  }

  String _nextMsgId() => 'msg_${++_msgSeq}';

  @override
  void dispose() {
    unawaited(_remoteServer?.stop());
    _thinkingTimer?.cancel();
    _fallbackResetTimer?.cancel();
    elapsedSecondsNotifier.dispose();
    _cancelPendingPermissions();
    final hadAskpass = _askpassServer != null;
    unawaited(_askpassServer?.dispose());
    unawaited(_client.dispose());
    if (hadAskpass && !Platform.isWindows) {
      try {
        Process.runSync('sudo', const ['-k']);
      } catch (_) {}
    }
    super.dispose();
  }
}
