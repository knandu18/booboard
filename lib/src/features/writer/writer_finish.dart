// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: the "Finish" chips. The model continues the text before the cursor (16 tokens at most); each
// continuation is cut at its first sentence end and cleaned here. Anything that does not read like the next words
// of the message (a repeat of the input, chat talk, markup, another script) is dropped.
import 'writer_guard.dart';

/// Three requests for three different ideas: one greedy (temperature 0), two random ones.
const List<({double temperature, int seed})> kFinishAttempts = [
  (temperature: 0, seed: 0),
  (temperature: 0.8, seed: 11),
  (temperature: 0.8, seed: 23),
];

/// Most new tokens per idea.
const int kFinishMaxTokens = 16;

/// From this many words on, a continuation without an end mark is assumed to be cut off by the token limit.
const int _cutOffWords = 8;

/// The idea in [raw] for text that ends with [before], or null when it is not usable.
String? cleanFinish(String raw, String before) {
  var s = raw.replaceAll(RegExp(r'<\|[^|>]*\|>'), '');
  final newline = s.indexOf('\n');
  if (newline >= 0) s = s.substring(0, newline);
  s = s.trim();
  if (s.isEmpty) return null;

  // Cut at the first sentence end (the mark stays).
  final end = RegExp(r'''[.!?…]+["'”’)\]]*(?=\s|$)''').firstMatch(s);
  if (end != null) {
    s = s.substring(0, end.end).trim();
  } else if (s.split(RegExp(r'\s+')).length >= _cutOffWords) {
    // No end in sight: the token limit probably cut the last word in half.
    final i = s.lastIndexOf(RegExp(r'\s'));
    s = s.substring(0, i).trimRight();
  }

  if (!RegExp(r'\p{L}', unicode: true).hasMatch(s)) return null;
  if (RegExp(r'[$\\{}<>|`#*_=~^]').hasMatch(s)) return null;
  if (!sameScript(before, s) || talksLikeAssistant(s)) return null;

  final words = writerWords(s);
  final beforeWords = writerWords(before);
  if (words.isEmpty) return null;
  final joined = ' ${words.join(' ')} ';
  if (' ${beforeWords.join(' ')} '.contains(joined)) return null;
  if (beforeWords.length >= 3) {
    final tail = ' ${beforeWords.sublist(beforeWords.length - 3).join(' ')} ';
    if (joined.contains(tail)) return null;
  }
  return s;
}

/// The ideas to show: each cleaned, without empty ones or duplicates.
List<String> cleanFinishAll(Iterable<String> raws, String before) {
  final seen = <String>{};
  final out = <String>[];
  for (final raw in raws) {
    final s = cleanFinish(raw, before);
    if (s != null && seen.add(writerWords(s).join(' '))) out.add(s);
  }
  return out;
}

/// What to type at the cursor for [idea]: a space first when the text before the cursor ends in a word or
/// punctuation (and the idea does not start with punctuation of its own).
String finishInsertion(String idea, String? charBefore) {
  final startsWithMark = RegExp(r'^[.,;:!?)\]]').hasMatch(idea);
  final glued = charBefore != null && charBefore.isNotEmpty && charBefore.trim().isNotEmpty;
  return glued && !startsWithMark ? ' $idea' : idea;
}
