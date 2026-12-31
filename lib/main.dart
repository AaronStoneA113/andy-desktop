import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'models/chat_models.dart';
import 'services/app_config.dart';
import 'services/desktop_control.dart';
import 'state/chat_controller.dart';
import 'theme/andy_theme.dart';
import 'widgets/background_fx.dart';
import 'widgets/composer.dart';
import 'widgets/markdown_view.dart';
import 'widgets/message_list.dart';
import 'widgets/setup_wizard.dart';
import 'widgets/top_bar.dart';
import 'widgets/welcome_screen.dart';

void main(List<String> args) {
  String? initialCwd;
  for (int i = 0; i < args.length; i++) {
    if (args[i] == '--cwd' && i + 1 < args.length) {
      initialCwd = args[i + 1];
      break;
    }
    if (!args[i].startsWith('-') && Directory(args[i]).existsSync()) {
      initialCwd = Directory(args[i]).absolute.path;
      break;
    }
  }
  runApp(AndyApp(initialCwd: initialCwd));
}

class AndyApp extends StatelessWidget {
  const AndyApp({super.key, this.initialCwd});

  final String? initialCwd;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Andy',
      debugShowCheckedModeBanner: false,
      theme: buildAndyTheme(),
      home: AndyChatScreen(initialCwd: initialCwd),
    );
  }
}

class AndyChatScreen extends StatefulWidget {
  const AndyChatScreen({super.key, this.initialCwd});

  final String? initialCwd;

  @override
  State<AndyChatScreen> createState() => _AndyChatScreenState();
}

class _AndyChatScreenState extends State<AndyChatScreen> {
  late final ChatController _controller;
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _composerController = TextEditingController();
  final FocusNode _composerFocusNode = FocusNode();
  final GlobalKey<AndyTopBarState> _topBarKey = GlobalKey<AndyTopBarState>();
  final GlobalKey<AndyComposerState> _composerKey =
      GlobalKey<AndyComposerState>();

  bool _isDraggingOver = false;
  bool _showScrollBottom = false;
  bool _isNearBottom = true;
  int _lastMsgCount = 0;
  int _lastContentLen = 0;
  double? _lastViewportHeight;
  bool _isMiniOverlay = false;
  double _overlayOpacity = 0.88;
  bool _pinInitialLoad = false;
  Timer? _pinInitialTimer;
  static const _windowChannel = MethodChannel('com.andy.desktop/window');

  void _engageInitialPin() {
    _pinInitialLoad = true;
    _isNearBottom = true;
    _pinInitialTimer?.cancel();
    _pinInitialTimer = Timer(const Duration(milliseconds: 700), () {
      _pinInitialLoad = false;
    });
  }

  Future<void> _cycleOverlayOpacity() async {
    const steps = [0.50, 0.70, 0.88, 0.96];
    final currentIndex = steps.indexWhere((v) => (_overlayOpacity - v).abs() < 0.03);
    final next = steps[(currentIndex + 1) % steps.length];
    setState(() => _overlayOpacity = next);
    try {
      await _windowChannel.invokeMethod('setOverlayOpacity', next);
    } catch (_) {}
  }

  Future<void> _toggleMiniOverlay() async {
    final next = !_isMiniOverlay;
    if (!next && _isNearBottom) {
      _engageInitialPin();
    }
    setState(() => _isMiniOverlay = next);
    try {
      await _windowChannel.invokeMethod('setMiniOverlay', next);
      if (next) {
        await _windowChannel.invokeMethod('setOverlayOpacity', _overlayOpacity);
      }
    } catch (_) {}
    if (!next && _isNearBottom) {
      _jumpToBottomSettled(4);
    }
  }

  @override
  void initState() {
    super.initState();
    _controller = ChatController(
      initialCwd: widget.initialCwd,
      onAskpassPrompt: _showPasswordDialog,
      onOpenSetup: _openSetupWizard,
    );
    _controller.addListener(_onControllerUpdate);
    _scrollController.addListener(_updateScrollBottomButton);
    HardwareKeyboard.instance.addHandler(_handleGlobalKeyEvent);
    unawaited(_controller.init());
    unawaited(_maybeOpenFirstRunSetup());
  }

