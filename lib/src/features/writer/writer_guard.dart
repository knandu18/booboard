// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: guards for what the model gives back. A small model sometimes answers the message instead of
// fixing it ("can you send me the file" -> "I can't send files."), translates it, or rewrites it. The strip must
// only offer a real correction, so every output goes through [judgeFix] first. The rules come from the model tests
// (`.design/writer-test/report2.txt` and `report3.txt`); the table in test/features/writer/writer_guard_test.dart
// has the real outputs.
//
// Rules, in order, for an output that is not just the input:
//   1. empty                                     -> rejected (empty)
//   2. starts like an answer ("I can't", "Sorry", "Yes,", "As an AI"...) while the input does not,
//      or talks about being an AI                -> rejected (answer)
//   3. the length is far from the input's        -> rejected (length): 0.6 to 1.7 times the input
//      (short inputs of under 8 characters: at most 8 characters more or fewer)
//   4. another script (Latin to Cyrillic...)     -> rejected (script)
//   5. fewer than half of the input's words kept (a spelling fix counts as kept: "recieve" -> "receive") -> rejected (overlap)
//   6. the input looks like another language (accents, or common Spanish, French, German... words) and the output
//      turned into English function words, or lost the accents      -> rejected (language)
//   7. a number, link, address, @name or #tag of the input is gone   -> rejected (details)
//   8. two or more words added after the input's last word (a made-up ending) -> those words are cut off
// Nothing here is logged or stored.

/// Why a fix was thrown away.
enum FixRejection { empty, answer, length, script, overlap, language, details }

sealed class FixVerdict {
  const FixVerdict();
}

/// A real correction: [text] differs from the input and passed every rule.
final class FixAccepted extends FixVerdict {
  const FixAccepted(this.text);

  final String text;
}

/// The model returned the input: nothing to fix ("Looks good").
final class FixUnchanged extends FixVerdict {
  const FixUnchanged();
}

final class FixRejected extends FixVerdict {
  const FixRejected(this.reason);

  final FixRejection reason;
}

/// Judges [raw], the model's output for [input] (the sentence as typed).
FixVerdict judgeFix(String input, String raw) {
  final source = input.trim();
  final out = cleanFixOutput(raw, source);
  if (out.isEmpty) return const FixRejected(FixRejection.empty);
  if (out == source) return const FixUnchanged();

  final inNorm = _normalise(source);
  final outNorm = _normalise(out);
  if (_looksLikeAnswer(inNorm, outNorm)) return const FixRejected(FixRejection.answer);

  final inLen = source.length;
  final outLen = out.length;
  final lengthOk = inLen < 8 ? (outLen - inLen).abs() <= 8 : outLen >= inLen * 0.6 && outLen <= inLen * 1.7;
  if (!lengthOk) return const FixRejected(FixRejection.length);

  final inScript = _dominantScript(source);
  final outScript = _dominantScript(out);
  if (inScript != null && outScript != null && inScript != outScript) {
    return const FixRejected(FixRejection.script);
  }

  final inWords = _words(source);
  final outWords = _words(out);
  if (inWords.isNotEmpty && keptShare(inWords, outWords) < 0.5) return const FixRejected(FixRejection.overlap);

  if (_languageChanged(source, out, inWords, outWords)) return const FixRejected(FixRejection.language);
  if (!_detailsKept(source, out)) return const FixRejected(FixRejection.details);

  // 8. The model kept writing after the input's last word (an unfinished "Can we move the meeting to" got
  //    "... to the meeting room?"). Fix only fixes; finishing is the Finish chips' job. Cut the made-up ending.
  final cut = cutInventedEnding(source, out);
  if (cut != null) return cut == source ? const FixUnchanged() : FixAccepted(cut);
  return FixAccepted(out);
}

