import 'dart:typed_data';

enum AttachmentCategory { img, code, doc, file }

extension AttachmentCategoryLabel on AttachmentCategory {
  String get label => switch (this) {
    AttachmentCategory.img => 'IMG',
    AttachmentCategory.code => 'CODE',
    AttachmentCategory.doc => 'DOC',
    AttachmentCategory.file => 'FILE',
  };
}

class AttachmentItem {
  AttachmentItem({
    required this.category,
    required this.name,
    required this.path,
    this.mimeType,
    this.bytes,
  });

  final AttachmentCategory category;
  final String name;
  final String path;
  final String? mimeType;
  final Uint8List? bytes;

  bool get isImage => category == AttachmentCategory.img;
}

class DiffLine {
  const DiffLine({required this.text, required this.isAdd});

  final String text;
  final bool isAdd;
}

enum ToolStatus { pending, inProgress, completed, failed }

class ToolStep {
  ToolStep({
    required this.id,
    required this.name,
    required this.title,
    required this.kind,
    this.status = ToolStatus.inProgress,
    this.commandLine,
    this.output,
    this.filePath,
    this.diffs = const [],
  });

  final String id;
  final String name;
  String title;
  String kind;
  ToolStatus status;
  String? commandLine;
  String? output;
  String? filePath;
  List<DiffLine> diffs;

  bool get isFileModification =>
      kind == 'edit' ||
      name == 'edit_file' ||
      name == 'write_file' ||
      diffs.isNotEmpty;
}

class PermissionOptionItem {
  const PermissionOptionItem({
    required this.optionId,
    required this.name,
    required this.kind,
  });

  final String optionId;
  final String name;
  final String kind;
}

class PermissionRequestItem {
  PermissionRequestItem({
    required this.rpcId,
    required this.toolCallId,
    required this.title,
    required this.commandSummary,
    required this.ruleKey,
    required this.ruleLabel,
    required this.options,
  });

  final Object rpcId;
  final String toolCallId;
  final String title;
  final String commandSummary;
  final String ruleKey;
  final String ruleLabel;
  final List<PermissionOptionItem> options;

  bool isResolved = false;
  String? decisionText;
}

class ThinkingState {
  ThinkingState({
    this.isLive = false,
    this.elapsedSeconds = 0.0,
    this.phaseLabel = 'Analyzing prompt...',
    this.thoughtBuffer = '',
    this.steps = const [],
  });

  bool isLive;
  double elapsedSeconds;
  String phaseLabel;
  String thoughtBuffer;
  List<String> steps;

  String get summaryLabel {
    final secs = elapsedSeconds.toStringAsFixed(1);
    if (isLive) {
      return '$phaseLabel (${secs}s)';
    }
    return 'Thought for ${secs}s';
  }
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.isUser,
    this.text = '',
    this.attachments = const [],
    this.thinking,
    List<ToolStep>? toolSteps,
    List<PermissionRequestItem>? permissionRequests,
    this.isStreaming = false,
    this.modelLabel,
  }) : toolSteps = toolSteps ?? [],
       permissionRequests = permissionRequests ?? [];

  final String id;
  final bool isUser;
  String text;
  final List<AttachmentItem> attachments;
  ThinkingState? thinking;
  final List<ToolStep> toolSteps;
  final List<PermissionRequestItem> permissionRequests;
  bool isStreaming;
  final String? modelLabel;

  bool get hasMeta =>
      thinking != null ||
      toolSteps.isNotEmpty ||
      permissionRequests.any((r) => r.isResolved);
}

class ModelPreset {
  const ModelPreset({
    required this.id,
    required this.label,
    required this.isAuto,
  });

  final String id;
  final String label;
  final bool isAuto;

  static const autoSmart = ModelPreset(
    id: 'auto',
    label: 'Auto (Smart)',
    isAuto: true,
  );

  static const List<ModelPreset> presets = [
    autoSmart,
    ModelPreset(
      id: 'gemini-4-hydrogen-high',
      label: 'Gemini 4 Hydrogen (High)',
      isAuto: false,
    ),
    ModelPreset(
      id: 'gemini-4-hydrogen-xhigh',
      label: 'Gemini 4 Hydrogen (XHigh)',
      isAuto: false,
    ),
    ModelPreset(
      id: 'gemini-4-hydrogen-medium',
      label: 'Gemini 4 Hydrogen (Medium)',
      isAuto: false,
    ),
    ModelPreset(
      id: 'gemini-4-hydrogen-low',
      label: 'Gemini 4 Hydrogen (Low)',
      isAuto: false,
    ),
  ];

  static ModelPreset fromModelId(String modelId) {
    return presets.firstWhere(
      (p) => p.id == modelId,
      orElse: () => autoSmart,
    );
  }
}

class SlashCommandItem {
  const SlashCommandItem({
    required this.name,
    required this.description,
  });

  final String name;
  final String description;
}

class SessionSummary {
  const SessionSummary({
    required this.sessionId,
    required this.cwd,
    required this.title,
    required this.updatedAt,
  });

  final String sessionId;
  final String cwd;
  final String title;
  final String updatedAt;
}

class QueuedPrompt {
  const QueuedPrompt({
    required this.text,
    this.attachments = const [],
  });

  final String text;
  final List<AttachmentItem> attachments;
}
