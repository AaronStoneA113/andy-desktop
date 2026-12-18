import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:andy/models/chat_models.dart';
import 'package:andy/services/chat_history_store.dart';

void main() {
  test('SmartChatNamer strips filler words and keeps concise title', () {
    final title = SmartChatNamer.generateTitle([
      ChatMessage(
        id: '1',
        isUser: true,
        text: 'Hey Andy, can you please fix the FreeLLMAPI routing bug in composer.dart?',
      ),
    ]);
    expect(title, 'Fix the FreeLLMAPI routing bug...');
  });

  test('SmartChatNamer handles slash commands and attachments', () {
    expect(
      SmartChatNamer.generateTitle([
        ChatMessage(id: '1', isUser: true, text: '/handoff'),
      ]),
      'Session Handoff',
    );
    expect(
      SmartChatNamer.generateTitle([
        ChatMessage(
          id: '1',
          isUser: true,
          text: '',
          attachments: [
            AttachmentItem(
              category: AttachmentCategory.img,
              name: 'screenshot.png',
              path: '/tmp/screenshot.png',
            ),
          ],
        ),
      ]),
      'Review screenshot.png',
    );
  });

  test('ChatHistoryStore saves, lists, loads, renames, and deletes', () async {
    final tmpDir = await Directory.systemTemp.createTemp('andy_hist_test_');
    addTearDown(() => tmpDir.delete(recursive: true));

    final store = ChatHistoryStore(dirPath: tmpDir.path);
    await store.saveChat(
      SavedChatRecord(
        id: 'chat-1',
        title: 'Debug Ollama Fallback',
        cwd: '/tmp',
        updatedAt: DateTime(2026, 12, 9, 4, 20),
        messages: [
          ChatMessage(id: 'm1', isUser: true, text: 'check ollama'),
          ChatMessage(id: 'm2', isUser: false, text: 'Ollama OK'),
        ],
      ),
    );

    final list = await store.listChats();
    expect(list.length, 1);
    expect(list.first.title, 'Debug Ollama Fallback');

    await store.renameChat('chat-1', 'Ollama Check');
    final loaded = await store.loadChat('chat-1');
    expect(loaded?.title, 'Ollama Check');
    expect(loaded?.isCustomTitle, true);
    expect(loaded?.messages.length, 2);

    await store.deleteChat('chat-1');
    expect(await store.listChats(), isEmpty);
    expect(File(p.join(tmpDir.path, 'chat-1.json')).existsSync(), false);
  });
}