/// [out] without the words the model added after the input's last word, when it added two or more; otherwise
/// null. Closing punctuation the input already had (". ! ? …") is kept.
String? cutInventedEnding(String source, String out) {
  final inWords = _words(source);
  if (inWords.isEmpty) return null;
  final matches = _wordRe.allMatches(out).toList();
  final lenient = inWords.length <= 3;
  final last = inWords.last;
  var j = matches.length - 1;
  while (j >= 0 && !_close(last, matches[j].group(0)!.toLowerCase().replaceAll(RegExp("['’]"), ''), lenient)) {
    j--;
  }
  if (j < 0 || matches.length - 1 - j < 2) return null;
  final end = RegExp(r'[.!?…]+$').firstMatch(source)?.group(0) ?? '';
  return out.substring(0, matches[j].end).trimRight() + end;
}

/// The model's output without the wrapping it sometimes adds: `<text>` tags, end-of-turn tokens, a second line,
/// and quotes around the whole message (unless the input had them too).
String cleanFixOutput(String raw, String input) {
  var s = raw.replaceAll(RegExp(r'<\|[^|>]*\|>'), '').trim();
  s = s.replaceAll(RegExp(r'^<text>\s*', caseSensitive: false), '');
  // A closing tag, also when the model stopped in the middle of it ("</te").
  s = s.replaceAll(RegExp(r'\s*</(?:t(?:e(?:x(?:t>?)?)?)?)?\s*$', caseSensitive: false), '');
  final lines = s.split(RegExp(r'\r?\n')).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty) return '';
  s = lines.first;
  const pairs = {'"': '"', '“': '”', "'": "'", '‘': '’', '«': '»', '「': '」'};
  final open = s.isEmpty ? null : s[0];
  final close = open == null ? null : pairs[open];
  if (close != null && s.length >= 2 && s.endsWith(close)) {
    final i = input.trim();
    final inputWrapped = i.length >= 2 && i[0] == open && i.endsWith(close);
    final inner = s.substring(1, s.length - 1);
    // Only a pair that wraps the whole message: no other quote of the same kind inside.
    if (!inputWrapped && !inner.contains(open!) && !(open != close && inner.contains(close))) {
      s = inner.trim();
    }
  }
  return s;
}

/// The share (0 to 1) of [inputWords] that the output still has. A word counts as kept when the output has the
/// same word or one a few letters away (a spelling or ending fix), so "recieve" -> "receive" is kept.
double keptShare(List<String> inputWords, List<String> outputWords) {
  if (inputWords.isEmpty) return 1;
  final free = List<bool>.filled(outputWords.length, true);
  final lenient = inputWords.length <= 3;
  var kept = 0;
  for (final w in inputWords) {
    for (var j = 0; j < outputWords.length; j++) {
      if (free[j] && _close(w, outputWords[j], lenient)) {
        free[j] = false;
        kept++;
        break;
      }
    }
  }
  return kept / inputWords.length;
}

/// Lower-case words of [text] without apostrophes ("You're" -> "youre").
List<String> _words(String text) => [
  for (final m in _wordRe.allMatches(text.toLowerCase())) m.group(0)!.replaceAll(RegExp("['’]"), ''),
];

final RegExp _wordRe = RegExp(r"[\p{L}\p{M}\p{N}]+(?:['’][\p{L}\p{M}]+)*", unicode: true);

/// Words joined by single spaces, for prefix checks.
String _normalise(String text) => _words(text).join(' ');

bool _close(String a, String b, bool lenient) {
  if (a == b) return true;
  final longest = a.length > b.length ? a.length : b.length;
  if (a.length < 3 || b.length < 3) return false;
  final allowed = lenient ? (longest * 0.5).floor() : (longest * 0.4).floor();
  final max = allowed < 1 ? 1 : allowed;
  if ((a.length - b.length).abs() > max) return false;
  return _editDistance(a, b) <= max;
}

