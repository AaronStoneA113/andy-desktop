import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../models/chat_models.dart';
import '../state/chat_controller.dart';
import '../theme/andy_theme.dart';
import 'markdown_view.dart';
import 'meta_accordion.dart';

class ChatMessageList extends StatelessWidget {
  const ChatMessageList({
    super.key,
    required this.controller,
    required this.scrollController,
  });

  final ChatController controller;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final messages = controller.messages;

    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 28),
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final msg = messages[index];
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1160),
            child: SizedBox(
              width: double.infinity,
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: index == messages.length - 1 ? 0 : 22,
                ),
                child: msg.isUser
                    ? _UserMessageRow(
                        message: msg,
                        controller: controller,
                      )
                    : _AssistantMessageRow(
                        message: msg,
                        controller: controller,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UserMessageRow extends StatelessWidget {
  const _UserMessageRow({
    required this.message,
    required this.controller,
  });

  final ChatMessage message;
  final ChatController controller;

  Future<void> _openEditDialog(BuildContext context) async {
    final editCtrl = TextEditingController(text: message.text);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AndyColors.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AndyColors.border),
        ),
        title: const Text(
          'Edit & Resend',
          style: TextStyle(
            color: AndyColors.textHeading,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: editCtrl,
            autofocus: true,
            minLines: 2,
            maxLines: 8,
            style: const TextStyle(
              color: AndyColors.textUser,
              fontSize: 14,
              height: 1.45,
            ),
            decoration: InputDecoration(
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
            onPressed: () => Navigator.of(ctx).pop(editCtrl.text),
            child: const Text(
              'Resend',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    editCtrl.dispose();
    if (updated != null && updated.trim().isNotEmpty) {
      await controller.editAndResend(message.id, updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (!controller.isBusy && message.text.trim().isNotEmpty)
                  _MsgActionPill(
                    label: 'Edit',
                    icon: Icons.edit_outlined,
                    onTap: () => _openEditDialog(context),
                  ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    controller.userDisplayName,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.7,
                      color: AndyColors.textDim,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * 0.76,
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: AndyColors.bgUser,
                  border: Border.all(color: AndyColors.borderUser),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(14),
                    topRight: Radius.circular(14),
                    bottomLeft: Radius.circular(14),
                    bottomRight: Radius.circular(4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (message.attachments.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: message.text.isNotEmpty ? 6 : 0,
                        ),
                        child: Text(
                          'Attached: ${message.attachments.map((a) => '${a.category.label} (${a.name})').join(', ')}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AndyColors.textMuted,
                          ),
                        ),
                      ),
                    if (message.text.isNotEmpty)
                      SelectionArea(
                        child: _PromptWithCmdPills(text: message.text),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PromptWithCmdPills extends StatelessWidget {
  const _PromptWithCmdPills({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final pattern = RegExp(r'(^|\s)(/[a-zA-Z0-9_-]+)');
    final spans = <InlineSpan>[];
    int pos = 0;

    for (final match in pattern.allMatches(text)) {
      if (match.start > pos) {
        spans.add(TextSpan(text: text.substring(pos, match.start)));
      }
      final leading = match.group(1) ?? '';
      final cmd = match.group(2) ?? '';
      if (leading.isNotEmpty) {
        spans.add(TextSpan(text: leading));
      }
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: AndyColors.accentSoft,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: AndyColors.accentBorder),
            ),
            child: Text(
              cmd,
              style: const TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AndyColors.accent,
              ),
            ),
          ),
        ),
      );
      pos = match.end;
    }

    if (pos < text.length) {
      spans.add(TextSpan(text: text.substring(pos)));
    }

    return Text.rich(
      TextSpan(children: spans),
      style: const TextStyle(
        fontSize: 14.5,
        height: 1.55,
        color: AndyColors.textUser,
      ),
    );
  }
}

class _AssistantMessageRow extends StatelessWidget {
  const _AssistantMessageRow({
    required this.message,
    required this.controller,
  });

  final ChatMessage message;
  final ChatController controller;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final showReplyCard =
            message.text.trim().isNotEmpty || message.isStreaming;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    'ANDY',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.7,
                      color: AndyColors.textDim,
                    ),
                  ),
                ),
                if (message.modelLabel != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    '· ${message.modelLabel}',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: AndyColors.textDim,
                    ),
                  ),
                ],
                if (!message.isStreaming && message.text.trim().isNotEmpty) ...[
                  const Spacer(),
                  _MsgActionPill(
                    label: 'Copy',
                    icon: Icons.copy_rounded,
                    onTap: () => Clipboard.setData(
                      ClipboardData(text: message.text),
                    ),
                  ),
                  if (!controller.isBusy) ...[
                    const SizedBox(width: 6),
                    _MsgActionPill(
                      label: 'Regenerate',
                      icon: Icons.refresh_rounded,
                      onTap: () => controller.regenerateFrom(message.id),
                    ),
                  ],
                ],
              ],
            ),
            const SizedBox(height: 7),
            if (message.hasMeta)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (message.thinking != null)
                      ThinkingMetaBox(thinking: message.thinking!),
                    if (message.thinking != null &&
                        (message.toolSteps.isNotEmpty ||
                            message.permissionRequests.any((r) => r.isResolved)))
                      const SizedBox(height: 6),
                    if (message.toolSteps.isNotEmpty ||
                        message.permissionRequests.any((r) => r.isResolved))
                      ChangesMetaBox(
                        toolSteps: message.toolSteps,
                        permissionRequests: message.permissionRequests,
                      ),
                  ],
                ),
              ),
            for (final req
                in message.permissionRequests.where((r) => !r.isResolved))
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: _PermissionCard(
                  request: req,
                  onDecision: (allow, always, allowAll) =>
                      controller.resolvePermission(
                    req,
                    allow: allow,
                    alwaysForSession: always,
                    allowAllForSession: allowAll,
                  ),
                ),
              ),
            if (showReplyCard)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.88,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: AndyColors.bgAssistant,
                    border: Border.all(color: AndyColors.borderAssistant),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(14),
                      topRight: Radius.circular(14),
                      bottomRight: Radius.circular(14),
                      bottomLeft: Radius.circular(4),
                    ),
                  ),
                  child: AndyMarkdownView(
                    markdown: message.text,
                    isStreaming: message.isStreaming,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MsgActionPill extends StatelessWidget {
  const _MsgActionPill({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: AndyColors.bgSurface,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: AndyColors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 11, color: AndyColors.textMuted),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AndyColors.textMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.request,
    required this.onDecision,
  });

  final PermissionRequestItem request;
  final void Function(bool allow, bool always, bool allowAll) onDecision;

  @override
  Widget build(BuildContext context) {
    final resolved = request.isResolved;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: resolved ? 13 : 15,
        vertical: resolved ? 9 : 13,
      ),
      decoration: BoxDecoration(
        color: AndyColors.bgSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: resolved ? AndyColors.border : AndyColors.accent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            resolved
                ? (request.decisionText ?? 'Resolved')
                : request.title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: resolved ? AndyColors.textMuted : AndyColors.accent,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: AndyColors.bgCode,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AndyColors.border),
            ),
            child: SelectableText(
              request.commandSummary,
              style: const TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12.5,
                color: AndyColors.textUser,
              ),
            ),
          ),
          if (!resolved) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ActionPill(
                  label: 'Allow Once',
                  background: AndyColors.accent,
                  foreground: AndyColors.buttonDarkText,
                  bold: true,
                  onTap: () => onDecision(true, false, false),
                ),
                _ActionPill(
                  label: 'Always Allow',
                  background: Colors.transparent,
                  foreground: AndyColors.textReply,
                  borderColor: AndyColors.border,
                  onTap: () => onDecision(true, true, false),
                ),
                _ActionPill(
                  label: 'Allow All (Chat)',
                  background: Colors.transparent,
                  foreground: AndyColors.accent,
                  borderColor: AndyColors.accent.withValues(alpha: 0.45),
                  onTap: () => onDecision(true, false, true),
                ),
                _ActionPill(
                  label: 'Deny',
                  background: Colors.transparent,
                  foreground: AndyColors.red,
                  borderColor: AndyColors.redSoftBorder,
                  onTap: () => onDecision(false, false, false),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.borderColor,
    this.bold = false,
  });

  final String label;
  final Color background;
  final Color foreground;
  final Color? borderColor;
  final bool bold;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(7),
            border: borderColor != null ? Border.all(color: borderColor!) : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}
