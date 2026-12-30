import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';

/// Persisted custom user dictionary stored at `~/.local/state/andy/custom_dictionary.txt`.
class CustomDictionary {
  static Set<String>? _cache;

  static String get _filePath {
    final home = Platform.environment['HOME'] ?? '/tmp';
    return '$home/.local/state/andy/custom_dictionary.txt';
  }

  static Set<String> load() {
    if (_cache != null) return _cache!;
    final set = <String>{};
    try {
      final file = File(_filePath);
      if (file.existsSync()) {
        for (final line in file.readAsLinesSync()) {
          final w = line.trim().toLowerCase();
          if (w.isNotEmpty) set.add(w);
        }
      }
    } catch (_) {}
    _cache = set;
    return set;
  }

  static bool contains(String word) => load().contains(word.toLowerCase());

  static Future<void> add(String word) async {
    final clean = word.trim();
    if (clean.isEmpty) return;
    final set = load();
    if (!set.add(clean.toLowerCase())) return;
    try {
      final file = File(_filePath);
      await file.parent.create(recursive: true);
      await file.writeAsString('${set.join('\n')}\n');
    } catch (_) {}
  }

  /// Returns the word token + range at [offset], or `null` if none.
  static ({String word, TextRange range})? wordAt(String text, int offset) {
    if (text.isEmpty || offset < 0 || offset > text.length) return null;
    for (final m in RegExp(r"\b[A-Za-z][A-Za-z']*\b").allMatches(text)) {
      if (offset >= m.start && offset <= m.end) {
        return (
          word: m.group(0)!,
          range: TextRange(start: m.start, end: m.end),
        );
      }
    }
    return null;
  }
}

/// System-backed spellcheck service using `/usr/bin/aspell` on Linux.
class AspellSpellCheckService extends SpellCheckService {
  AspellSpellCheckService({this.aspellPath = '/usr/bin/aspell'});

  final String aspellPath;
  bool? _hasAspell;
  final Map<String, List<String>> _lastSuggestions = {};

  static final RegExp _wordRe = RegExp(r"\b[A-Za-z][A-Za-z']*\b");
  static final RegExp _camelOrCodeRe = RegExp(r'[A-Z]{2,}|[a-z][A-Z]');

  /// Returns cached suggestions for a flagged [word], or `null` if it's not flagged.
  List<String>? suggestionsFor(String word) =>
      _lastSuggestions[word.toLowerCase()];

