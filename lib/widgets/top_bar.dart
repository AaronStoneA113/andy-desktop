import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/chat_models.dart';
import '../services/app_config.dart';
import '../services/chat_history_store.dart';
import '../state/chat_controller.dart';
import '../theme/andy_theme.dart';
import 'background_fx.dart';
import 'brand_icons.dart';
import 'setup_wizard.dart';
import 'workspace_dialog.dart';

class AndyTopBar extends StatefulWidget {
  const AndyTopBar({
    super.key,
    required this.controller,
    this.onToggleMiniOverlay,
  });

  final ChatController controller;
  final VoidCallback? onToggleMiniOverlay;

  @override
  State<AndyTopBar> createState() => AndyTopBarState();
}

class AndyTopBarState extends State<AndyTopBar>
    with SingleTickerProviderStateMixin {
  final LayerLink _modelLink = LayerLink();
  final LayerLink _remoteLink = LayerLink();
  OverlayEntry? _modelOverlay;
  OverlayEntry? _remoteOverlay;
  late final AnimationController _pulseController;
  static const _windowChannel = MethodChannel('com.andy.desktop/window');
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );
    _syncPulse();
    _syncMaximized();
  }

  Future<void> _syncMaximized() async {
    try {
      final res = await _windowChannel.invokeMethod<bool>('isMaximized');
      if (mounted && res != null) {
        setState(() => _isMaximized = res);
      }
    } catch (_) {}
  }

  Future<void> _startWindowDrag() async {
    try {
      await _windowChannel.invokeMethod<void>('startDrag');
    } catch (_) {}
  }

  Future<void> _minimizeWindow() async {
    try {
      await _windowChannel.invokeMethod<void>('minimize');
    } catch (_) {}
  }

  Future<void> _toggleMaximizeWindow() async {
    try {
      final res = await _windowChannel.invokeMethod<bool>('toggleMaximize');
      if (mounted) {
        setState(() => _isMaximized = res ?? !_isMaximized);
      }
    } catch (_) {}
  }

  Future<void> _closeWindow() async {
    try {
      await _windowChannel.invokeMethod<void>('close');
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant AndyTopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPulse();
  }

  void _syncPulse() {
    if (widget.controller.isOnline && widget.controller.isBusy) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat();
      }
    } else {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
        _pulseController.value = 0;
      }
    }
  }

  @override
  void dispose() {
    _removeModelOverlay();
    _removeRemoteOverlay();
    _pulseController.dispose();
    super.dispose();
  }

  void _toggleModelMenu() {
    _removeRemoteOverlay();
    if (_modelOverlay != null) {
      _removeModelOverlay();
      return;
    }

    _modelOverlay = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _removeModelOverlay,
            ),
          ),
          CompositedTransformFollower(
            link: _modelLink,
            showWhenUnlinked: false,
            offset: const Offset(0, 36),
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: 245,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: AndyColors.bgSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AndyColors.border),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0xB3000000),
                      blurRadius: 32,
                      offset: Offset(0, 14),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: ModelPreset.presets.map((preset) {
                    final selected =
                        widget.controller.selectedModel.id == preset.id;
                    return _ModelOptionRow(
                      preset: preset,
                      selected: selected,
                      onTap: () {
                        widget.controller.selectModel(preset);
                        _removeModelOverlay();
                      },
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_modelOverlay!);
  }

  void _removeModelOverlay() {
    _modelOverlay?.remove();
    _modelOverlay = null;
  }

  void _toggleRemoteMenu() {
    _removeModelOverlay();
    if (_remoteOverlay != null) {
      _removeRemoteOverlay();
      return;
    }

    _remoteOverlay = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _removeRemoteOverlay,
            ),
          ),
          CompositedTransformFollower(
            link: _remoteLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.bottomRight,
            followerAnchor: Alignment.topRight,
            offset: const Offset(0, 8),
            child: Material(
              color: Colors.transparent,
              child: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) => _RemotePopover(
                  controller: widget.controller,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_remoteOverlay!);
  }

  void _removeRemoteOverlay() {
    _remoteOverlay?.remove();
    _remoteOverlay = null;
  }

  bool dismissOverlays() {
    final hadOverlay = _modelOverlay != null || _remoteOverlay != null;
    _removeModelOverlay();
    _removeRemoteOverlay();
    return hadOverlay;
  }

  Future<void> openHistoryDialog() => _openHistoryDialog();

  Future<void> _openHistoryDialog() async {
    await widget.controller.refreshSavedChats();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _ChatHistoryDialog(controller: widget.controller),
    );
  }

  Future<void> _openSetupWizard() async {
    final config = await AppConfig.load();
    if (!mounted) return;
    await showDialog<AppConfig>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SetupWizardDialog(initialConfig: config),
    );
  }

  Future<void> _pickWorkspaceFolder() async {
    final recent = widget.controller.savedChats
        .map((c) => c.cwd)
        .where((c) => c.trim().isNotEmpty)
        .toList();
    final path = await WorkspaceDialog.show(
      context,
      currentPath: widget.controller.cwd,
      defaultWorkspace: widget.controller.defaultWorkspace,
      recentPaths: recent,
    );
    if (path != null && path.isNotEmpty) {
      await widget.controller.changeWorkspace(path);
    }
  }

  @override
  Widget build(BuildContext context) {
    _syncPulse();
    final ctrl = widget.controller;
    final statusLabel = ctrl.isConnecting
        ? 'Connecting...'
        : switch (ctrl.backendMode) {
            BackendMode.antigravity => 'Online (Antigravity)',
            BackendMode.freellmapi => 'Fallback (FreeLLMAPI)',
            BackendMode.ollama => 'Local (Ollama)',
            BackendMode.offline => 'Offline',
          };

    final modelDisplay = ctrl.selectedModel.isAuto &&
            ctrl.lastRoutedSummary != null
        ? 'Auto (${ctrl.lastRoutedSummary})'
        : ctrl.selectedModel.label;

    final useCustomWindowControls =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: useCustomWindowControls ? (_) => _startWindowDrag() : null,
          onDoubleTap: useCustomWindowControls ? _toggleMaximizeWindow : null,
          child: Container(
            height: 48,
            padding: EdgeInsets.only(
              left: 16,
              right: useCustomWindowControls ? 6 : 12,
            ),
            decoration: const BoxDecoration(
              color: AndyColors.bgSurface,
              border: Border(
                bottom: BorderSide(color: AndyColors.border, width: 1),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    RepaintBoundary(
                      child: AntigravityLogo(size: 20, isWorking: ctrl.isBusy),
                    ),
                  const SizedBox(width: 8),
                  const Text(
                    'Andy',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AndyColors.textUser,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Tooltip(
                    message: statusLabel,
                    decoration: BoxDecoration(
                      color: AndyColors.bgSurface,
                      border: Border.all(color: AndyColors.border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    textStyle: const TextStyle(
                      color: AndyColors.textUser,
                      fontSize: 11,
                    ),
                    child: AnimatedBuilder(
                      animation: _pulseController,
                      builder: (context, _) {
                        final dotColor = !ctrl.isOnline
                            ? (ctrl.isConnecting
                                  ? AndyColors.accent
                                  : AndyColors.red)
                            : AndyColors.green;
                        final pulse = (ctrl.isOnline && ctrl.isBusy)
                            ? _pulseController.value
                            : 0.0;
                        return Container(
                          width: 14,
                          height: 14,
                          alignment: Alignment.center,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: dotColor,
                              boxShadow: pulse > 0
                                  ? [
                                      BoxShadow(
                                        color: AndyColors.green.withValues(
                                          alpha: 0.55 * (1.0 - pulse),
                                        ),
                                        blurRadius: 0,
                                        spreadRadius: 6 * pulse,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  _BackendBadge(controller: ctrl),
                  const SizedBox(width: 11),
                  CompositedTransformTarget(
                    link: _modelLink,
                    child: _HoverPillButton(
                      onTap: _toggleModelMenu,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const GeminiSparkleIcon(size: 14),
                          const SizedBox(width: 6),
                          Text(
                            modelDisplay,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AndyColors.textMuted,
                            ),
                          ),
                          const SizedBox(width: 5),
                          const Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 15,
                            color: AndyColors.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: ctrl.workspaceLabel,
                    decoration: BoxDecoration(
                      color: AndyColors.bgSurface,
                      border: Border.all(color: AndyColors.border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    textStyle: const TextStyle(
                      color: AndyColors.textUser,
                      fontSize: 11,
                    ),
                    child: _HoverPillButton(
                      onTap: _pickWorkspaceFolder,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.folder_outlined,
                            size: 13.5,
                            color: AndyColors.accent,
                          ),
                          if (ctrl.showWorkspacePill) ...[
                            const SizedBox(width: 5),
                            Text(
                              ctrl.workspaceFolderName,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AndyColors.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Tooltip(
                    message: 'Setup Pipeline (/setup)',
                    decoration: BoxDecoration(
                      color: AndyColors.bgSurface,
                      border: Border.all(color: AndyColors.border),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    textStyle: const TextStyle(
                      color: AndyColors.textUser,
                      fontSize: 11,
                    ),
                    child: _HoverPillButton(
                      onTap: _openSetupWizard,
                      child: const Icon(
                        Icons.tune_rounded,
                        size: 14.5,
                        color: AndyColors.textMuted,
                      ),
                    ),
                  ),
                  if (widget.onToggleMiniOverlay != null) ...[
                    const SizedBox(width: 9),
                    Tooltip(
                      message: 'Floating Mini Overlay',
                      decoration: BoxDecoration(
                        color: AndyColors.bgSurface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AndyColors.border),
                      ),
                      textStyle: const TextStyle(
                        color: AndyColors.textUser,
                        fontSize: 11,
                      ),
                      child: _HoverPillButton(
                        onTap: widget.onToggleMiniOverlay!,
                        child: const Icon(
                          Icons.picture_in_picture_alt_rounded,
                          size: 14.5,
                          color: AndyColors.textMuted,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 9),
                  CompositedTransformTarget(
                    link: _remoteLink,
                    child: _RemoteTopButton(
                      isRunning: ctrl.isRemoteRunning,
                      onTap: _toggleRemoteMenu,
                    ),
                  ),
                  const SizedBox(width: 9),
                  _TopActionButton(
                    label: ctrl.activeChatCount == 0
                        ? 'History'
                        : 'History (${ctrl.activeChatCount})',
                    onTap: ctrl.isConnecting ? null : _openHistoryDialog,
                  ),
                  const SizedBox(width: 9),
                  _TopActionButton(
                    label: 'Resume Last',
                    onTap: ctrl.isConnecting ? null : () => ctrl.resumeLast(),
                  ),
                  const SizedBox(width: 9),
                  _TopActionButton(
                    label: '+ New Chat',
                    isPrimary: true,
                    onTap: ctrl.isConnecting ? null : () => ctrl.newChat(),
                  ),
                  if (useCustomWindowControls) ...[
                    const SizedBox(width: 8),
                    Container(
                      width: 1,
                      height: 18,
                      color: AndyColors.border,
                    ),
                    const SizedBox(width: 4),
                    _WindowControlButton(
                      tooltip: 'Minimize',
                      icon: Icons.remove_rounded,
                      onTap: _minimizeWindow,
                    ),
                    _WindowControlButton(
                      tooltip: _isMaximized ? 'Restore' : 'Maximize',
                      icon: _isMaximized
                          ? Icons.filter_none_rounded
                          : Icons.crop_square_rounded,
                      iconSize: _isMaximized ? 11.5 : 13.5,
                      onTap: _toggleMaximizeWindow,
                    ),
                    _WindowControlButton(
                      tooltip: 'Close',
                      icon: Icons.close_rounded,
                      isClose: true,
                      onTap: _closeWindow,
                    ),
                  ],
                ],
              ),
            ],
          ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: RepaintBoundary(
            child: TopEdgeShimmer(isBusy: ctrl.isBusy),
          ),
        ),
      ],
    );
  }
}

class _WindowControlButton extends StatefulWidget {
  const _WindowControlButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.iconSize = 15,
    this.isClose = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final double iconSize;
  final bool isClose;

  @override
  State<_WindowControlButton> createState() => _WindowControlButtonState();
}

class _WindowControlButtonState extends State<_WindowControlButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = _hovered
        ? (widget.isClose ? AndyColors.red : AndyColors.bgUser)
        : Colors.transparent;
    final fg = _hovered
        ? (widget.isClose ? Colors.white : AndyColors.textUser)
        : AndyColors.textMuted;

    return Tooltip(
      message: widget.tooltip,
      decoration: BoxDecoration(
        color: AndyColors.bgSurface,
        border: Border.all(color: AndyColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: const TextStyle(color: AndyColors.textUser, fontSize: 11),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 30,
            height: 28,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: Icon(widget.icon, size: widget.iconSize, color: fg),
          ),
        ),
      ),
    );
  }
}

class _ChatHistoryDialog extends StatefulWidget {
  const _ChatHistoryDialog({required this.controller});

  final ChatController controller;

  @override
  State<_ChatHistoryDialog> createState() => _ChatHistoryDialogState();
}

class _ChatHistoryDialogState extends State<_ChatHistoryDialog> {
  String _query = '';
  bool _showArchived = false;
  String? _selectedTag;

  String _formatAge(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Future<void> _rename(SavedChatSummary chat) async {
    final ctrl = TextEditingController(text: chat.title);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AndyColors.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AndyColors.border),
        ),
        title: const Text(
          'Rename Chat',
          style: TextStyle(
            color: AndyColors.textHeading,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: AndyColors.textUser, fontSize: 14),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
          decoration: InputDecoration(
            filled: true,
            fillColor: AndyColors.bgCode,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: AndyColors.border),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text(
              'Cancel',
              style: TextStyle(color: AndyColors.textMuted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AndyColors.accent,
              foregroundColor: AndyColors.buttonDarkText,
            ),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text(
              'Save',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next != null && next.trim().isNotEmpty) {
      await widget.controller.renameSavedChat(chat.id, next);
      if (mounted) setState(() {});
    }
  }

  Future<void> _editTags(SavedChatSummary chat) async {
    final ctrl = TextEditingController(text: chat.tags.join(', '));
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AndyColors.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AndyColors.border),
        ),
        title: const Text(
          'Edit Tags',
          style: TextStyle(
            color: AndyColors.textHeading,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: AndyColors.textUser, fontSize: 14),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
          decoration: InputDecoration(
            hintText: 'yokai, web, tv (comma-separated)',
            hintStyle: const TextStyle(color: AndyColors.textDim),
            filled: true,
            fillColor: AndyColors.bgCode,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: const BorderSide(color: AndyColors.border),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text(
              'Cancel',
              style: TextStyle(color: AndyColors.textMuted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AndyColors.accent,
              foregroundColor: AndyColors.buttonDarkText,
            ),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text(
              'Save',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next != null) {
      final parsed = next
          .split(',')
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toList();
      await widget.controller.setChatTags(chat.id, parsed);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final allChats = widget.controller.savedChats;
    final activeCount = allChats.where((c) => !c.archived).length;
    final archivedCount = allChats.where((c) => c.archived).length;
    final scoped = allChats.where((c) => c.archived == _showArchived).toList();
    final tagSet = <String>{};
    for (final c in scoped) {
      tagSet.addAll(c.tags);
    }
    final availableTags = tagSet.toList()..sort();
    final effectiveTag =
        (_selectedTag != null && availableTags.contains(_selectedTag))
            ? _selectedTag
            : null;
    final chats = scoped.where((c) {
      if (effectiveTag != null && !c.tags.contains(effectiveTag)) {
        return false;
      }
      if (q.isEmpty) return true;
      return c.title.toLowerCase().contains(q) ||
          c.cwd.toLowerCase().contains(q) ||
          c.tags.any((t) => t.toLowerCase().contains(q));
    }).toList();

    return Dialog(
      backgroundColor: AndyColors.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AndyColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 580),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Chat History',
                    style: TextStyle(
                      color: AndyColors.textHeading,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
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
              const SizedBox(height: 8),
              Row(
                children: [
                  _HistoryTabPill(
                    label: 'Active ($activeCount)',
                    active: !_showArchived,
                    onTap: () => setState(() {
                      _showArchived = false;
                      _selectedTag = null;
                    }),
                  ),
                  const SizedBox(width: 6),
                  _HistoryTabPill(
                    label: 'Archived ($archivedCount)',
                    active: _showArchived,
                    onTap: () => setState(() {
                      _showArchived = true;
                      _selectedTag = null;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(
                  color: AndyColors.textUser,
                  fontSize: 13.5,
                ),
                decoration: InputDecoration(
                  hintText: 'Search chats by title, folder, or tag...',
                  hintStyle: const TextStyle(color: AndyColors.textDim),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 17,
                    color: AndyColors.textDim,
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: AndyColors.bgCode,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AndyColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AndyColors.accent),
                  ),
                ),
              ),
              if (availableTags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _HistoryTabPill(
                      label: 'All',
                      active: effectiveTag == null,
                      onTap: () => setState(() => _selectedTag = null),
                    ),
                    for (final tag in availableTags)
                      _HistoryTabPill(
                        label: '#$tag',
                        active: effectiveTag == tag,
                        onTap: () => setState(() {
                          _selectedTag = effectiveTag == tag ? null : tag;
                        }),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Expanded(
                child: chats.isEmpty
                    ? Center(
                        child: Text(
                          _showArchived
                              ? 'No archived chats.'
                              : 'No saved chats yet.',
                          style: const TextStyle(
                            color: AndyColors.textDim,
                            fontSize: 13,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: chats.length,
                        separatorBuilder: (context, idx) =>
                            const SizedBox(height: 6),
                        itemBuilder: (context, idx) {
                          final chat = chats[idx];
                          final isCurrent =
                              chat.id == widget.controller.chatId;
                          return InkWell(
                            onTap: () async {
                              Navigator.of(context).pop();
                              await widget.controller.loadSavedChat(chat.id);
                            },
                            borderRadius: BorderRadius.circular(9),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? AndyColors.accentSoft
                                    : AndyColors.bgCode,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: isCurrent
                                      ? AndyColors.accentBorder
                                      : AndyColors.border,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          chat.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: isCurrent
                                                ? AndyColors.accent
                                                : AndyColors.textUser,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Row(
                                          children: [
                                            Text(
                                              '${chat.messageCount} msgs · ${_formatAge(chat.updatedAt)}',
                                              style: const TextStyle(
                                                color: AndyColors.textDim,
                                                fontSize: 11,
                                              ),
                                            ),
                                            if (chat.isStale()) ...[
                                              const SizedBox(width: 6),
                                              Tooltip(
                                                message:
                                                    'Unvisited for ${SavedChatSummary.staleAfterDays}+ days',
                                                decoration: BoxDecoration(
                                                  color: AndyColors.bgSurface,
                                                  border: Border.all(
                                                    color: AndyColors.border,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                textStyle: const TextStyle(
                                                  color: AndyColors.textUser,
                                                  fontSize: 11,
                                                ),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 5,
                                                        vertical: 1,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: AndyColors.accentSoft,
                                                    borderRadius:
                                                        BorderRadius.circular(4),
                                                    border: Border.all(
                                                      color: AndyColors
                                                          .accentBorder,
                                                    ),
                                                  ),
                                                  child: const Text(
                                                    'Stale',
                                                    style: TextStyle(
                                                      color: AndyColors.accent,
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        if (chat.tags.isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          Wrap(
                                            spacing: 4,
                                            runSpacing: 4,
                                            children: [
                                              for (final t in chat.tags)
                                                Container(
                                                  padding: const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: AndyColors.accentSoft,
                                                    borderRadius:
                                                        BorderRadius.circular(5),
                                                    border: Border.all(
                                                      color: AndyColors
                                                          .accentBorder,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    '#$t',
                                                    style: const TextStyle(
                                                      color: AndyColors.accent,
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Tags',
                                    icon: const Icon(
                                      Icons.label_outline_rounded,
                                      size: 15,
                                      color: AndyColors.textMuted,
                                    ),
                                    onPressed: () => _editTags(chat),
                                  ),
                                  IconButton(
                                    tooltip:
                                        chat.archived ? 'Unarchive' : 'Archive',
                                    icon: Icon(
                                      chat.archived
                                          ? Icons.unarchive_outlined
                                          : Icons.archive_outlined,
                                      size: 15,
                                      color: AndyColors.textMuted,
                                    ),
                                    onPressed: () async {
                                      await widget.controller.setChatArchived(
                                        chat.id,
                                        !chat.archived,
                                      );
                                      if (mounted) setState(() {});
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Rename',
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 15,
                                      color: AndyColors.textMuted,
                                    ),
                                    onPressed: () => _rename(chat),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 16,
                                      color: AndyColors.textMuted,
                                    ),
                                    onPressed: () async {
                                      await widget.controller.deleteSavedChat(
                                        chat.id,
                                      );
                                      if (mounted) setState(() {});
                                    },
                                  ),
                                ],
                              ),
                            ),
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

class _HistoryTabPill extends StatelessWidget {
  const _HistoryTabPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? AndyColors.accentSoft : AndyColors.bgCode,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? AndyColors.accent : AndyColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? AndyColors.accent : AndyColors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _HoverPillButton extends StatefulWidget {
  const _HoverPillButton({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<_HoverPillButton> createState() => _HoverPillButtonState();
}

class _HoverPillButtonState extends State<_HoverPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AndyColors.bgApp,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: _hovered ? AndyColors.accent : AndyColors.border,
            ),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _ModelOptionRow extends StatefulWidget {
  const _ModelOptionRow({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final ModelPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_ModelOptionRow> createState() => _ModelOptionRowState();
}

class _ModelOptionRowState extends State<_ModelOptionRow> {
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
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: _hovered ? AndyColors.bgUser : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                widget.preset.label,
                style: TextStyle(
                  fontSize: 12,
                  color: widget.selected
                      ? AndyColors.accent
                      : (_hovered ? AndyColors.textUser : AndyColors.textReply),
                  fontWeight: widget.selected
                      ? FontWeight.w600
                      : FontWeight.w400,
                ),
              ),
              if (widget.selected)
                const Text(
                  '✓',
                  style: TextStyle(
                    fontSize: 12,
                    color: AndyColors.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopActionButton extends StatefulWidget {
  const _TopActionButton({
    required this.label,
    required this.onTap,
    this.isPrimary = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool isPrimary;

  @override
  State<_TopActionButton> createState() => _TopActionButtonState();
}

class _TopActionButtonState extends State<_TopActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.isPrimary
        ? AndyColors.accentSoft
        : (_hovered ? AndyColors.bgUser : Colors.transparent);
    final border = widget.isPrimary
        ? AndyColors.accent
        : (_hovered ? AndyColors.borderUser : AndyColors.border);
    final fg = widget.isPrimary ? AndyColors.accent : AndyColors.textReply;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border),
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: widget.isPrimary ? FontWeight.w600 : FontWeight.w400,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _BackendBadge extends StatelessWidget {
  const _BackendBadge({required this.controller});

  final ChatController controller;

  @override
  Widget build(BuildContext context) {
    final mode = controller.backendMode;
    final isPrimary = mode == BackendMode.antigravity;
    final remaining = controller.fallbackRemaining;
    final ctxRatio = controller.contextRatio;
    final todayTokens = controller.todayUsage.totalTokens;
    final Color tint = switch (mode) {
      BackendMode.antigravity => AndyColors.textMuted,
      BackendMode.freellmapi => AndyColors.accent,
      BackendMode.ollama => const Color(0xFF83A598),
      BackendMode.offline => AndyColors.red,
    };

    final suffix = remaining != null
        ? remaining.inHours >= 1
              ? ' · ${remaining.inHours}h'
              : remaining.inMinutes >= 1
              ? ' · ${remaining.inMinutes}m'
              : ' · ${remaining.inSeconds}s'
        : (isPrimary && ctxRatio > 0
              ? ' · ${(ctxRatio * 100).round()}%'
              : '');
    final usageHint = todayTokens > 0 ? '\nToday fallback tokens: $todayTokens' : '';
    final ctxHint = controller.contextSize > 0
        ? '\nContext: ${controller.contextUsed} / ${controller.contextSize}'
        : '';
    final tooltip = isPrimary
        ? 'Active backend: Antigravity (click to switch)$ctxHint$usageHint'
        : 'Running on ${controller.activeBackendLabel}. Click to switch backend.$usageHint';

    return Tooltip(
      message: tooltip,
      child: PopupMenuButton<BackendMode>(
        tooltip: '',
        color: AndyColors.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AndyColors.border),
        ),
        onSelected: (selected) => controller.setBackendMode(selected),
        itemBuilder: (context) => [
          _backendMenuItem(BackendMode.antigravity, 'Antigravity', mode),
          _backendMenuItem(BackendMode.freellmapi, 'FreeLLMAPI', mode),
          _backendMenuItem(BackendMode.ollama, 'Ollama 3B', mode),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isPrimary
                ? AndyColors.bgSurface
                : tint.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isPrimary
                  ? AndyColors.border
                  : tint.withValues(alpha: 0.45),
            ),
          ),
          child: Text(
            '${controller.activeBackendLabel}$suffix',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: tint,
            ),
          ),
        ),
      ),
    );
  }

  PopupMenuItem<BackendMode> _backendMenuItem(
    BackendMode value,
    String label,
    BackendMode active,
  ) {
    final selected = value == active;
    return PopupMenuItem<BackendMode>(
      value: value,
      height: 34,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            selected ? Icons.check_rounded : Icons.circle_outlined,
            size: 13,
            color: selected ? AndyColors.accent : AndyColors.textMuted,
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: selected ? AndyColors.textUser : AndyColors.textMuted,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteTopButton extends StatefulWidget {
  const _RemoteTopButton({
    required this.isRunning,
    required this.onTap,
  });

  final bool isRunning;
  final VoidCallback onTap;

  @override
  State<_RemoteTopButton> createState() => _RemoteTopButtonState();
}

class _RemoteTopButtonState extends State<_RemoteTopButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = _hovered ? AndyColors.bgUser : Colors.transparent;
    final border = _hovered ? AndyColors.borderUser : AndyColors.border;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.phonelink_rounded,
                size: 14,
                color: widget.isRunning
                    ? AndyColors.textReply
                    : AndyColors.textMuted,
              ),
              const SizedBox(width: 6),
              const Text(
                'Remote',
                style: TextStyle(
                  fontSize: 12,
                  color: AndyColors.textReply,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.isRunning
                      ? AndyColors.green
                      : AndyColors.textDim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RemotePopover extends StatefulWidget {
  const _RemotePopover({required this.controller});

  final ChatController controller;

  @override
  State<_RemotePopover> createState() => _RemotePopoverState();
}

class _RemotePopoverState extends State<_RemotePopover> {
  bool _expanded = false;
  String? _copiedKey;

  Future<void> _copy(String key, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    setState(() => _copiedKey = key);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted && _copiedKey == key) {
        setState(() => _copiedKey = null);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final running = ctrl.isRemoteRunning;
    final tsUrl = ctrl.remoteTailscaleUrl;
    final localUrl = ctrl.remoteLocalUrl;
    final defaultUrl = tsUrl ?? localUrl;
    final defaultLabel = tsUrl != null
        ? 'Tailscale URL'
        : 'Local URL (Tailscale not detected)';
    final tunnelCmd =
        'cloudflared tunnel --url http://127.0.0.1:${ctrl.remotePort}';

    return Container(
      width: 340,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AndyColors.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0xB3000000),
            blurRadius: 32,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.phonelink_rounded,
                size: 15,
                color: AndyColors.accent,
              ),
              const SizedBox(width: 7),
              const Text(
                'Phone Remote',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AndyColors.textHeading,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: running
                      ? AndyColors.green.withValues(alpha: 0.14)
                      : AndyColors.bgCode,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: running
                        ? AndyColors.green.withValues(alpha: 0.45)
                        : AndyColors.border,
                  ),
                ),
                child: Text(
                  running ? 'Active' : 'Stopped',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: running ? AndyColors.green : AndyColors.textMuted,
                  ),
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: () => ctrl.toggleRemoteServer(),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AndyColors.bgCode,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AndyColors.border),
                  ),
                  child: Text(
                    running ? 'Stop' : 'Start',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AndyColors.textReply,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (running) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  defaultLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AndyColors.textMuted,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  borderRadius: BorderRadius.circular(5),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _expanded ? 'Collapse' : 'Expand',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AndyColors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          _expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 14,
                          color: AndyColors.accent,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            _UrlBox(
              value: defaultUrl,
              expanded: _expanded,
              copied: _copiedKey == 'primary',
              onCopy: () => _copy('primary', defaultUrl),
            ),
            if (_expanded) ...[
              if (tsUrl != null) ...[
                const SizedBox(height: 9),
                const Text(
                  'Local URL',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AndyColors.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                _UrlBox(
                  value: localUrl,
                  expanded: true,
                  copied: _copiedKey == 'local',
                  onCopy: () => _copy('local', localUrl),
                ),
              ],
              const SizedBox(height: 9),
              const Text(
                'Quick Cloudflare Tunnel',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AndyColors.textMuted,
                ),
              ),
              const SizedBox(height: 4),
              _UrlBox(
                value: tunnelCmd,
                expanded: true,
                copied: _copiedKey == 'tunnel',
                onCopy: () => _copy('tunnel', tunnelCmd),
              ),
            ],
          ] else ...[
            const SizedBox(height: 10),
            const Text(
              'Start the remote server to view your Tailscale link.',
              style: TextStyle(
                fontSize: 12,
                color: AndyColors.textDim,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UrlBox extends StatelessWidget {
  const _UrlBox({
    required this.value,
    required this.expanded,
    required this.copied,
    required this.onCopy,
  });

  final String value;
  final bool expanded;
  final bool copied;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: AndyColors.bgCode,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AndyColors.border),
      ),
      child: Row(
        crossAxisAlignment:
            expanded ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          Expanded(
            child: expanded
                ? SelectableText(
                    value,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                      color: AndyColors.textUser,
                      height: 1.35,
                    ),
                  )
                : Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                      color: AndyColors.textUser,
                    ),
                  ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: onCopy,
            borderRadius: BorderRadius.circular(5),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(
                copied ? Icons.check_rounded : Icons.copy_rounded,
                size: 14,
                color: copied ? AndyColors.green : AndyColors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
