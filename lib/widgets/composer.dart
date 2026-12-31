import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../models/chat_models.dart';
import '../services/composer_spellcheck.dart';
import '../services/desktop_control.dart';
import '../state/chat_controller.dart';
import '../theme/andy_theme.dart';
import 'brand_icons.dart';

class AndyComposer extends StatefulWidget {
  const AndyComposer({
    super.key,
    required this.controller,
    required this.isDraggingOver,
    this.textController,
    this.inputFocusNode,
  });

  final ChatController controller;
  final bool isDraggingOver;
  final TextEditingController? textController;
  final FocusNode? inputFocusNode;

  @override
  State<AndyComposer> createState() => AndyComposerState();
}

class AndyComposerState extends State<AndyComposer> {
  final AspellSpellCheckService _spellCheckService = AspellSpellCheckService();
  late final TextEditingController _textController;
  late final bool _ownsTextController;
  late final FocusNode _inputFocusNode;
  late final bool _ownsFocusNode;
  final LayerLink _popupLink = LayerLink();

  bool _hasFocus = false;
  bool _hasText = false;
  bool _launchingArrow = false;
  OverlayEntry? _activePopup;
  String? _activePopupKind; // 'attach' | 'slash' | 'workspace' | 'atfile'

  final List<String> _promptHistory = [];
  int _historyCursor = -1;
  String _draftBeforeHistory = '';
  final Map<String, bool> _attachmentExistsCache = {};
  ({String word, TextRange range, List<String> suggestions})? _activeSpelling;
  int _spellCheckTicket = 0;
  int _autoCorrectTicket = 0;
  String _lastAutoCheckedText = '';
  Timer? _selectionSpellTimer;

  bool _cachedImageExists(AttachmentItem item) {
    if (!item.isImage || item.path.isEmpty) return false;
    return _attachmentExistsCache.putIfAbsent(
      item.path,
      () => File(item.path).existsSync(),
    );
  }

  List<String> _cachedWorkspaceFiles = const [];
  String? _cachedWorkspaceCwd;
  bool _scanningWorkspace = false;
  List<String> _atFileMatches = const [];
  int _atStartOffset = 0;
  int _atEndOffset = 0;