/// Edit distance where swapping two neighbouring letters counts as one change.
int _editDistance(String a, String b) {
  final n = a.length;
  final m = b.length;
  final d = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = 0; i <= n; i++) {
    d[i][0] = i;
  }
  for (var j = 0; j <= m; j++) {
    d[0][j] = j;
  }
  for (var i = 1; i <= n; i++) {
    for (var j = 1; j <= m; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      var best = d[i - 1][j - 1] + cost;
      if (d[i - 1][j] + 1 < best) best = d[i - 1][j] + 1;
      if (d[i][j - 1] + 1 < best) best = d[i][j - 1] + 1;
      if (i > 1 &&
          j > 1 &&
          a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1) &&
          d[i - 2][j - 2] + 1 < best) {
        best = d[i - 2][j - 2] + 1;
      }
      d[i][j] = best;
    }
  }
  return d[n][m];
}

// ---- Answers instead of corrections -----------------------------------------------------------------------------

/// Ways an answer starts, written as normalised words (no apostrophes). Only a problem when the input does not
/// start the same way ("i cant wait" may become "I can't wait").
const List<String> _answerStarts = [
  'i cant',
  'i cannot',
  'i can not',
  'im sorry',
  'i am sorry',
  'sorry',
  'as an ai',
  'i am an ai',
  'im an ai',
  'i dont have',
  'i do not have',
  'i dont know',
  'i do not know',
  'im unable',
  'i am unable',
  'im not able',
  'i am not able',
  'unfortunately',
  'yes',
  'no',
  'sure',
  'of course',
  'certainly',
  'okay',
  'here is',
  'heres',
  'the corrected',
  'corrected',
];

/// Talk about being a program: never part of a fix unless the input said it.
const List<String> _answerAnywhere = ['as an ai', 'ai assistant', 'language model', 'i am an ai', 'im an ai'];

bool _looksLikeAnswer(String inNorm, String outNorm) {
  bool startsWith(String text, String phrase) => text == phrase || text.startsWith('$phrase ');
  for (final phrase in _answerStarts) {
    if (startsWith(outNorm, phrase) && !startsWith(inNorm, phrase)) return true;
  }
  for (final phrase in _answerAnywhere) {
    if (outNorm.contains(phrase) && !inNorm.contains(phrase)) return true;
  }
  return false;
}

// ---- Scripts and languages ---------------------------------------------------------------------------------------

enum _Script { latin, cyrillic, greek, arabic, hebrew, devanagari, bengali, tamil, thai, hangul, kana, han, other }

_Script _scriptOf(int r) {
  if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F && r != 0xD7 && r != 0xF7)) {
    return _Script.latin;
  }
  if (r >= 0x1E00 && r <= 0x1EFF) return _Script.latin;
  if (r >= 0x370 && r <= 0x3FF) return _Script.greek;
  if (r >= 0x400 && r <= 0x52F) return _Script.cyrillic;
  if (r >= 0x590 && r <= 0x5FF) return _Script.hebrew;
  if ((r >= 0x600 && r <= 0x6FF) || (r >= 0x750 && r <= 0x77F)) return _Script.arabic;
  if (r >= 0x900 && r <= 0x97F) return _Script.devanagari;
  if (r >= 0x980 && r <= 0x9FF) return _Script.bengali;
  if (r >= 0xB80 && r <= 0xBFF) return _Script.tamil;
  if (r >= 0xE00 && r <= 0xE7F) return _Script.thai;
  if ((r >= 0xAC00 && r <= 0xD7AF) || (r >= 0x1100 && r <= 0x11FF)) return _Script.hangul;
  if (r >= 0x3040 && r <= 0x30FF) return _Script.kana;
  if ((r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF)) return _Script.han;
  return _Script.other;
}

/// The script most letters are in, or null when there are fewer than two letters.
_Script? _dominantScript(String text) {
  final counts = <_Script, int>{};
  var letters = 0;
  for (final r in text.runes) {
    final isLetter = _letterRe.hasMatch(String.fromCharCode(r));
    if (!isLetter) continue;
    letters++;
    counts.update(_scriptOf(r), (c) => c + 1, ifAbsent: () => 1);
  }
  if (letters < 2) return null;
  _Script? best;
  var most = 0;
  counts.forEach((s, c) {
    if (c > most) {
      best = s;
      most = c;
    }
  });
  return best;
}

