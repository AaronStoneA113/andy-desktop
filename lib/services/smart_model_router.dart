import '../models/chat_models.dart';

class RouteDecision {
  const RouteDecision({
    required this.modelId,
    required this.tierLabel,
    required this.reason,
  });

  final String modelId;
  final String tierLabel;
  final String reason;
}

class SmartModelRouter {
  static const lowModelId = 'gemini-4-hydrogen-low';
  static const mediumModelId = 'gemini-4-hydrogen-medium';
  static const highModelId = 'gemini-4-hydrogen-high';
  static const xHighModelId = 'gemini-4-hydrogen-xhigh';

  static final RegExp _xHighKeywords = RegExp(
    r'\b(architect|architecture|distributed|concurrency|race condition|deadlock|memory leak|cryptograph|security audit|migration|rewrite|full-stack|from scratch|deep dive|root cause)\b',
    caseSensitive: false,
  );

  static final RegExp _xHighCommands = RegExp(
    r'(^|\s)/(boost|teamwork|goal|plan)(\s|$)',
    caseSensitive: false,
  );

  static final RegExp _highKeywords = RegExp(
    r'\b(refactor|debug|stack trace|exception|compile error|multi-file|across files|implement|build the|create app|integration test|unit test|database|schema|protocol|acp|flutter|android|adb|docker|kubernetes)\b',
    caseSensitive: false,
  );

  static final RegExp _mediumKeywords = RegExp(
    r'\b(fix|tweak|update|edit|change|style|color|layout|button|script|summarize|explain|compare|check|read|inspect|list|status|diff)\b',
    caseSensitive: false,
  );

  static RouteDecision route({
    required String prompt,
    List<AttachmentItem> attachments = const [],
  }) {
    final normalized = prompt.trim();
    final lower = normalized.toLowerCase();
    final wordCount = normalized.isEmpty
        ? 0
        : normalized.split(RegExp(r'\s+')).length;

    if (_xHighCommands.hasMatch(lower) ||
        _xHighKeywords.hasMatch(lower) ||
        wordCount > 140) {
      return const RouteDecision(
        modelId: xHighModelId,
        tierLabel: 'XHigh',
        reason: 'Complex architecture or deep multi-step task',
      );
    }

    final codeOrDocAttachments = attachments
        .where((a) => a.category != AttachmentCategory.img)
        .length;

    if (_highKeywords.hasMatch(lower) ||
        codeOrDocAttachments >= 2 ||
        wordCount > 55 ||
        attachments.length >= 3) {
      return const RouteDecision(
        modelId: highModelId,
        tierLabel: 'High',
        reason: 'Multi-file coding or debugging task',
      );
    }

    if (_mediumKeywords.hasMatch(lower) ||
        attachments.isNotEmpty ||
        wordCount > 16 ||
        lower.startsWith('/')) {
      return const RouteDecision(
        modelId: mediumModelId,
        tierLabel: 'Medium',
        reason: 'Targeted edit, check, or UI tweak',
      );
    }

    return const RouteDecision(
      modelId: lowModelId,
      tierLabel: 'Low',
      reason: 'Quick chat or lightweight question',
    );
  }
}
