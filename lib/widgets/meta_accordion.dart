import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/chat_models.dart';
import '../theme/andy_theme.dart';

class ThinkingMetaBox extends StatefulWidget {
  const ThinkingMetaBox({super.key, required this.thinking});

  final ThinkingState thinking;

  @override
  State<ThinkingMetaBox> createState() => _ThinkingMetaBoxState();
}

class _ThinkingMetaBoxState extends State<ThinkingMetaBox>
    with SingleTickerProviderStateMixin {
  bool _open = false;
  late final AnimationController _glowController;
  Timer? _tickTimer;

  @override
  void initState() {
    super.initState();
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _syncGlow();
  }

  @override
  void didUpdateWidget(covariant ThinkingMetaBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncGlow();
  }

  void _syncGlow() {
    if (widget.thinking.isLive) {
      if (!_glowController.isAnimating) {
        _glowController.repeat(reverse: true);
      }
      _tickTimer ??= Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (mounted && widget.thinking.isLive) {
          setState(() {});
        }
      });
    } else {
      if (_glowController.isAnimating) {
        _glowController.stop();
      }
      _tickTimer?.cancel();
      _tickTimer = null;
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _glowController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.thinking;
    final label = (!t.isLive && t.elapsedSeconds <= 0.01)
        ? 'Thought process'
        : t.summaryLabel;

    return AnimatedBuilder(
      animation: _glowController,
      builder: (context, child) {
        final glowAlpha = t.isLive ? (0.10 + 0.14 * _glowController.value) : 0.0;
        return Container(
          decoration: BoxDecoration(
            color: AndyColors.bgMeta,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: t.isLive ? AndyColors.accent : AndyColors.border,
            ),
            boxShadow: t.isLive
                ? [
                    BoxShadow(
                      color: AndyColors.accent.withValues(alpha: glowAlpha),
                      blurRadius: 12,
                    ),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x0DFFFFFF),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            'THINKING',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AndyColors.textMuted,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            label,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AndyColors.textDim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: AndyColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: const BoxDecoration(
                color: AndyColors.bgCode,
                border: Border(top: BorderSide(color: AndyColors.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (t.steps.isNotEmpty)
                    _SubMetaDropdown(
                      badge: 'ACTIONS',
                      summary:
                          '${t.steps.length} ${t.steps.length == 1 ? 'action' : 'actions'}',
                      maxBodyHeight: 160,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final step in t.steps)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    '✓ ',
                                    style: TextStyle(
                                      color: AndyColors.green,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      step,
                                      style: const TextStyle(
                                        color: AndyColors.textMuted,
                                        fontSize: 12.5,
                                        height: 1.45,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (t.steps.isNotEmpty && t.thoughtBuffer.trim().isNotEmpty)
                    const SizedBox(height: 6),
                  if (t.thoughtBuffer.trim().isNotEmpty)
                    _SubMetaDropdown(
                      badge: 'REASONING',
                      summary: 'Model thought process',
                      maxBodyHeight: 160,
                      child: SelectableText(
                        t.thoughtBuffer.trim(),
                        style: const TextStyle(
                          color: AndyColors.textMuted,
                          fontSize: 12.2,
                          height: 1.5,
                        ),
                      ),
                    ),
                  if (t.steps.isEmpty && t.thoughtBuffer.trim().isEmpty)
                    const Text(
                      'Analyzing workspace context and prompt.',
                      style: TextStyle(
                        color: AndyColors.textDim,
                        fontSize: 12.2,
                      ),
                    ),
                ],
              ),
            ),
            crossFadeState:
                _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 180),
          ),
        ],
      ),
    );
  }
}

class _SubMetaDropdown extends StatefulWidget {
  const _SubMetaDropdown({
    required this.badge,
    required this.summary,
    required this.child,
    this.maxBodyHeight,
  });

  final String badge;
  final String summary;
  final Widget child;
  final double? maxBodyHeight;

  @override
  State<_SubMetaDropdown> createState() => _SubMetaDropdownState();
}

class _SubMetaDropdownState extends State<_SubMetaDropdown> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AndyColors.bgMeta,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AndyColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x0DFFFFFF),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            widget.badge,
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: AndyColors.textMuted,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            widget.summary,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AndyColors.textDim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 15,
                      color: AndyColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              width: double.infinity,
              constraints: widget.maxBodyHeight != null
                  ? BoxConstraints(maxHeight: widget.maxBodyHeight!)
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: const BoxDecoration(
                color: AndyColors.bgApp,
                border: Border(top: BorderSide(color: AndyColors.border)),
              ),
              child: widget.maxBodyHeight != null
                  ? SingleChildScrollView(child: widget.child)
                  : widget.child,
            ),
            crossFadeState:
                _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 180),
          ),
        ],
      ),
    );
  }
}

class ChangesMetaBox extends StatefulWidget {
  const ChangesMetaBox({
    super.key,
    required this.toolSteps,
    this.permissionRequests = const [],
  });