  Future<void> _maybeOpenFirstRunSetup() async {
    final config = await AppConfig.load();
    if (!config.setupCompleted && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSetupWizard();
      });
    }
  }

  Future<void> _openSetupWizard() async {
    if (!mounted) return;
    final config = await AppConfig.load();
    if (!mounted) return;
    await showDialog<AppConfig>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SetupWizardDialog(initialConfig: config),
    );
  }

  Future<String?> _showPasswordDialog(String promptText) async {
    if (!mounted) return null;
    final pwController = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AskpassDialog(
        promptText: promptText,
        controller: pwController,
      ),
    );
    pwController.clear();
    pwController.dispose();
    return result;
  }

  @override
  void dispose() {
    _pinInitialTimer?.cancel();
    HardwareKeyboard.instance.removeHandler(_handleGlobalKeyEvent);
    _controller.removeListener(_onControllerUpdate);
    _controller.dispose();
    _scrollController.removeListener(_updateScrollBottomButton);
    _scrollController.dispose();
    _composerController.dispose();
    _composerFocusNode.dispose();
    super.dispose();
  }

  void _prefillStarter(String starter) {
    _composerController.text = starter;
    _composerController.selection = TextSelection.collapsed(
      offset: starter.length,
    );
    _composerFocusNode.requestFocus();
  }

  bool _handleGlobalKeyEvent(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;

    final kb = HardwareKeyboard.instance;
    final onlyCtrl = kb.isControlPressed &&
        !kb.isAltPressed &&
        !kb.isMetaPressed &&
        !kb.isShiftPressed;
    final noMods = !kb.isControlPressed &&
        !kb.isAltPressed &&
        !kb.isMetaPressed &&
        !kb.isShiftPressed;

    if (onlyCtrl && event.logicalKey == LogicalKeyboardKey.keyK) {
      if (!_controller.isConnecting) {
        _topBarKey.currentState?.dismissOverlays();
        unawaited(_topBarKey.currentState?.openHistoryDialog());
      }
      return true;
    }

    if (onlyCtrl && event.logicalKey == LogicalKeyboardKey.keyN) {
      if (!_controller.isConnecting) {
        _topBarKey.currentState?.dismissOverlays();
        unawaited(_controller.newChat());
        _composerFocusNode.requestFocus();
      }
      return true;
    }

    if (noMods && event.logicalKey == LogicalKeyboardKey.escape) {
      if (_topBarKey.currentState?.dismissOverlays() == true) {
        return true;
      }
      if (_composerKey.currentState?.dismissPopup() == true) {
        return true;
      }
      if (_controller.isBusy) {
        _controller.stopGeneration();
        return true;
      }
      return false;
    }

    if (_composerFocusNode.hasFocus) return false;

    final primaryCtx = FocusManager.instance.primaryFocus?.context;
    if (primaryCtx != null &&
        (primaryCtx.widget is EditableText ||
            primaryCtx.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return false;
    }

    if (event.logicalKey == LogicalKeyboardKey.keyV && onlyCtrl) {
      _composerFocusNode.requestFocus();
      unawaited(_pasteFromGlobalClipboard());
      return true;
    }
    if (kb.isControlPressed || kb.isAltPressed || kb.isMetaPressed) {
      return false;
    }

    final ch = event.character;
    if (ch == null || ch.isEmpty) return false;
    final code = ch.codeUnitAt(0);
    if (code < 0x20 || code == 0x7f) return false;

    _composerFocusNode.requestFocus();
    _insertComposerText(ch);
    return true;
  }

  void _insertComposerText(String text) {
    final value = _composerController.value;
    final sel = value.selection;
    final start = sel.isValid ? sel.start : value.text.length;
    final end = sel.isValid ? sel.end : value.text.length;
    final nextText = value.text.replaceRange(start, end, text);
    _composerController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  Future<void> _pasteFromGlobalClipboard() async {
    final pastedImg = await _controller.pasteClipboardImage();
    if (pastedImg || !mounted) return;
    final textData = await Clipboard.getData(Clipboard.kTextPlain);
    final text = textData?.text;
    if (text != null && text.isNotEmpty && mounted) {
      _insertComposerText(text);
    }
  }

  void _updateScrollBottomButton() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final gap = pos.maxScrollExtent - pos.pixels;
    if (gap < 24) {
      _isNearBottom = true;
    } else if (gap > 60) {
      _isNearBottom = false;
    }
    final shouldShow = gap > 80;
    if (shouldShow != _showScrollBottom && mounted) {
      setState(() => _showScrollBottom = shouldShow);
    }
  }

  void _onControllerUpdate() {
    final msgs = _controller.messages;
    final msgCount = msgs.length;
    final contentLen = msgs.isEmpty
        ? 0
        : msgs.last.text.length +
              msgs.last.toolSteps.length +
              msgs.last.permissionRequests.length;

    final prevCount = _lastMsgCount;
    final addedMsg = msgCount != _lastMsgCount;
    final grew = contentLen != _lastContentLen;
    _lastMsgCount = msgCount;
    _lastContentLen = contentLen;

    if (addedMsg || grew) {
      final isInitialOrBulkLoad =
          (prevCount == 0 && msgCount > 0) || (msgCount - prevCount > 1);
      if (isInitialOrBulkLoad) {
        _engageInitialPin();
        _jumpToBottomSettled(5);
        return;
      }
      final shouldFollow = addedMsg || _isNearBottom;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;
        final pos = _scrollController.position;
        if (shouldFollow) {
          _scrollController.animateTo(
            pos.maxScrollExtent,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
          );
        }
        _updateScrollBottomButton();
      });
    }
  }

  void _jumpToBottomSettled(int remainingPasses) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final pos = _scrollController.position;
      if ((pos.maxScrollExtent - pos.pixels).abs() > 1) {
        _scrollController.jumpTo(pos.maxScrollExtent);
      }
      _updateScrollBottomButton();
      if (remainingPasses > 1) {
        _jumpToBottomSettled(remainingPasses - 1);
      }
    });
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    _isNearBottom = true;
    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  AttachmentCategory _classifyPath(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    const imgExts = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'};
    const codeExts = {
      '.py', '.dart', '.js', '.ts', '.tsx', '.jsx', '.json', '.md', '.sh',
      '.yaml', '.yml', '.html', '.css', '.c', '.cpp', '.h', '.java', '.go',
      '.rs',
    };
    const docExts = {'.pdf', '.txt', '.csv', '.doc', '.docx'};
    if (imgExts.contains(ext)) return AttachmentCategory.img;
    if (codeExts.contains(ext)) return AttachmentCategory.code;
    if (docExts.contains(ext)) return AttachmentCategory.doc;
    return AttachmentCategory.file;
  }

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      onDragEntered: (_) => setState(() => _isDraggingOver = true),
      onDragExited: (_) => setState(() => _isDraggingOver = false),
      onDragDone: (details) {
        setState(() => _isDraggingOver = false);
        for (final file in details.files) {
          if (file.path.isEmpty) continue;
          _controller.addAttachment(
            AttachmentItem(
              category: _classifyPath(file.path),
              name: file.name,
              path: file.path,
            ),
          );
        }
      },
      child: Scaffold(
        backgroundColor: AndyColors.bgApp,
        body: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return Stack(
              children: [
                Offstage(
                  offstage: _isMiniOverlay,
                  child: AnimatedOpacity(
                    opacity: _isMiniOverlay ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: AnimatedScale(
                      scale: _isMiniOverlay ? 0.96 : 1.0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: Stack(
                        children: [
                          ThinkingHaloOverlay(isBusy: _controller.isBusy),
                          Column(
                            children: [
                              AndyTopBar(
                                key: _topBarKey,
                                controller: _controller,
                                onToggleMiniOverlay: _toggleMiniOverlay,
                              ),
                              Expanded(
                                child: Stack(
                                  children: [
                                    _controller.messages.isEmpty
                                        ? WelcomeScreen(
                                            controller: _controller,
                                            onSelectStarter: _prefillStarter,
                                          )
                                        : NotificationListener<
                                            ScrollNotification
                                          >(
                                            onNotification: (notification) {
                                              if (notification
                                                      is UserScrollNotification &&
                                                  notification.direction ==
                                                      ScrollDirection.forward) {
                                                _pinInitialLoad = false;
                                                _isNearBottom = false;
                                              } else if (notification
                                                      is ScrollUpdateNotification &&
                                                  (notification.scrollDelta ??
                                                          0) <
                                                      -1) {
                                                _pinInitialLoad = false;
                                                _isNearBottom = false;
                                              } else if (notification
                                                  is ScrollMetricsNotification) {
                                                final metrics =
                                                    notification.metrics;
                                                final viewportChanged =
                                                    _lastViewportHeight !=
                                                        null &&
                                                    metrics.viewportDimension !=
                                                        _lastViewportHeight;
                                                _lastViewportHeight =
                                                    metrics.viewportDimension;
                                                if ((_pinInitialLoad ||
                                                        (viewportChanged &&
                                                            _isNearBottom)) &&
                                                    (metrics.maxScrollExtent -
                                                                metrics.pixels)
                                                            .abs() >
                                                        1) {
                                                  _jumpToBottomSettled(2);
                                                }
                                              }
                                              return false;
                                            },
                                            child: ChatMessageList(
                                              controller: _controller,
                                              scrollController:
                                                  _scrollController,
                                            ),
                                          ),
                                    Positioned(
                                      right: 24,
                                      bottom: 16,
                                      child: IgnorePointer(
                                        ignoring: !_showScrollBottom,
                                        child: AnimatedOpacity(
                                          opacity: _showScrollBottom ? 1.0 : 0.0,
                                          duration: const Duration(
                                            milliseconds: 160,
                                          ),
                                          child: AnimatedSlide(
                                            offset: _showScrollBottom
                                                ? Offset.zero
                                                : const Offset(0, 0.25),
                                            duration: const Duration(
                                              milliseconds: 160,
                                            ),
                                            child: _ScrollBottomButton(
                                              onTap: _scrollToBottom,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              AndyComposer(
                                key: _composerKey,
                                controller: _controller,
                                isDraggingOver: _isDraggingOver,
                                textController: _composerController,
                                inputFocusNode: _composerFocusNode,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  ignoring: !_isMiniOverlay,
                  child: AnimatedOpacity(
                    opacity: _isMiniOverlay ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: AnimatedScale(
                      scale: _isMiniOverlay ? 1.0 : 0.94,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: _MiniOverlayHud(
                        controller: _controller,
                        textController: _composerController,
                        opacity: _overlayOpacity,
                        onCycleOpacity: _cycleOverlayOpacity,
                        onExpand: _toggleMiniOverlay,
                        onDragStart: () {
                          unawaited(_windowChannel.invokeMethod('startDrag'));
                        },
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ScrollBottomButton extends StatefulWidget {
  const _ScrollBottomButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ScrollBottomButton> createState() => _ScrollBottomButtonState();
}

class _ScrollBottomButtonState extends State<_ScrollBottomButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Tooltip(
          message: 'Scroll to bottom',
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AndyColors.bgSurface,
              shape: BoxShape.circle,
              border: Border.all(
                color: _hovered ? AndyColors.accent : AndyColors.border,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0xB3000000),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: const Icon(
              Icons.arrow_downward_rounded,
              size: 16,
              color: AndyColors.accent,
            ),
          ),
        ),
      ),
    );
  }
}

class _AskpassDialog extends StatelessWidget {
  const _AskpassDialog({
    required this.promptText,
    required this.controller,
  });

  final String promptText;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AndyColors.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AndyColors.accent),
      ),
      title: const Text(
        'Authentication Required',
        style: TextStyle(
          color: AndyColors.textHeading,
          fontSize: 15.5,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              promptText,
              style: const TextStyle(
                color: AndyColors.textReply,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              style: const TextStyle(
                color: AndyColors.textUser,
                fontSize: 14,
              ),
              onSubmitted: (val) => Navigator.of(context).pop(val),
              decoration: InputDecoration(
                hintText: 'Enter sudo password',
                hintStyle: const TextStyle(color: AndyColors.textDim),
                filled: true,
                fillColor: AndyColors.bgCode,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AndyColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AndyColors.accent),
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Sent locally to sudo only. Never saved or added to chat.',
              style: TextStyle(
                color: AndyColors.textDim,
                fontSize: 11.5,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text(
            'Cancel',
            style: TextStyle(color: AndyColors.textMuted),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AndyColors.accent,
            foregroundColor: AndyColors.buttonDarkText,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: const Text(
            'Authenticate',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _MiniOverlayHud extends StatelessWidget {
  const _MiniOverlayHud({
    required this.controller,
    required this.textController,
    required this.opacity,
    required this.onCycleOpacity,
    required this.onExpand,
    required this.onDragStart,
  });

  final ChatController controller;
  final TextEditingController textController;
  final double opacity;
  final VoidCallback onCycleOpacity;
  final VoidCallback onExpand;
  final VoidCallback onDragStart;

  @override
  Widget build(BuildContext context) {
    final latestAssistant = controller.messages.reversed.firstWhere(
      (m) => !m.isUser && m.text.trim().isNotEmpty,
      orElse: () => ChatMessage(
        id: 'empty',
        isUser: false,
        text: 'Ready — ask anything or capture screen.',
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: AndyColors.bgSurface,
        border: Border.all(color: AndyColors.accentBorder),
      ),
      child: Column(
        children: [
          GestureDetector(
            onPanStart: (_) => onDragStart(),
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: const BoxDecoration(
                color: AndyColors.bgApp,
                border: Border(bottom: BorderSide(color: AndyColors.border)),
              ),
              child: Row(
                children: [
                  const Text(
                    'Andy Overlay',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AndyColors.accent,
                    ),
                  ),
                  if (controller.isBusy) ...[
                    const SizedBox(width: 8),
                    Text(
                      controller.busyPhaseLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AndyColors.textMuted,
                      ),
                    ),
                  ],
                  const Spacer(),
                  GestureDetector(
                    onTap: onCycleOpacity,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AndyColors.bgSurface,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: AndyColors.border),
                      ),
                      child: Text(
                        '${(opacity * 100).round()}%',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: AndyColors.textMuted,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    icon: const Icon(
                      Icons.screenshot_monitor_rounded,
                      size: 14,
                      color: AndyColors.textMuted,
                    ),
                    onPressed: () async {
                      final path = await DesktopControl.captureScreen();
                      if (path != null) {
                        controller.addAttachment(
                          AttachmentItem(
                            category: AttachmentCategory.img,
                            name: p.basename(path),
                            path: path,
                          ),
                        );
                      }
                    },
                  ),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    icon: const Icon(
                      Icons.open_in_full_rounded,
                      size: 14,
                      color: AndyColors.textUser,
                    ),
                    onPressed: onExpand,
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(10),
              child: Align(
                alignment: Alignment.topLeft,
                child: AndyMarkdownView(
                  markdown: latestAssistant.text,
                  isStreaming: latestAssistant.isStreaming,
                ),
              ),
            ),
          ),
          if (controller.attachments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (int i = 0; i < controller.attachments.length; i++)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AndyColors.bgApp,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AndyColors.accentBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'IMG · ${controller.attachments[i].name}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: AndyColors.accent,
                            ),
                          ),
                          const SizedBox(width: 4),
                          GestureDetector(
                            onTap: () => controller.removeAttachmentAt(i),
                            child: const Icon(
                              Icons.close,
                              size: 11,
                              color: AndyColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AndyColors.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: textController,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AndyColors.textUser,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Reply from overlay...',
                      hintStyle: TextStyle(
                        color: AndyColors.textDim,
                        fontSize: 12.5,
                      ),
                      isDense: true,
                      border: InputBorder.none,
                    ),
                    onSubmitted: (val) {
                      if (val.trim().isEmpty &&
                          controller.attachments.isEmpty) {
                        return;
                      }
                      textController.clear();
                      unawaited(controller.sendPrompt(val));
                    },
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  icon: const Icon(
                    Icons.arrow_upward_rounded,
                    size: 16,
                    color: AndyColors.accent,
                  ),
                  onPressed: () {
                    final val = textController.text;
                    if (val.trim().isEmpty && controller.attachments.isEmpty) {
                      return;
                    }
                    textController.clear();
                    unawaited(controller.sendPrompt(val));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
