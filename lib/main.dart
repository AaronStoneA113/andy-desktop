import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'models/chat_models.dart';
import 'services/app_config.dart';
import 'state/chat_controller.dart';
import 'theme/andy_theme.dart';
import 'widgets/background_fx.dart';
import 'widgets/composer.dart';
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
        _jumpToBottomSettled(3);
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
                ThinkingHaloOverlay(isBusy: _controller.isBusy),
                Column(
                  children: [
                    AndyTopBar(key: _topBarKey, controller: _controller),
                    Expanded(
                      child: Stack(
                        children: [
                          _controller.messages.isEmpty
                              ? WelcomeScreen(
                                  controller: _controller,
                                  onSelectStarter: _prefillStarter,
                                )
                              : NotificationListener<ScrollNotification>(
                                  onNotification: (notification) {
                                    if (notification is UserScrollNotification &&
                                        notification.direction ==
                                            ScrollDirection.forward) {
                                      _isNearBottom = false;
                                    } else if (notification
                                            is ScrollUpdateNotification &&
                                        (notification.scrollDelta ?? 0) < -1) {
                                      _isNearBottom = false;
                                    } else if (notification
                                        is ScrollMetricsNotification) {
                                      final metrics = notification.metrics;
                                      final viewportChanged =
                                          _lastViewportHeight != null &&
                                          metrics.viewportDimension !=
                                              _lastViewportHeight;
                                      _lastViewportHeight =
                                          metrics.viewportDimension;
                                      if (viewportChanged &&
                                          _isNearBottom &&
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
                                    scrollController: _scrollController,
                                  ),
                                ),
                          Positioned(
                            right: 24,
                            bottom: 16,
                            child: IgnorePointer(
                              ignoring: !_showScrollBottom,
                              child: AnimatedOpacity(
                                opacity: _showScrollBottom ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 160),
                                child: AnimatedSlide(
                                  offset: _showScrollBottom
                                      ? Offset.zero
                                      : const Offset(0, 0.25),
                                  duration: const Duration(milliseconds: 160),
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