  /// Checks a single [word] via `/usr/bin/aspell` and returns suggestions if
  /// misspelled, or `null` if valid/skipped.
  Future<List<String>?> checkWordSuggestions(String word) async {
    final lower = word.toLowerCase();
    if (_lastSuggestions.containsKey(lower)) return _lastSuggestions[lower];
    if (word.length < 3 ||
        _camelOrCodeRe.hasMatch(word) ||
        CustomDictionary.contains(word)) {
      return null;
    }
    _hasAspell ??= File(aspellPath).existsSync();
    if (!_hasAspell!) return null;

    try {
      final proc = await Process.start(
        aspellPath,
        const ['-a', '--lang=en', '--encoding=utf-8'],
      );
      proc.stdin.writeln(word);
      await proc.stdin.close();
      final out = await proc.stdout
          .transform(const SystemEncoding().decoder)
          .join();
      await proc.exitCode;
      for (final line in out.split('\n')) {
        if (line.startsWith('& ')) {
          final colon = line.indexOf(':');
          final suggestions = colon != -1
              ? line
                  .substring(colon + 1)
                  .split(',')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .take(4)
                  .toList()
              : const <String>[];
          _lastSuggestions[lower] = suggestions;
          return suggestions;
        } else if (line.startsWith('# ')) {
          _lastSuggestions[lower] = const <String>[];
          return const <String>[];
        }
      }
      _lastSuggestions.remove(lower);
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Returns a high-confidence autocorrection for a single misspelled [word]
  /// (including missing-letter / transposed typos like `feautre` -> `feature`),
  /// or `null` if the word is valid or ambiguous.
  Future<String?> autoCorrectWord(String word) async {
    // Only auto-correct lowercase or sentence-cased words (skip proper nouns
    // mid-sentence like "Abhishek" unless lowercase typo).
    if (word.length < 3 || _camelOrCodeRe.hasMatch(word)) return null;
    if (CustomDictionary.contains(word)) return null;

    final suggs = await checkWordSuggestions(word);
    if (suggs == null || suggs.isEmpty) return null;

    final top = suggs.first;
    if (top.contains(' ') || top.contains('-')) return null;

    // Require edit distance <= 2 so we don't turn unrelated words into nonsense.
    final dist = _damerauLevenshtein(word.toLowerCase(), top.toLowerCase());
    if (dist > 2) return null;

    // If user typed lowercase, keep lowercase unless suggestion is a proper noun
    // like "I". If user capitalized first letter, preserve capitalization.
    if (word[0] == word[0].toUpperCase()) {
      return top[0].toUpperCase() + top.substring(1);
    }
    return top.toLowerCase() == top ? top : top.toLowerCase();
  }

  static int _damerauLevenshtein(String a, String b) {
    final m = a.length;
    final n = b.length;
    final d = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (var i = 0; i <= m; i++) {
      d[i][0] = i;
    }
    for (var j = 0; j <= n; j++) {
      d[0][j] = j;
    }
    for (var i = 1; i <= m; i++) {
      for (var j = 1; j <= n; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        var val = d[i - 1][j] + 1;
        if (d[i][j - 1] + 1 < val) val = d[i][j - 1] + 1;
        if (d[i - 1][j - 1] + cost < val) val = d[i - 1][j - 1] + cost;
        if (i > 1 &&
            j > 1 &&
            a[i - 1] == b[j - 2] &&
            a[i - 2] == b[j - 1] &&
            d[i - 2][j - 2] + cost < val) {
          val = d[i - 2][j - 2] + cost;
        }
        d[i][j] = val;
      }
    }
    return d[m][n];
  }

  @override
  Future<List<SuggestionSpan>?> fetchSpellCheckSuggestions(
    Locale locale,
    String text,
  ) async {
    if (text.trim().isEmpty || text.trimLeft().startsWith('/')) {
      return const <SuggestionSpan>[];
    }

    _hasAspell ??= File(aspellPath).existsSync();
    if (!_hasAspell!) return null;

    final words = <_WordToken>[];
    for (final m in _wordRe.allMatches(text)) {
      final word = m.group(0)!;
      if (word.length < 3 || _camelOrCodeRe.hasMatch(word)) continue;
      if (CustomDictionary.contains(word)) continue;
      // Skip words inside inline `code` or URLs/paths.
      final before = m.start > 0 ? text[m.start - 1] : '';
      final after = m.end < text.length ? text[m.end] : '';
      if (before == '/' || before == '_' || before == '.' || after == '.') {
        continue;
      }
      words.add(_WordToken(word, m.start, m.end));
    }
    if (words.isEmpty) {
      _lastSuggestions.clear();
      return const <SuggestionSpan>[];
    }

    try {
      final proc = await Process.start(
        aspellPath,
        const ['-a', '--lang=en', '--encoding=utf-8'],
      );
      proc.stdin.writeln(words.map((w) => w.word).join(' '));
      await proc.stdin.close();

      final stdoutText = await proc.stdout
          .transform(const SystemEncoding().decoder)
          .join();
      await proc.exitCode;

      final spans = <SuggestionSpan>[];
      _lastSuggestions.clear();
      var wordIdx = 0;
      for (final line in stdoutText.split('\n')) {
        if (line.isEmpty || line.startsWith('@')) continue;
        if (wordIdx >= words.length) break;

        if (line.startsWith('*') || line.startsWith('+')) {
          wordIdx++;
        } else if (line.startsWith('& ')) {
          final colon = line.indexOf(':');
          final suggestions = colon != -1
              ? line
                  .substring(colon + 1)
                  .split(',')
                  .map((s) => s.trim())
                  .where((s) => s.isNotEmpty)
                  .take(4)
                  .toList()
              : const <String>[];
          final tok = words[wordIdx++];
          _lastSuggestions[tok.word.toLowerCase()] = suggestions;
          spans.add(
            SuggestionSpan(
              TextRange(start: tok.start, end: tok.end),
              suggestions,
            ),
          );
        } else if (line.startsWith('# ')) {
          final tok = words[wordIdx++];
          _lastSuggestions[tok.word.toLowerCase()] = const <String>[];
          spans.add(
            SuggestionSpan(
              TextRange(start: tok.start, end: tok.end),
              const <String>[],
            ),
          );
        }
      }
      return spans;
    } catch (_) {
      return null;
    }
  }
}

class _WordToken {
  const _WordToken(this.word, this.start, this.end);
  final String word;
  final int start;
  final int end;
}

class AutoCorrectResult {
  const AutoCorrectResult(this.text, this.cursorOffset);
  final String text;
  final int cursorOffset;
}

/// Lightweight typo, contraction, and basic grammar auto-corrector.
class ComposerAutoCorrect {
  static const Map<String, String> _typos = {
    'teh': 'the',
    'recieve': 'receive',
    'seperate': 'separate',
    'definately': 'definitely',
    'occured': 'occurred',
    'untill': 'until',
    'wich': 'which',
    'becuase': 'because',
    'alot': 'a lot',
    'dont': "don't",
    'doesnt': "doesn't",
    'didnt': "didn't",
    'cant': "can't",
    'wont': "won't",
    'isnt': "isn't",
    'arent': "aren't",
    'wasnt': "wasn't",
    'werent': "weren't",
    'hasnt': "hasn't",
    'havent': "haven't",
    'hadnt': "hadn't",
    'shouldnt': "shouldn't",
    'wouldnt': "wouldn't",
    'couldnt': "couldn't",
    'im': "I'm",
    'ive': "I've",
    'ill': "I'll",
    'thats': "that's",
    'whats': "what's",
    'theres': "there's",
    'heres': "here's",
    'youre': "you're",
    'theyre': "they're",
    'i': 'I',
  };

  static final RegExp _trailingWordRe = RegExp(
    r"(^|[\s(\[>])([A-Za-z]+)([\s.,!?;:)\]])$",
  );
  static final RegExp _grammarPhraseRe = RegExp(
    r'\b(should|would|could)\s+of\b([\s.,!?;:])$',
    caseSensitive: false,
  );

  /// Applies auto-correct when the user just typed a word boundary
  /// (space or punctuation) at [cursorOffset]. Returns `null` if unchanged.
  static AutoCorrectResult? apply(String text, int cursorOffset) {
    if (cursorOffset <= 1 || cursorOffset > text.length) return null;
    if (text.trimLeft().startsWith('/')) return null;

    final prefix = text.substring(0, cursorOffset);
    final suffix = text.substring(cursorOffset);

    // Skip inside odd number of backticks (inline code).
    if ('`'.allMatches(prefix).length.isOdd) return null;

    final phraseMatch = _grammarPhraseRe.firstMatch(prefix);
    if (phraseMatch != null) {
      final modal = phraseMatch.group(1)!;
      final punct = phraseMatch.group(2)!;
      final replacement = '$modal have$punct';
      final newPrefix =
          prefix.substring(0, phraseMatch.start) + replacement;
      return AutoCorrectResult(newPrefix + suffix, newPrefix.length);
    }

    final m = _trailingWordRe.firstMatch(prefix);
    if (m == null) return null;

    final lead = m.group(1)!;
    final word = m.group(2)!;
    final trail = m.group(3)!;

    // Don't touch paths, identifiers, or custom dictionary words.
    if (lead == '/' || lead == '_' || CustomDictionary.contains(word)) {
      return null;
    }

    final lower = word.toLowerCase();
    String? fixed = _typos[lower];

    // Preserve initial capitalization for non-'i' words.
    if (fixed != null && lower != 'i' && word[0] == word[0].toUpperCase()) {
      fixed = fixed[0].toUpperCase() + fixed.substring(1);
    }

    // Sentence-start capitalization.
    final beforeLead = prefix.substring(0, m.start);
    final atSentenceStart = beforeLead.isEmpty ||
        RegExp(r'[.!?]\s*$').hasMatch(beforeLead + lead) ||
        lead.contains('\n');
    final candidate = fixed ?? word;
    if (atSentenceStart &&
        candidate.isNotEmpty &&
        candidate[0] == candidate[0].toLowerCase() &&
        candidate == word) {
      fixed = candidate[0].toUpperCase() + candidate.substring(1);
    }

    if (fixed == null || fixed == word) return null;

    final newPrefix = prefix.substring(0, m.start) + lead + fixed + trail;
    return AutoCorrectResult(newPrefix + suffix, newPrefix.length);
  }
}
