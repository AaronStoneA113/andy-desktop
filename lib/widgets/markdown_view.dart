import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import '../services/app_config.dart';
import 'package:flutter/services.dart';

import '../theme/andy_theme.dart';

class AndyMarkdownView extends StatelessWidget {
  const AndyMarkdownView({
    super.key,
    required this.markdown,
    this.isStreaming = false,
  });

  final String markdown;
  final bool isStreaming;

  @override
  Widget build(BuildContext context) {
    final blocks = _parseBlocks(markdown);
    if (blocks.isEmpty && isStreaming) {
      return const _StreamingDots();
    }

    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < blocks.length; i++) ...[
            _buildBlock(
              context,
              blocks[i],
              appendStreamDot: isStreaming && i == blocks.length - 1,
            ),
            if (i != blocks.length - 1) const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  Widget _buildBlock(
    BuildContext context,
    _MdBlock block, {
    required bool appendStreamDot,
  }) {
    switch (block.type) {
      case _MdBlockType.heading:
        return Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text.rich(
            TextSpan(
              children: [
                ..._parseInline(context, block.text, baseSize: block.level <= 2 ? 17.5 : 16.5),
                if (appendStreamDot)
                  const WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: _StreamingDots(),
                  ),
              ],
            ),
            style: TextStyle(
              fontSize: block.level <= 2 ? 17.5 : 16.5,
              fontWeight: FontWeight.w700,
              color: AndyColors.textHeading,
              height: 1.35,
            ),
          ),
        );

      case _MdBlockType.code:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CodeCard(language: block.language, code: block.text),
            if (appendStreamDot)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: _StreamingDots(),
              ),
          ],
        );

      case _MdBlockType.listItem:
        return Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 8),
                child: Text(
                  block.bullet ?? '•',
                  style: const TextStyle(
                    color: AndyColors.accent,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      ..._parseInline(context, block.text),
                      if (appendStreamDot)
                        const WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: _StreamingDots(),
                        ),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.6,
                    color: AndyColors.textReply,
                  ),
                ),
              ),
            ],
          ),
        );

      case _MdBlockType.quote:
        return Container(
          padding: const EdgeInsets.only(left: 12, top: 4, bottom: 4),
          decoration: const BoxDecoration(
            border: Border(
              left: BorderSide(color: AndyColors.accent, width: 2.5),
            ),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                ..._parseInline(context, block.text),
                if (appendStreamDot)
                  const WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: _StreamingDots(),
                  ),
              ],
            ),
            style: const TextStyle(
              fontSize: 14.5,
              height: 1.55,
              color: AndyColors.textMuted,
              fontStyle: FontStyle.italic,
            ),
          ),
        );

      case _MdBlockType.paragraph:
        return Text.rich(
          TextSpan(
            children: [
              ..._parseInline(context, block.text),
              if (appendStreamDot)
                const WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: _StreamingDots(),
                ),
            ],
          ),
          style: const TextStyle(
            fontSize: 15,
            height: 1.62,
            color: AndyColors.textReply,
          ),
        );
    }
  }

  List<_MdBlock> _parseBlocks(String src) {
    final normalized = src.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final blocks = <_MdBlock>[];

    int i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        i++;
        continue;
      }

      if (trimmed.startsWith('```')) {
        final lang = trimmed.substring(3).trim();
        final buf = <String>[];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          buf.add(lines[i]);
          i++;
        }
        if (i < lines.length) i++;
        blocks.add(
          _MdBlock(
            type: _MdBlockType.code,
            text: buf.join('\n'),
            language: lang.isEmpty ? 'text' : lang,
          ),
        );
        continue;
      }

      final headingMatch = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(trimmed);
      if (headingMatch != null) {
        blocks.add(
          _MdBlock(
            type: _MdBlockType.heading,
            text: headingMatch.group(2)!.trim(),
            level: headingMatch.group(1)!.length,
          ),
        );
        i++;
        continue;
      }

      final bulletMatch = RegExp(r'^[-*]\s+(.*)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        blocks.add(
          _MdBlock(
            type: _MdBlockType.listItem,
            text: bulletMatch.group(1)!.trim(),
            bullet: '•',
          ),
        );
        i++;
        continue;
      }

      final numMatch = RegExp(r'^(\d+\.)\s+(.*)$').firstMatch(trimmed);
      if (numMatch != null) {
        blocks.add(
          _MdBlock(
            type: _MdBlockType.listItem,
            text: numMatch.group(2)!.trim(),
            bullet: numMatch.group(1)!,
          ),
        );
        i++;
        continue;
      }

      if (trimmed.startsWith('> ')) {
        final quoteBuf = <String>[trimmed.substring(2)];
        i++;
        while (i < lines.length && lines[i].trim().startsWith('> ')) {
          quoteBuf.add(lines[i].trim().substring(2));
          i++;
        }
        blocks.add(
          _MdBlock(type: _MdBlockType.quote, text: quoteBuf.join('\n')),
        );
        continue;
      }

      final paraBuf = <String>[line];
      i++;
      while (i < lines.length) {
        final next = lines[i].trim();
        if (next.isEmpty ||
            next.startsWith('```') ||
            next.startsWith('#') ||
            next.startsWith('> ') ||
            RegExp(r'^[-*]\s+').hasMatch(next) ||
            RegExp(r'^\d+\.\s+').hasMatch(next)) {
          break;
        }
        paraBuf.add(lines[i]);
        i++;
      }
      blocks.add(
        _MdBlock(
          type: _MdBlockType.paragraph,
          text: paraBuf.join('\n').trim(),
        ),
      );
    }

    return blocks;
  }

  List<InlineSpan> _parseInline(
    BuildContext context,
    String text, {
    double baseSize = 15,
  }) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(
      r'(`[^`\n]+`|\*\*[^*\n]+\*\*|\[[^\]]+\]\([^)]+\)|(?:https?://|file://)[^\s)>\]]+|\*[^*\n]+\*)',
    );

    int pos = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > pos) {
        spans.add(TextSpan(text: text.substring(pos, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('`') && token.endsWith('`') && token.length >= 2) {
        final code = token.substring(1, token.length - 1);
        final localPath = _resolveClickablePath(code);
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: localPath != null
                ? MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => unawaited(_openLocalPath(localPath)),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: AndyColors.bgCode,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: AndyColors.accentBorder),
                        ),
                        child: Text(
                          code,
                          style: const TextStyle(
                            fontFamily: 'JetBrains Mono',
                            fontSize: 13,
                            color: AndyColors.accent,
                            decoration: TextDecoration.underline,
                            decorationColor: AndyColors.accentBorder,
                          ),
                        ),
                      ),
                    ),
                  )
                : Container(
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: AndyColors.bgCode,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: AndyColors.border),
                    ),
                    child: Text(
                      code,
                      style: const TextStyle(
                        fontFamily: 'JetBrains Mono',
                        fontSize: 13,
                        color: AndyColors.textUser,
                      ),
                    ),
                  ),
          ),
        );
      } else if (token.startsWith('**') && token.endsWith('**')) {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: const TextStyle(
              color: AndyColors.textBold,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      } else if (token.startsWith('*') && token.endsWith('*')) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      } else if (token.startsWith('http://') ||
          token.startsWith('https://') ||
          token.startsWith('file://')) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _LinkPill(label: token, target: token),
          ),
        );
      } else if (token.startsWith('[')) {
        final linkMatch = RegExp(r'^\[([^\]]+)\]\(([^)]+)\)$').firstMatch(token);
        if (linkMatch != null) {
          final label = linkMatch.group(1)!;
          final target = linkMatch.group(2)!;
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _LinkPill(label: label, target: target),
            ),
          );
        } else {
          spans.add(TextSpan(text: token));
        }
      }
      pos = match.end;
    }

    if (pos < text.length) {
      spans.add(TextSpan(text: text.substring(pos)));
    }
    return spans;
  }

  static String? _resolveClickablePath(String raw) {
    if (raw.contains(' ') || raw.contains('\n') || raw.length > 220) {
      return null;
    }
    var candidate = raw.split('#').first.split(':').first;
    if (candidate.startsWith('file://')) {
      candidate = candidate.substring(7);
    }
    if (candidate.startsWith('~/')) {
      final home = Platform.environment['HOME'] ?? '';
      if (home.isNotEmpty) {
        candidate = '$home${candidate.substring(1)}';
      }
    }
    if (candidate.startsWith('/') && File(candidate).existsSync()) {
      return candidate;
    }
    if (candidate.contains('/') || candidate.contains('.')) {
      final base = AppConfig.defaults().defaultWorkspace;
      final joined = '$base/$candidate';
      if (File(joined).existsSync()) return joined;
    }
    return null;
  }

  static Future<void> _openLocalPath(String path) async {
    try {
      if (Platform.isMacOS) {
        await Process.start('open', [path]);
      } else if (Platform.isWindows) {
        await Process.start('explorer', [path]);
      } else {
        await Process.start('xdg-open', [path]);
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: path));
    }
  }
}

