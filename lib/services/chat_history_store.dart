import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'app_config.dart';

import '../models/chat_models.dart';

class SavedChatSummary {
  const SavedChatSummary({
    required this.id,
    required this.title,
    required this.cwd,
    required this.updatedAt,
    required this.messageCount,
    this.isCustomTitle = false,
    this.archived = false,
    this.tags = const [],
  });

  final String id;
  final String title;
  final String cwd;
  final DateTime updatedAt;
  final int messageCount;
  final bool isCustomTitle;
  final bool archived;
  final List<String> tags;

  static const int staleAfterDays = 21;

  bool isStale({DateTime? now}) {
    if (archived) return false;
    final ref = now ?? DateTime.now();
    return ref.difference(updatedAt).inDays >= staleAfterDays;
  }
}

class SavedChatRecord {
  const SavedChatRecord({
    required this.id,
    required this.title,
    required this.cwd,
    required this.updatedAt,
    required this.messages,
    this.sessionId,
    this.isCustomTitle = false,
    this.archived = false,
    this.tags = const [],
  });

  final String id;
  final String title;
  final String cwd;
  final DateTime updatedAt;
  final List<ChatMessage> messages;
  final String? sessionId;
  final bool isCustomTitle;
  final bool archived;
  final List<String> tags;
}

class SmartChatNamer {
  static final _fillerPrefix = RegExp(
    r'^(?:hey\s+andy[,\s]*|andy[,\s]*|please\s+|can\s+you\s+|could\s+you\s+|would\s+you\s+|help\s+me\s+(?:to\s+)?|i\s+want\s+(?:you\s+)?to\s+|i\s+need\s+(?:you\s+)?to\s+|how\s+do\s+i\s+|how\s+to\s+|tell\s+me\s+|explain\s+)',
    caseSensitive: false,
  );

  static String generateTitle(
    List<ChatMessage> messages, {
    String? cwd,
  }) {
    final firstUser = messages.where((m) => m.isUser).firstOrNull;
    if (firstUser == null) return 'New Chat';

    var raw = firstUser.text.trim();
    if (raw.isEmpty && firstUser.attachments.isNotEmpty) {
      final names = firstUser.attachments.map((a) => a.name).take(2).join(', ');
      return _truncate('Review $names', 46);
    }

    if (raw.startsWith('/')) {
      final parts = raw.split(RegExp(r'\s+'));
      final cmd = parts.first.substring(1).toLowerCase();
      final rest = parts.skip(1).join(' ').trim();
      if (rest.isEmpty) {
        return switch (cmd) {
          'handoff' => 'Session Handoff',
          'memory' => 'Memory Index',
          'compact' => 'Compact Context',
          'scan' => 'Skylos Scan',
          'rtk' => 'RTK Summary',
          'voice' => 'Voice Dictation',
          _ => '/$cmd Session',
        };
      }
      raw = rest;
    }

    raw = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    for (int i = 0; i < 3; i++) {
      final stripped = raw.replaceFirst(_fillerPrefix, '').trim();
      if (stripped == raw || stripped.isEmpty) break;
      raw = stripped;
    }

    raw = raw.replaceAll(RegExp(r'[?!.]+$'), '').trim();
    if (raw.isEmpty) return 'Chat Session';

    final words = raw.split(' ').take(7).toList();
    const trailingStopWords = {
      'in',
      'on',
      'at',
      'to',
      'for',
      'of',
      'with',
      'by',
      'from',
      'the',
      'a',
      'an',
      'and',
      'or',
    };
    while (words.length > 2 &&
        trailingStopWords.contains(words.last.toLowerCase())) {
      words.removeLast();
    }
    final picked = words.join(' ');
    final capitalized = picked[0].toUpperCase() + picked.substring(1);
    return _truncate(capitalized, 46);
  }

  static String _truncate(String s, int maxLen) {
    if (s.length <= maxLen) return s;
    final cut = s.substring(0, maxLen - 1);
    final lastSpace = cut.lastIndexOf(' ');
    if (lastSpace > maxLen ~/ 2) {
      final words = cut.substring(0, lastSpace).trimRight().split(' ');
      const stopWords = {'in', 'on', 'at', 'to', 'for', 'of', 'with', 'by', 'from', 'the', 'a', 'an', 'and', 'or'};
      while (words.length > 2 && stopWords.contains(words.last.toLowerCase())) {
        words.removeLast();
      }
      return '${words.join(' ')}...';
    }
    return '${cut.trimRight()}...';
  }
}

class ChatHistoryStore {
  ChatHistoryStore({String? dirPath}) : _overrideDirPath = dirPath;

  final String? _overrideDirPath;

  Directory _resolveDir() {
    if (_overrideDirPath != null) {
      return Directory(_overrideDirPath);
    }
    return Directory(p.join(AppConfig.stateDir, 'chats'));
  }