  final List<ToolStep> toolSteps;
  final List<PermissionRequestItem> permissionRequests;

  @override
  State<ChangesMetaBox> createState() => _ChangesMetaBoxState();
}

class _ChangesMetaBoxState extends State<ChangesMetaBox> {
  bool _open = false;

  PermissionRequestItem? _resolvedPermissionFor(String toolCallId) {
    for (final req in widget.permissionRequests) {
      if (req.toolCallId == toolCallId && req.isResolved) {
        return req;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.toolSteps.length;
    final modifiedFiles = widget.toolSteps
        .where((t) => t.isFileModification)
        .map((t) => t.filePath ?? t.title)
        .toSet()
        .length;
    final resolvedPerms = widget.permissionRequests
        .where((r) => r.isResolved && r.decisionText != null)
        .toList();
    final unmatchedPerms = resolvedPerms
        .where((r) => !widget.toolSteps.any((t) => t.id == r.toolCallId))
        .toList();

    final summaryParts = <String>[
      if (total > 0) '$total ${total == 1 ? "tool" : "tools"} run',
      if (modifiedFiles > 0)
        '$modifiedFiles ${modifiedFiles == 1 ? "file" : "files"} modified',
      if (resolvedPerms.isNotEmpty)
        '${resolvedPerms.length} ${resolvedPerms.length == 1 ? "prompt" : "prompts"} resolved',
    ];

    return Container(
      decoration: BoxDecoration(
        color: AndyColors.bgMeta,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AndyColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x0DFFFFFF),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            'CHANGES',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AndyColors.textMuted,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            summaryParts.join(', '),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AndyColors.textDim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: AndyColors.textDim,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: const BoxDecoration(
                color: AndyColors.bgCode,
                border: Border(top: BorderSide(color: AndyColors.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...widget.toolSteps.map((step) {
                    final perm = _resolvedPermissionFor(step.id);
                    final decision = perm?.decisionText;
                    final isDenied = decision == 'Denied';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                step.status == ToolStatus.completed
                                    ? '✓ '
                                    : (step.status == ToolStatus.failed
                                          ? '✕ '
                                          : '• '),
                                style: TextStyle(
                                  color: step.status == ToolStatus.failed
                                      ? AndyColors.red
                                      : (step.status == ToolStatus.completed
                                            ? AndyColors.green
                                            : AndyColors.accent),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                              Expanded(
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: step.name,
                                        style: const TextStyle(
                                          color: AndyColors.textBold,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      TextSpan(
                                        text:
                                            '  ${step.filePath != null ? p.basename(step.filePath!) : (step.commandLine ?? step.title)}',
                                        style: const TextStyle(
                                          color: AndyColors.textMuted,
                                        ),
                                      ),
                                      if (decision != null)
                                        TextSpan(
                                          text: '  [$decision]',
                                          style: TextStyle(
                                            color: isDenied
                                                ? AndyColors.red
                                                : AndyColors.accent,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                    ],
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (step.diffs.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: step.diffs.map((d) {
                                  return Container(
                                    margin: const EdgeInsets.only(top: 3),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: d.isAdd
                                          ? AndyColors.diffAddBg
                                          : AndyColors.diffDelBg,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      d.text,
                                      style: TextStyle(
                                        fontFamily: 'JetBrains Mono',
                                        fontSize: 12,
                                        color: d.isAdd
                                            ? AndyColors.green
                                            : AndyColors.red,
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          if (step.output != null &&
                              step.output!.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: _SubMetaDropdown(
                                badge: 'OUTPUT',
                                summary:
                                    '${step.output!.trim().split('\n').length} lines',
                                child: SelectableText(
                                  step.output!.trim(),
                                  style: const TextStyle(
                                    fontFamily: 'JetBrains Mono',
                                    fontSize: 11.5,
                                    color: AndyColors.textMuted,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }),
                  ...unmatchedPerms.map((perm) {
                    final decision = perm.decisionText!;
                    final isDenied = decision == 'Denied';
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isDenied ? '✕ ' : '✓ ',
                            style: TextStyle(
                              color: isDenied
                                  ? AndyColors.red
                                  : AndyColors.green,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                            ),
                          ),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: perm.title,
                                    style: const TextStyle(
                                      color: AndyColors.textBold,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (perm.commandSummary.isNotEmpty)
                                    TextSpan(
                                      text: '  ${perm.commandSummary}',
                                      style: const TextStyle(
                                        color: AndyColors.textMuted,
                                      ),
                                    ),
                                  TextSpan(
                                    text: '  [$decision]',
                                    style: TextStyle(
                                      color: isDenied
                                          ? AndyColors.red
                                          : AndyColors.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                              style: const TextStyle(
                                fontSize: 12.5,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
            crossFadeState:
                _open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 180),
          ),
        ],
      ),
    );
  }
}