  @override
  void initState() {
    super.initState();
    _ownsTextController = widget.textController == null;
    _textController = widget.textController ?? TextEditingController();
    _ownsFocusNode = widget.inputFocusNode == null;
    _inputFocusNode = widget.inputFocusNode ?? FocusNode();
    _inputFocusNode.onKeyEvent = (node, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.tab &&
          _activePopupKind == 'atfile' &&
          _atFileMatches.isNotEmpty) {
        _selectAtFile(_atFileMatches.first);
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.arrowUp &&
          _activePopupKind == null &&
          _promptHistory.isNotEmpty &&
          (_textController.text.isEmpty ||
              _textController.selection.baseOffset == 0 ||
              _historyCursor >= 0)) {
        if (_historyCursor == -1) {
          _draftBeforeHistory = _textController.text;
          _historyCursor = _promptHistory.length - 1;
        } else if (_historyCursor > 0) {
          _historyCursor--;
        }
        final recalled = _promptHistory[_historyCursor];
        _textController.value = TextEditingValue(
          text: recalled,
          selection: TextSelection.collapsed(offset: recalled.length),
        );
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.arrowDown &&
          _activePopupKind == null &&
          _historyCursor >= 0) {
        if (_historyCursor < _promptHistory.length - 1) {
          _historyCursor++;
          final recalled = _promptHistory[_historyCursor];
          _textController.value = TextEditingValue(
            text: recalled,
            selection: TextSelection.collapsed(offset: recalled.length),
          );
        } else {
          _historyCursor = -1;
          _textController.value = TextEditingValue(
            text: _draftBeforeHistory,
            selection: TextSelection.collapsed(
              offset: _draftBeforeHistory.length,
            ),
          );
        }
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.tab &&
          _activePopupKind == 'slash') {
        final raw = _textController.text;
        if (raw.startsWith('/')) {
          final filter = raw.substring(1).toLowerCase();
          final matches = widget.controller.availableCommands
              .where((c) => c.name.toLowerCase().startsWith(filter))
              .toList();
          if (matches.isNotEmpty) {
            final completed = '/${matches.first.name} ';
            _textController.value = TextEditingValue(
              text: completed,
              selection: TextSelection.collapsed(offset: completed.length),
            );
            _closePopup();
            return KeyEventResult.handled;
          }
        }
      }
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.keyV &&
          HardwareKeyboard.instance.isControlPressed &&
          !HardwareKeyboard.instance.isAltPressed &&
          !HardwareKeyboard.instance.isMetaPressed &&
          !HardwareKeyboard.instance.isShiftPressed) {
        unawaited(widget.controller.pasteClipboardImage());
        return KeyEventResult.ignored;
      }
      if (event is KeyDownEvent &&
          (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
        final isModified =
            HardwareKeyboard.instance.isShiftPressed ||
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isAltPressed ||
            HardwareKeyboard.instance.isMetaPressed;
        if (!isModified) {
          if (widget.controller.isBusy) {
            if (_textController.text.trim().isNotEmpty ||
                widget.controller.attachments.isNotEmpty) {
              unawaited(_queuePrompt());
            }
          } else {
            unawaited(_submitOrStop());
          }
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    };
    _textController.addListener(_onTextChanged);
    _inputFocusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (mounted) {
      setState(() => _hasFocus = _inputFocusNode.hasFocus);
    }
  }

  void _onTextChanged() {
    final text = _textController.text;
    final hasText = text.trim().isNotEmpty;
    if (hasText != _hasText && mounted) {
      setState(() => _hasText = hasText);
    }

    if (text.startsWith('/') && !text.contains(' ') && !text.contains('\n')) {
      _showSlashMenu(filter: text.substring(1));
      return;
    } else if (_activePopupKind == 'slash') {
      _closePopup();
    }

    final selOffset = _textController.selection.isValid
        ? _textController.selection.baseOffset
        : text.length;
    final prefix = selOffset >= 0 && selOffset <= text.length
        ? text.substring(0, selOffset)
        : text;
    final atMatch = RegExp(r'(^|\s)@([^\s]*)$').firstMatch(prefix);
    if (atMatch != null) {
      final leading = atMatch.group(1) ?? '';
      final filter = atMatch.group(2) ?? '';
      _atStartOffset = atMatch.start + leading.length;
      _atEndOffset = selOffset;
      unawaited(_showAtFileMenu(filter: filter));
    } else if (_activePopupKind == 'atfile') {
      _closePopup();
    }

    _selectionSpellTimer?.cancel();
    final tok = text.trimLeft().startsWith('/')
        ? null
        : CustomDictionary.wordAt(text, selOffset);
    if (tok == null || tok.word.length < 3) {
      if (_activeSpelling != null && mounted) {
        setState(() => _activeSpelling = null);
      }
    } else {
      final cached = _spellCheckService.suggestionsFor(tok.word);
      if (cached != null) {
        if (mounted &&
            (_activeSpelling?.word != tok.word ||
                _activeSpelling?.range != tok.range)) {
          setState(() {
            _activeSpelling = (
              word: tok.word,
              range: tok.range,
              suggestions: cached,
            );
          });
        }
      } else {
        // Debounce checking the word under cursor/selection so fast typing
        // doesn't flicker before a word is finished.
        final ticket = ++_spellCheckTicket;
        _selectionSpellTimer = Timer(const Duration(milliseconds: 220), () {
          unawaited(_resolveActiveSpelling(ticket, tok));
        });
      }
    }
  }

  Future<void> _resolveActiveSpelling(
    int ticket,
    ({String word, TextRange range}) tok,
  ) async {
    final suggs = await _spellCheckService.checkWordSuggestions(tok.word);
    if (!mounted || ticket != _spellCheckTicket) return;
    final cur = _textController.value;
    final curTok = CustomDictionary.wordAt(
      cur.text,
      cur.selection.isValid ? cur.selection.baseOffset : -1,
    );
    if (curTok == null ||
        curTok.word != tok.word ||
        curTok.range != tok.range) {
      return;
    }
    if (suggs == null) {
      if (_activeSpelling != null) setState(() => _activeSpelling = null);
    } else {
      setState(() {
        _activeSpelling = (
          word: tok.word,
          range: tok.range,
          suggestions: suggs,
        );
      });
    }
  }

  Future<void> _maybeAsyncAutoCorrect(
    String snapshotText,
    int wordStart,
    int wordEnd,
    String word,
  ) async {
    final ticket = ++_autoCorrectTicket;
    final corrected = await _spellCheckService.autoCorrectWord(word);
    if (!mounted || ticket != _autoCorrectTicket || corrected == null) return;

    final cur = _textController.value;
    if (cur.text != snapshotText || !cur.selection.isCollapsed) return;
    if (wordEnd > cur.text.length ||
        cur.text.substring(wordStart, wordEnd) != word) {
      return;
    }

    final newText = cur.text.replaceRange(wordStart, wordEnd, corrected);
    final delta = corrected.length - word.length;
    _lastAutoCheckedText = newText;
    _textController.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: (cur.selection.baseOffset + delta).clamp(0, newText.length),
      ),
    );
  }

  @override
  void dispose() {
    _selectionSpellTimer?.cancel();
    _closePopup();
    _textController.removeListener(_onTextChanged);
    _inputFocusNode.removeListener(_onFocusChanged);
    if (_ownsTextController) {
      _textController.dispose();
    }
    if (_ownsFocusNode) {
      _inputFocusNode.dispose();
    }
    super.dispose();
  }

  bool dismissPopup() {
    if (_activePopup == null && _activePopupKind == null) return false;
    _closePopup();
    return true;
  }

  void _closePopup() {
    _activePopup?.remove();
    _activePopup = null;
    if (_activePopupKind != null && mounted) {
      setState(() => _activePopupKind = null);
    } else {
      _activePopupKind = null;
    }
  }

  void _toggleAttachMenu() {
    if (_activePopupKind == 'attach') {
      _closePopup();
      return;
    }
    _showOverlay(
      kind: 'attach',
      width: 280,
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PopupMenuItem(
            title: 'Image',
            desc: '.png .jpg .webp',
            onTap: () {
              _closePopup();
              _pickFiles(AttachmentCategory.img);
            },
          ),
          _PopupMenuItem(
            title: 'Code / Config',
            desc: '.py .dart .json .md',
            onTap: () {
              _closePopup();
              _pickFiles(AttachmentCategory.code);
            },
          ),
          _PopupMenuItem(
            title: 'Document / PDF',
            desc: '.pdf .txt .csv',
            onTap: () {
              _closePopup();
              _pickFiles(AttachmentCategory.doc);
            },
          ),
          _PopupMenuItem(
            title: 'Workspace File (@)',
            desc: 'Pick from ${p.basename(widget.controller.cwd)}',
            onTap: () {
              _closePopup();
              _showWorkspaceFilePicker();
            },
          ),
        ],
      ),
    );
  }

  void _toggleSlashMenu() {
    if (_activePopupKind == 'slash') {
      _closePopup();
      return;
    }
    _showSlashMenu();
    _inputFocusNode.requestFocus();
  }

  void _showSlashMenu({String filter = ''}) {
    final query = filter.toLowerCase();
    final items = widget.controller.availableCommands
        .where(
          (c) =>
              query.isEmpty ||
              c.name.toLowerCase().contains(query) ||
              c.description.toLowerCase().contains(query),
        )
        .take(12)
        .toList();

    if (items.isEmpty) {
      _closePopup();
      return;
    }

    _showOverlay(
      kind: 'slash',
      width: 340,
      builder: (_) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: items.map((cmd) {
              return _PopupMenuItem(
                title: '/${cmd.name}',
                desc: cmd.description,
                onTap: () {
                  _textController.text = '/${cmd.name} ';
                  _textController.selection = TextSelection.collapsed(
                    offset: _textController.text.length,
                  );
                  _closePopup();
                  _inputFocusNode.requestFocus();
                },
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  Future<void> _showAtFileMenu({required String filter}) async {
    final cwd = widget.controller.cwd;
    if (_cachedWorkspaceCwd != cwd && !_scanningWorkspace) {
      _scanningWorkspace = true;
      _cachedWorkspaceFiles = await _scanWorkspaceFiles(cwd);
      _cachedWorkspaceCwd = cwd;
      _scanningWorkspace = false;
      if (!mounted) return;
    }

    final query = filter.toLowerCase();
    final matches = _cachedWorkspaceFiles
        .where((fullPath) {
          final rel = p.relative(fullPath, from: cwd).toLowerCase();
          return query.isEmpty || rel.contains(query);
        })
        .take(10)
        .toList();

    _atFileMatches = matches;
    if (matches.isEmpty) {
      if (_activePopupKind == 'atfile') _closePopup();
      return;
    }

    _showOverlay(
      kind: 'atfile',
      width: 380,
      builder: (_) => ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: matches.map((fullPath) {
              final rel = p.relative(fullPath, from: cwd);
              return _PopupMenuItem(
                title: p.basename(fullPath),
                desc: rel,
                onTap: () => _selectAtFile(fullPath),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  void _selectAtFile(String fullPath) {
    final rel = p.relative(fullPath, from: widget.controller.cwd);
    final raw = _textController.text;
    final start = _atStartOffset.clamp(0, raw.length);
    final end = _atEndOffset.clamp(start, raw.length);
    final replacement = '@$rel ';
    final nextText = raw.replaceRange(start, end, replacement);
    _textController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + replacement.length),
    );
    widget.controller.addAttachment(
      AttachmentItem(
        category: AttachmentCategory.file,
        name: rel,
        path: fullPath,
      ),
    );
    _closePopup();
    _inputFocusNode.requestFocus();
  }

  Future<void> _showWorkspaceFilePicker() async {
    final files = await _scanWorkspaceFiles(widget.controller.cwd);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _WorkspaceFileDialog(
        cwd: widget.controller.cwd,
        files: files,
        onPick: (filePath) {
          widget.controller.addAttachment(
            AttachmentItem(
              category: AttachmentCategory.file,
              name: p.relative(filePath, from: widget.controller.cwd),
              path: filePath,
            ),
          );
          _inputFocusNode.requestFocus();
        },
      ),
    );
  }

  Future<List<String>> _scanWorkspaceFiles(String root) async {
    final results = <String>[];
    final skipDirs = {'.git', '.dart_tool', 'build', 'node_modules', '.idea'};
    try {
      await for (final entity in Directory(root).list(
        recursive: true,
        followLinks: false,
      )) {
        final rel = p.relative(entity.path, from: root);
        final parts = p.split(rel);
        if (parts.any(skipDirs.contains)) continue;
        if (entity is File) {
          results.add(entity.path);
          if (results.length >= 250) break;
        }
      }
    } catch (_) {}
    results.sort();
    return results;
  }

  void _showOverlay({
    required String kind,
    required double width,
    required WidgetBuilder builder,
  }) {
    _activePopup?.remove();
    _activePopupKind = kind;
    if (mounted) setState(() {});

    _activePopup = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _closePopup,
            ),
          ),
          CompositedTransformFollower(
            link: _popupLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topLeft,
            followerAnchor: Alignment.bottomLeft,
            offset: const Offset(0, -10),
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: width,
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AndyColors.bgSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AndyColors.border),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0xB3000000),
                      blurRadius: 32,
                      offset: Offset(0, 12),
                    ),
                  ],
                ),
                child: builder(context),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_activePopup!);
  }

  Future<void> _pickFiles(AttachmentCategory category) async {
    List<PlatformFile> files = const [];
    switch (category) {
      case AttachmentCategory.img:
        files = await FilePicker.pickFiles(
          type: FileType.image,
          initialDirectory: widget.controller.cwd,
        );
        break;
      case AttachmentCategory.code:
        files = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: [
            'py', 'dart', 'js', 'ts', 'json', 'md', 'sh', 'yaml', 'yml', 'html', 'css', 'txt',
          ],
          initialDirectory: widget.controller.cwd,
        );
        break;
      case AttachmentCategory.doc:
        files = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['pdf', 'txt', 'csv', 'doc', 'docx'],
          initialDirectory: widget.controller.cwd,
        );
        break;
      case AttachmentCategory.file:
        files = await FilePicker.pickFiles(
          initialDirectory: widget.controller.cwd,
        );
        break;
    }

    for (final f in files) {
      if (f.path == null) continue;
      widget.controller.addAttachment(
        AttachmentItem(
          category: category,
          name: f.name,
          path: f.path!,
        ),
      );
    }
    _inputFocusNode.requestFocus();
  }

  Future<void> _queuePrompt() async {
    final text = _textController.text;
    if (text.trim().isEmpty && widget.controller.attachments.isEmpty) return;
    final trimmed = text.trim();
    if (trimmed.isNotEmpty &&
        (_promptHistory.isEmpty || _promptHistory.last != trimmed)) {
      _promptHistory.add(trimmed);
    }
    _historyCursor = -1;
    _draftBeforeHistory = '';
    _textController.clear();
    _closePopup();
    await widget.controller.sendPrompt(text);
    _inputFocusNode.requestFocus();
  }

  Future<void> _submitOrStop() async {
    if (widget.controller.isBusy) {
      widget.controller.stopGeneration();
      return;
    }
    final text = _textController.text;
    if (text.trim().isEmpty && widget.controller.attachments.isEmpty) return;

    final trimmed = text.trim();
    if (trimmed.isNotEmpty &&
        (_promptHistory.isEmpty || _promptHistory.last != trimmed)) {
      _promptHistory.add(trimmed);
    }
    _historyCursor = -1;
    _draftBeforeHistory = '';

    setState(() => _launchingArrow = true);
    Future.delayed(const Duration(milliseconds: 180), () {
      if (mounted) setState(() => _launchingArrow = false);
    });

    _textController.clear();
    _closePopup();
    await widget.controller.sendPrompt(text);
    _inputFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final isBusy = ctrl.isBusy;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [AndyColors.bgApp, Color(0x00000000)],
          stops: [0.75, 1.0],
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1160),
          child: CompositedTransformTarget(
            link: _popupLink,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AndyColors.bgSurface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  width: widget.isDraggingOver ? 1.5 : 1.0,
                  color: (widget.isDraggingOver || _hasFocus)
                      ? AndyColors.accent
                      : AndyColors.border,
                ),
                boxShadow: [
                  const BoxShadow(
                    color: Color(0xB3000000),
                    blurRadius: 40,
                    offset: Offset(0, 14),
                  ),
                  if (widget.isDraggingOver)
                    const BoxShadow(
                      color: Color(0x2EFABD2F),
                      blurRadius: 24,
                    ),
                ],
              ),
              child: Stack(
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (ctrl.queuedPrompts.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (int i = 0; i < ctrl.queuedPrompts.length; i++)
                                _QueuedChip(
                                  prompt: ctrl.queuedPrompts[i],
                                  onRemove: () => ctrl.removeQueuedPrompt(i),
                                ),
                            ],
                          ),
                        ),
                      if (ctrl.attachments.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (int i = 0; i < ctrl.attachments.length; i++)
                                _AttachmentChip(
                                  item: ctrl.attachments[i],
                                  hasImgFile: _cachedImageExists(
                                    ctrl.attachments[i],
                                  ),
                                  onRemove: () {
                                    _attachmentExistsCache.remove(
                                      ctrl.attachments[i].path,
                                    );
                                    ctrl.removeAttachmentAt(i);
                                  },
                                ),
                            ],
                          ),
                        ),
                      if (_activeSpelling != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AndyColors.bgApp,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AndyColors.border),
                            ),
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final s in _activeSpelling!.suggestions)
                                  InkWell(
                                    onTap: () {
                                      final sp = _activeSpelling!;
                                      final text = _textController.text;
                                      if (sp.range.end <= text.length) {
                                        final next = text.replaceRange(
                                          sp.range.start,
                                          sp.range.end,
                                          s,
                                        );
                                        _textController.value =
                                            TextEditingValue(
                                          text: next,
                                          selection: TextSelection.collapsed(
                                            offset: (sp.range.start + s.length)
                                                .toInt(),
                                          ),
                                        );
                                      }
                                      setState(() => _activeSpelling = null);
                                    },
                                    borderRadius: BorderRadius.circular(5),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AndyColors.accent
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(
                                          color: AndyColors.accent
                                              .withValues(alpha: 0.4),
                                        ),
                                      ),
                                      child: Text(
                                        s,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AndyColors.accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                InkWell(
                                  onTap: () async {
                                    final sp = _activeSpelling;
                                    if (sp == null) return;
                                    await CustomDictionary.add(sp.word);
                                    if (!mounted) return;
                                    setState(() => _activeSpelling = null);
                                    final cur = _textController.value;
                                    _textController.value = cur.copyWith(
                                      text: '${cur.text} ',
                                    );
                                    _textController.value = cur;
                                  },
                                  borderRadius: BorderRadius.circular(5),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AndyColors.bgSurface,
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: AndyColors.border,
                                      ),
                                    ),
                                    child: Text(
                                      '+ Add "${_activeSpelling!.word}"',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                        color: AndyColors.textMuted,
                                      ),
                                    ),
                                  ),
                                ),
                                InkWell(
                                  onTap: () =>
                                      setState(() => _activeSpelling = null),
                                  borderRadius: BorderRadius.circular(4),
                                  child: const Padding(
                                    padding: EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.close,
                                      size: 13,
                                      color: AndyColors.textDim,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 5),
                            child: AnimatedRotation(
                              turns: _hasText ? (12 / 360) : 0,
                              duration: const Duration(milliseconds: 200),
                              child: AnimatedScale(
                                scale: _hasText ? 1.12 : 1.0,
                                duration: const Duration(milliseconds: 200),
                                child: GeminiSparkleIcon(
                                  size: 15,
                                  solidColor: _hasText
                                      ? AndyColors.accent
                                      : AndyColors.textDim,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: TextField(
                              controller: _textController,
                              focusNode: _inputFocusNode,
                              autofocus: true,
                              minLines: 2,
                              maxLines: 6,
                              keyboardType: TextInputType.multiline,
                              spellCheckConfiguration: SpellCheckConfiguration(
                                spellCheckService: _spellCheckService,
                              ),
                              contextMenuBuilder: (context, editableState) {
                                final val = editableState.textEditingValue;
                                final tok = CustomDictionary.wordAt(
                                  val.text,
                                  val.selection.baseOffset,
                                );
                                final suggs = tok != null
                                    ? _spellCheckService.suggestionsFor(
                                        tok.word,
                                      )
                                    : null;
                                return _CompactComposerContextMenu(
                                  anchor: editableState
                                      .contextMenuAnchors
                                      .primaryAnchor,
                                  buttonItems:
                                      editableState.contextMenuButtonItems,
                                  flaggedWord: suggs != null ? tok?.word : null,
                                  suggestions: suggs ?? const [],
                                  onSelectSuggestion: (replacement) {
                                    if (tok == null) return;
                                    final newText = val.text.replaceRange(
                                      tok.range.start,
                                      tok.range.end,
                                      replacement,
                                    );
                                    _textController.value = TextEditingValue(
                                      text: newText,
                                      selection: TextSelection.collapsed(
                                        offset: (tok.range.start +
                                                replacement.length)
                                            .toInt(),
                                      ),
                                    );
                                    editableState.hideToolbar();
                                  },
                                  onAddToDictionary: () async {
                                    if (tok == null) return;
                                    await CustomDictionary.add(tok.word);
                                    editableState.hideToolbar();
                                    final cur = _textController.value;
                                    _textController.value = cur.copyWith(
                                      text: '${cur.text} ',
                                    );
                                    _textController.value = cur;
                                  },
                                );
                              },
                              onChanged: (value) {
                                final sel = _textController.selection;
                                if (!sel.isCollapsed || sel.baseOffset < 2) {
                                  return;
                                }
                                final res = ComposerAutoCorrect.apply(
                                  value,
                                  sel.baseOffset,
                                );
                                if (res != null) {
                                  _lastAutoCheckedText = res.text;
                                  _textController.value = TextEditingValue(
                                    text: res.text,
                                    selection: TextSelection.collapsed(
                                      offset: res.cursorOffset,
                                    ),
                                  );
                                  return;
                                }
                                if (value == _lastAutoCheckedText ||
                                    value.trimLeft().startsWith('/')) {
                                  return;
                                }
                                final prefix =
                                    value.substring(0, sel.baseOffset);
                                if ('`'.allMatches(prefix).length.isOdd) return;
                                final m = RegExp(
                                  r'(^|[\s(\[>])([A-Za-z]{3,})([\s.,!?;:])$',
                                ).firstMatch(prefix);
                                if (m != null) {
                                  final lead = m.group(1)!;
                                  final word = m.group(2)!;
                                  if (lead == '/' || lead == '_') return;
                                  final wStart = m.start + lead.length;
                                  final wEnd = wStart + word.length;
                                  unawaited(
                                    _maybeAsyncAutoCorrect(
                                      value,
                                      wStart,
                                      wEnd,
                                      word,
                                    ),
                                  );
                                }
                              },
                              style: const TextStyle(
                                fontSize: 14.5,
                                height: 1.5,
                                color: AndyColors.textUser,
                              ),
                              decoration: const InputDecoration(
                                hintText:
                                    'Message Andy... (Enter sends, Shift+Enter newline, / commands)',
                                hintStyle: TextStyle(
                                  color: AndyColors.textDim,
                                  fontSize: 14,
                                ),
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  vertical: 2,
                                ),
                                border: InputBorder.none,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.only(top: 6),
                        decoration: const BoxDecoration(
                          border: Border(
                            top: BorderSide(color: Color(0x0DFFFFFF)),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                _ClipButton(
                                  active: _activePopupKind == 'attach',
                                  onTap: _toggleAttachMenu,
                                ),
                                const SizedBox(width: 8),
                                _SlashButton(
                                  active: _activePopupKind == 'slash',
                                  onTap: _toggleSlashMenu,
                                ),
                                const SizedBox(width: 8),
                                _VoiceButton(
                                  onTap: () => unawaited(ctrl.toggleVoice()),
                                ),
                                const SizedBox(width: 8),
                                _ScreenCaptureButton(
                                  onTap: () async {
                                    final path =
                                        await DesktopControl.captureScreen();
                                    if (path != null) {
                                      ctrl.addAttachment(
                                        AttachmentItem(
                                          category: AttachmentCategory.img,
                                          name: p.basename(path),
                                          path: path,
                                        ),
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isBusy && _hasText) ...[
                                  MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: _queuePrompt,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AndyColors.accentSoft,
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(
                                            color: AndyColors.accentBorder,
                                          ),
                                        ),
                                        child: const Text(
                                          'Queue',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: AndyColors.accent,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                if (isBusy) ...[
                                  RepaintBoundary(
                                    child: _BusyDots(
                                      label: ctrl.busyPhaseLabel,
                                      elapsedNotifier:
                                          ctrl.elapsedSecondsNotifier,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                ],
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: _submitOrStop,
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 150),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isBusy
                                            ? AndyColors.red
                                            : AndyColors.accent,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            isBusy ? 'Stop' : 'Send',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: isBusy
                                                  ? Colors.white
                                                  : AndyColors.buttonDarkText,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          AnimatedSlide(
                                            offset: _launchingArrow
                                                ? const Offset(0, -0.3)
                                                : Offset.zero,
                                            duration: const Duration(
                                              milliseconds: 180,
                                            ),
                                            child: Icon(
                                              isBusy
                                                  ? Icons.stop_rounded
                                                  : Icons.arrow_upward_rounded,
                                              size: 14,
                                              color: isBusy
                                                  ? Colors.white
                                                  : AndyColors.buttonDarkText,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (widget.isDraggingOver)
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xE60A0A0A),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Drop file or image to attach',
                          style: TextStyle(
                            color: AndyColors.accent,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BusyDots extends StatefulWidget {
  const _BusyDots({
    required this.label,
    required this.elapsedNotifier,
  });

  final String label;
  final ValueNotifier<double> elapsedNotifier;

  @override
  State<_BusyDots> createState() => _BusyDotsState();
}

class _BusyDotsState extends State<_BusyDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cleanLabel = widget.label.length > 26
        ? '${widget.label.substring(0, 25)}...'
        : widget.label;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final phase = _controller.value * 2 * math.pi;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (i) {
                final wave = 0.5 + 0.5 * math.sin(phase - i * 0.9);
                return Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 4),
                  child: Transform.translate(
                    offset: Offset(0, -2.5 * wave),
                    child: Transform.scale(
                      scale: 0.78 + 0.32 * wave,
                      child: Opacity(
                        opacity: 0.38 + 0.62 * wave,
                        child: Container(
                          width: 5.5,
                          height: 5.5,
                          decoration: const BoxDecoration(
                            color: AndyColors.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            );
          },
        ),
        const SizedBox(width: 8),
        ValueListenableBuilder<double>(
          valueListenable: widget.elapsedNotifier,
          builder: (context, elapsed, _) {
            final secs = elapsed.floor();
            final elapsedText = secs >= 60
                ? '${secs ~/ 60}m ${secs % 60}s'
                : '${secs}s';
            return Text(
              '$cleanLabel · $elapsedText',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: AndyColors.textMuted,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({
    required this.item,
    required this.hasImgFile,
    required this.onRemove,
  });

  final AttachmentItem item;
  final bool hasImgFile;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AndyColors.bgUser,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: AndyColors.borderUser),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasImgFile) ...[
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    backgroundColor: AndyColors.bgSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AndyColors.border),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: 1080,
                        maxHeight: 620,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 10, 6),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  item.name,
                                  style: const TextStyle(
                                    color: AndyColors.textHeading,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: AndyColors.textMuted,
                                  ),
                                  onPressed: () => Navigator.of(context).pop(),
                                ),
                              ],
                            ),
                          ),
                          Flexible(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(
                                  File(item.path),
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.file(
                    File(item.path),
                    width: 28,
                    height: 28,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 7),
          ] else ...[
            Text(
              item.category.label,
              style: const TextStyle(
                color: AndyColors.accent,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              item.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AndyColors.textUser,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 6),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onRemove,
              child: const Text(
                '×',
                style: TextStyle(
                  color: AndyColors.textMuted,
                  fontSize: 14,
                  height: 1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QueuedChip extends StatelessWidget {
  const _QueuedChip({required this.prompt, required this.onRemove});

  final QueuedPrompt prompt;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final preview = prompt.text.isNotEmpty
        ? prompt.text
        : '${prompt.attachments.length} attachment(s)';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AndyColors.accentSoft,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: AndyColors.accentBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'QUEUED',
            style: TextStyle(
              color: AndyColors.accent,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Text(
              preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AndyColors.textUser,
                fontSize: 12,
              ),
            ),
          ),
          const SizedBox(width: 6),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onRemove,
              child: const Text(
                '×',
                style: TextStyle(
                  color: AndyColors.textMuted,
                  fontSize: 14,
                  height: 1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClipButton extends StatelessWidget {
  const _ClipButton({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 32,
          height: 30,
          decoration: BoxDecoration(
            color: active ? AndyColors.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? AndyColors.accent : AndyColors.border,
            ),
          ),
          child: Icon(
            Icons.attach_file_rounded,
            size: 16,
            color: active ? AndyColors.accent : AndyColors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _SlashButton extends StatelessWidget {
  const _SlashButton({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active ? AndyColors.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? AndyColors.accent : AndyColors.border,
            ),
          ),
          child: Text(
            '/ Commands',
            style: TextStyle(
              fontSize: 12,
              color: active ? AndyColors.accent : AndyColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _VoiceButton extends StatefulWidget {
  const _VoiceButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_VoiceButton> createState() => _VoiceButtonState();
}

class _VoiceButtonState extends State<_VoiceButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Toggle voice dictation (Handy)',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: _hovered ? AndyColors.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: _hovered ? AndyColors.accent : AndyColors.border,
              ),
            ),
            child: Icon(
              Icons.mic_none_rounded,
              size: 16,
              color: _hovered ? AndyColors.accent : AndyColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _PopupMenuItem extends StatefulWidget {
  const _PopupMenuItem({
    required this.title,
    required this.desc,
    required this.onTap,
  });

  final String title;
  final String desc;
  final VoidCallback onTap;

  @override
  State<_PopupMenuItem> createState() => _PopupMenuItemState();
}

class _PopupMenuItemState extends State<_PopupMenuItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: _hovered ? AndyColors.bgUser : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                widget.title,
                style: TextStyle(
                  fontSize: 12.5,
                  color: _hovered ? AndyColors.textUser : AndyColors.textReply,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  widget.desc,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AndyColors.textDim,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceFileDialog extends StatefulWidget {
  const _WorkspaceFileDialog({
    required this.cwd,
    required this.files,
    required this.onPick,
  });

  final String cwd;
  final List<String> files;
  final ValueChanged<String> onPick;

  @override
  State<_WorkspaceFileDialog> createState() => _WorkspaceFileDialogState();
}

class _WorkspaceFileDialogState extends State<_WorkspaceFileDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final filtered = widget.files
        .where((f) {
          final rel = p.relative(f, from: widget.cwd).toLowerCase();
          return _query.isEmpty || rel.contains(_query.toLowerCase());
        })
        .take(50)
        .toList();

    return Dialog(
      backgroundColor: AndyColors.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AndyColors.border),
      ),
      child: SizedBox(
        width: 520,
        height: 420,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Attach Workspace File',
                style: TextStyle(
                  color: AndyColors.textHeading,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                autofocus: true,
                style: const TextStyle(
                  color: AndyColors.textUser,
                  fontSize: 13.5,
                ),
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Filter files in ${p.basename(widget.cwd)}...',
                  hintStyle: const TextStyle(color: AndyColors.textDim),
                  filled: true,
                  fillColor: AndyColors.bgCode,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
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
              const SizedBox(height: 10),
              Expanded(
                child: ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final fullPath = filtered[index];
                    final rel = p.relative(fullPath, from: widget.cwd);
                    return ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7),
                      ),
                      hoverColor: AndyColors.bgUser,
                      title: Text(
                        rel,
                        style: const TextStyle(
                          fontFamily: 'JetBrains Mono',
                          fontSize: 12.5,
                          color: AndyColors.textReply,
                        ),
                      ),
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onPick(fullPath);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactComposerContextMenu extends StatelessWidget {
  const _CompactComposerContextMenu({
    required this.anchor,
    required this.buttonItems,
    required this.flaggedWord,
    required this.suggestions,
    required this.onSelectSuggestion,
    required this.onAddToDictionary,
  });

  final Offset anchor;
  final List<ContextMenuButtonItem> buttonItems;
  final String? flaggedWord;
  final List<String> suggestions;
  final ValueChanged<String> onSelectSuggestion;
  final VoidCallback onAddToDictionary;

  @override
  Widget build(BuildContext context) {
    return TextSelectionToolbar(
      anchorAbove: anchor,
      anchorBelow: anchor,
      toolbarBuilder: (context, child) {
        return Material(
          color: Colors.transparent,
          child: Container(
            constraints: const BoxConstraints(minWidth: 140, maxWidth: 210),
            decoration: BoxDecoration(
              color: AndyColors.bgSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AndyColors.border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 14,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: child,
          ),
        );
      },
      children: [
        if (flaggedWord != null) ...[
          for (final s in suggestions)
            _ContextMenuRow(
              label: s,
              isAccent: true,
              onTap: () => onSelectSuggestion(s),
            ),
          _ContextMenuRow(
            label: 'Add "$flaggedWord" to dictionary',
            onTap: onAddToDictionary,
          ),
          const Divider(height: 6, thickness: 1, color: AndyColors.border),
        ],
        for (final item in buttonItems)
          _ContextMenuRow(
            label: AdaptiveTextSelectionToolbar.getButtonLabel(context, item),
            onTap: item.onPressed ?? () {},
          ),
      ],
    );
  }
}

class _ContextMenuRow extends StatelessWidget {
  const _ContextMenuRow({
    required this.label,
    required this.onTap,
    this.isAccent = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool isAccent;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: isAccent ? FontWeight.w600 : FontWeight.w500,
            color: isAccent ? AndyColors.accent : AndyColors.textUser,
          ),
        ),
      ),
    );
  }
}

class _ScreenCaptureButton extends StatefulWidget {
  const _ScreenCaptureButton({required this.onTap});
  final VoidCallback onTap;

  @override
  State<_ScreenCaptureButton> createState() => _ScreenCaptureButtonState();
}

class _ScreenCaptureButtonState extends State<_ScreenCaptureButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Capture Screen',
      decoration: BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AndyColors.border),
      ),
      textStyle: const TextStyle(color: AndyColors.textUser, fontSize: 11),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: _hovered ? AndyColors.bgUser : AndyColors.bgApp,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: _hovered ? AndyColors.accentBorder : AndyColors.border,
              ),
            ),
            child: Icon(
              Icons.screenshot_monitor_rounded,
              size: 15,
              color: _hovered ? AndyColors.textUser : AndyColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