enum _MdBlockType { heading, paragraph, listItem, quote, code }

class _MdBlock {
  const _MdBlock({
    required this.type,
    required this.text,
    this.level = 3,
    this.language = 'text',
    this.bullet,
  });

  final _MdBlockType type;
  final String text;
  final int level;
  final String language;
  final String? bullet;
}

class _LinkPill extends StatelessWidget {
  const _LinkPill({required this.label, required this.target});

  final String label;
  final String target;

  Future<void> _openTarget(BuildContext context) async {
    final cleaned = target.split('#').first;
    final openTarget = cleaned.startsWith('file://')
        ? cleaned.substring(7)
        : target;
    try {
      await Process.start('xdg-open', [openTarget]);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: openTarget));
    }
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => _openTarget(context),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            color: AndyColors.accentSoft,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: AndyColors.accent,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _CodeCard extends StatefulWidget {
  const _CodeCard({required this.language, required this.code});

  final String language;
  final String code;

  @override
  State<_CodeCard> createState() => _CodeCardState();
}

class _CodeCardState extends State<_CodeCard> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _copy() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.code)));
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AndyColors.bgCode,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AndyColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: const BoxDecoration(
              color: AndyColors.bgSurface,
              border: Border(bottom: BorderSide(color: AndyColors.border)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  widget.language,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AndyColors.textDim,
                  ),
                ),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: _copy,
                    child: AnimatedScale(
                      scale: _copied ? 1.06 : 1.0,
                      duration: const Duration(milliseconds: 150),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: _copied
                                ? AndyColors.green
                                : AndyColors.border,
                          ),
                        ),
                        child: Text(
                          _copied ? '✓ Copied' : 'Copy',
                          style: TextStyle(
                            fontSize: 11,
                            color: _copied
                                ? AndyColors.green
                                : AndyColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: SelectableText(
              widget.code,
              style: const TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12.5,
                height: 1.55,
                color: AndyColors.textReply,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StreamingDots extends StatefulWidget {
  const _StreamingDots();

  @override
  State<_StreamingDots> createState() => _StreamingDotsState();
}

class _StreamingDotsState extends State<_StreamingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_controller.value);
        final opacity = 0.25 + (0.75 * t);
        final scale = 0.85 + (0.25 * t);
        return Padding(
          padding: const EdgeInsets.only(left: 5),
          child: Transform.scale(
            scale: scale,
            child: Opacity(
              opacity: opacity,
              child: Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: AndyColors.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