  Future<void> saveChat(SavedChatRecord record) async {
    try {
      final dir = _resolveDir();
      await dir.create(recursive: true);
      final file = File(p.join(dir.path, '${record.id}.json'));
      final payload = <String, dynamic>{
        'id': record.id,
        'title': record.title,
        'cwd': record.cwd,
        'sessionId': record.sessionId,
        'isCustomTitle': record.isCustomTitle,
        'archived': record.archived,
        'tags': record.tags,
        'updatedAt': record.updatedAt.toIso8601String(),
        'messages': record.messages
            .map((m) => <String, dynamic>{
                  'id': m.id,
                  'isUser': m.isUser,
                  'text': m.text,
                  'modelLabel': m.modelLabel,
                  'attachments': m.attachments
                      .map((a) => <String, dynamic>{
                            'category': a.category.name,
                            'name': a.name,
                            'path': a.path,
                            'mimeType': a.mimeType,
                          })
                      .toList(),
                })
            .toList(),
      };
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {}
  }

  Future<List<SavedChatSummary>> listChats() async {
    final out = <SavedChatSummary>[];
    try {
      final dir = _resolveDir();
      if (!await dir.exists()) return out;
      await for (final entity in dir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final decoded = jsonDecode(await entity.readAsString());
          if (decoded is! Map<String, dynamic>) continue;
          final id = decoded['id'] as String?;
          final title = decoded['title'] as String?;
          final cwd = decoded['cwd'] as String? ?? '';
          final updatedStr = decoded['updatedAt'] as String?;
          final msgs = decoded['messages'] as List<dynamic>? ?? const [];
          if (id == null || title == null) continue;
          final rawTags = decoded['tags'];
          final tags = rawTags is List
              ? rawTags.map((t) => '$t'.trim()).where((t) => t.isNotEmpty).toList()
              : const <String>[];
          out.add(
            SavedChatSummary(
              id: id,
              title: title,
              cwd: cwd,
              updatedAt: DateTime.tryParse(updatedStr ?? '') ??
                  await entity.lastModified(),
              messageCount: msgs.length,
              isCustomTitle: decoded['isCustomTitle'] == true,
              archived: decoded['archived'] == true,
              tags: tags,
            ),
          );
        } catch (_) {}
      }
      out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    } catch (_) {}
    return out;
  }

  Future<SavedChatRecord?> loadChat(String id) async {
    try {
      final file = File(p.join(_resolveDir().path, '$id.json'));
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final rawMsgs = decoded['messages'] as List<dynamic>? ?? const [];
      final messages = <ChatMessage>[];
      for (final item in rawMsgs) {
        if (item is! Map<String, dynamic>) continue;
        final rawAtts = item['attachments'] as List<dynamic>? ?? const [];
        final atts = <AttachmentItem>[];
        for (final a in rawAtts) {
          if (a is! Map<String, dynamic>) continue;
          final catName = a['category'] as String? ?? 'file';
          final cat = AttachmentCategory.values.firstWhere(
            (e) => e.name == catName,
            orElse: () => AttachmentCategory.file,
          );
          atts.add(
            AttachmentItem(
              category: cat,
              name: a['name'] as String? ?? 'file',
              path: a['path'] as String? ?? '',
              mimeType: a['mimeType'] as String?,
            ),
          );
        }
        messages.add(
          ChatMessage(
            id: item['id'] as String? ?? '${messages.length}',
            isUser: item['isUser'] == true,
            text: item['text'] as String? ?? '',
            attachments: atts,
            modelLabel: item['modelLabel'] as String?,
          ),
        );
      }
      final rawTags = decoded['tags'];
      final tags = rawTags is List
          ? rawTags.map((t) => '$t'.trim()).where((t) => t.isNotEmpty).toList()
          : const <String>[];
      return SavedChatRecord(
        id: decoded['id'] as String? ?? id,
        title: decoded['title'] as String? ?? 'Saved Chat',
        cwd: decoded['cwd'] as String? ?? '',
        sessionId: decoded['sessionId'] as String?,
        isCustomTitle: decoded['isCustomTitle'] == true,
        archived: decoded['archived'] == true,
        tags: tags,
        updatedAt: DateTime.tryParse(decoded['updatedAt'] as String? ?? '') ??
            DateTime.now(),
        messages: messages,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> renameChat(String id, String newTitle) async {
    final rec = await loadChat(id);
    if (rec == null) return;
    await saveChat(
      SavedChatRecord(
        id: rec.id,
        title: newTitle.trim().isEmpty ? rec.title : newTitle.trim(),
        cwd: rec.cwd,
        updatedAt: rec.updatedAt,
        messages: rec.messages,
        sessionId: rec.sessionId,
        isCustomTitle: true,
        archived: rec.archived,
        tags: rec.tags,
      ),
    );
  }

  Future<void> setArchived(String id, bool archived) async {
    final rec = await loadChat(id);
    if (rec == null) return;
    await saveChat(
      SavedChatRecord(
        id: rec.id,
        title: rec.title,
        cwd: rec.cwd,
        updatedAt: rec.updatedAt,
        messages: rec.messages,
        sessionId: rec.sessionId,
        isCustomTitle: rec.isCustomTitle,
        archived: archived,
        tags: rec.tags,
      ),
    );
  }

  Future<void> setTags(String id, List<String> tags) async {
    final rec = await loadChat(id);
    if (rec == null) return;
    final clean = <String>[];
    final seen = <String>{};
    for (final raw in tags) {
      final t = raw.trim().toLowerCase();
      if (t.isNotEmpty && seen.add(t)) clean.add(t);
    }
    await saveChat(
      SavedChatRecord(
        id: rec.id,
        title: rec.title,
        cwd: rec.cwd,
        updatedAt: rec.updatedAt,
        messages: rec.messages,
        sessionId: rec.sessionId,
        isCustomTitle: rec.isCustomTitle,
        archived: rec.archived,
        tags: clean,
      ),
    );
  }

  Future<void> deleteChat(String id) async {
    try {
      final file = File(p.join(_resolveDir().path, '$id.json'));
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