final RegExp _letterRe = RegExp(r'^\p{L}$', unicode: true);

/// Function words that only English has (words that other languages share, like "a", "me" or "in", are left out).
const Set<String> _englishWords = {
  'the', 'and', 'of', 'that', 'it', 'its', 'with', 'for', 'you', 'your', 'this', 'have', 'has', 'will', 'my', 'but', //
  'they', 'we', 'to', 'are', 'i', 'he', 'she', 'would', 'could', 'can', 'there', 'their', 'what', 'when', 'where',
  'who', 'were', 'been', 'not',
};

/// Common function words of Spanish, Portuguese, French, Italian, German, Dutch and Indonesian that English does
/// not share. Two of them in the input mean "this is not English".
const Set<String> _foreignWords = {
  'el', 'los', 'las', 'una', 'pero', 'porque', 'muy', 'yo', 'con', 'por', 'para', 'del', 'que', 'est', 'les', //
  'des', 'une', 'je', 'vous', 'nous', 'pas', 'et', 'ich', 'und', 'der', 'die', 'das', 'ist', 'nicht', 'ein',
  'eine', 'mit', 'habe', 'saya', 'yang', 'dan', 'tidak', 'dengan', 'adalah', 'sudah', 'tapi', 'uma', 'você',
  'mas', 'sono', 'che', 'per', 'non', 'het', 'een', 'niet', 'voor', 'ik', 'ja', 'gestern', 'heute', 'wir',
};

int _accents(String text) => RegExp(r'[À-ÖØ-öø-ɏḀ-ỿ]').allMatches(text).length;

bool _languageChanged(String input, String output, List<String> inWords, List<String> outWords) {
  final foreignHits = inWords.where(_foreignWords.contains).length;
  final inAccents = _accents(input);
  final looksForeign = foreignHits >= 2 || (inAccents >= 1 && foreignHits >= 1) || inAccents >= 2;
  if (!looksForeign) return false;
  // Accents are part of the spelling: a fix may add them, but dropping most of them means it was rewritten.
  if (inAccents >= 2 && _accents(output) * 2 < inAccents) return true;
  if (outWords.length < 3) return false;
  final inEnglish = inWords.where(_englishWords.contains).toSet();
  final newEnglish = outWords.where((w) => _englishWords.contains(w) && !inEnglish.contains(w)).length;
  return newEnglish >= 2 && newEnglish / outWords.length >= 0.25;
}

// ---- Details that must survive -----------------------------------------------------------------------------------

bool _detailsKept(String input, String output) {
  for (final m in RegExp(r'\d+').allMatches(input)) {
    if (!output.contains(m.group(0)!)) return false;
  }
  for (final token in input.split(RegExp(r'\s+'))) {
    final t = token.replaceAll(RegExp(r'^[(\["“]+|[)\]"”.,;:!?]+$'), '');
    final special = t.contains('@') || t.contains('://') || t.startsWith('www.') || t.startsWith('#');
    if (special && t.isNotEmpty && !output.contains(t)) return false;
  }
  return true;
}

// ---- Helpers for finishing a sentence ----------------------------------------------------------------------------

/// Whether [a] and [b] are written in the same script (true when either has too few letters to tell).
bool sameScript(String a, String b) {
  final sa = _dominantScript(a);
  final sb = _dominantScript(b);
  return sa == null || sb == null || sa == sb;
}

/// Whether [text] talks like an assistant ("As an AI", "I'm here to help") instead of continuing a message.
bool talksLikeAssistant(String text) {
  final n = _normalise(text);
  return _answerAnywhere.any(n.contains) ||
      n.contains('here to help') ||
      n.contains('happy to help') ||
      n.contains('hope this helps');
}

/// Lower-case words without apostrophes (the same words [keptShare] compares).
List<String> writerWords(String text) => _words(text);
