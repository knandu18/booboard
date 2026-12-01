// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: which sentence the cursor is in, and how to replace it. The keyboard reads some text before and
// after the cursor ([kWriterWindow] characters each way) and works on that; it never reads the whole field.
//
// A sentence runs from the end of the one before (. ! ? or a new line) to its own end. A full stop only ends a
// sentence when a space or the end of the text follows it ("3.5" and "e.g.x" do not). When the cursor sits right
// after a full stop, or in the spaces after it, the sentence just finished is the one meant.

/// How many characters before and after the cursor are read.
const int kWriterWindow = 500;

/// The longest sentence that is sent to the model, in characters.
const int kWriterMaxSentence = 400;

/// The sentence around the cursor and the edit that replaces it.
class WriterSentence {
  const WriterSentence({
    required this.text,
    required this.deleteBefore,
    required this.deleteAfter,
    required this.prefix,
    required this.suffix,
    required this.tooLong,
  });

  /// The sentence without the spaces around it (its full stop or question mark stays).
  final String text;

  /// Characters to delete before and after the cursor to remove the sentence (UTF-16 units, as Android counts).
  final int deleteBefore;
  final int deleteAfter;

  /// Spaces between the cursor and the sentence. When the cursor sits in the spaces before or after the sentence,
  /// they are deleted with it and must be typed again: [prefix] before the new text, [suffix] after it.
  final String prefix;
  final String suffix;

  /// The sentence is too long to send, or its start is outside the text that was read.
  final bool tooLong;

  /// What to type in place of the sentence when its text becomes [replacement]: it puts back the spaces.
  String committed(String replacement) => '$prefix$replacement$suffix';

  /// Finds the sentence for [before] (the text before the cursor) and [after] (the text after it). Null when there
  /// is no text to check (empty, or only spaces).
  static WriterSentence? find(String before, String after) {
    final all = '$before$after';
    final cursor = before.length;
    final spans = _spans(all);
    if (spans.isEmpty) return null;

    // The sentence the cursor is in. Right after its last character (or in the spaces after it) is still in it.
    var index = -1;
    for (var i = 0; i < spans.length; i++) {
      if (cursor >= spans[i].start && cursor <= spans[i].end) {
        index = i;
        if (cursor > spans[i].start) break;
      }
    }
    if (index < 0) index = cursor <= spans.first.start ? 0 : spans.length - 1;
    var span = spans[index];
    // Only spaces: take the sentence before it, or the one after it when there is none.
    if (all.substring(span.start, span.end).trim().isEmpty) {
      var found = -1;
      for (var i = index - 1; i >= 0; i--) {
        if (all.substring(spans[i].start, spans[i].end).trim().isNotEmpty) {
          found = i;
          break;
        }
      }
      if (found < 0) {
        for (var i = index + 1; i < spans.length; i++) {
          if (all.substring(spans[i].start, spans[i].end).trim().isNotEmpty) {
            found = i;
            break;
          }
        }
      }
      if (found < 0) return null;
      span = spans[found];
    }

    final raw = all.substring(span.start, span.end);
    final lead = raw.length - raw.trimLeft().length;
    final trimmed = raw.trim();
    final a = span.start + lead;
    final b = a + trimmed.length;

    var deleteBefore = 0;
    var deleteAfter = 0;
    var prefix = '';
    var suffix = '';
    if (cursor >= a && cursor <= b) {
      deleteBefore = cursor - a;
      deleteAfter = b - cursor;
    } else if (cursor > b) {
      deleteBefore = cursor - a;
      suffix = all.substring(b, cursor);
    } else {
      deleteAfter = b - cursor;
      prefix = all.substring(cursor, a);
    }

    // The window may have cut the sentence: no end found before the text runs out at a window's edge.
    final cutAtStart = span.start == 0 && before.length >= kWriterWindow;
    final cutAtEnd = span.end == all.length && !span.ended && after.length >= kWriterWindow;
    return WriterSentence(
      text: trimmed,
      deleteBefore: deleteBefore,
      deleteAfter: deleteAfter,
      prefix: prefix,
      suffix: suffix,
      tooLong: trimmed.length > kWriterMaxSentence || cutAtStart || cutAtEnd,
    );
  }

  /// The text to continue: the current paragraph before the cursor, the last [max] characters of it, cut at a
  /// word. Empty when the cursor is at the start of a paragraph.
  static String paragraphBefore(String before, {int max = 300}) {
    var text = before;
    final newline = text.lastIndexOf('\n');
    if (newline >= 0) text = text.substring(newline + 1);
    if (text.length > max) {
      text = text.substring(text.length - max);
      final space = text.indexOf(RegExp(r'\s'));
      if (space >= 0 && space < text.length - 1) text = text.substring(space + 1);
    }
    return text.trimRight();
  }
}

class _Span {
  const _Span(this.start, this.end, this.ended);

  final int start;

  /// Exclusive. The sentence's own end mark is inside; the white space after it belongs to the next span.
  final int end;

  /// The span ends with an end mark or a new line (not just with the end of the text).
  final bool ended;
}

const String _marks = '.!?…。！？';
const String _closers = '"\'”’»)]」';
const String _hardMarks = '。！？';

List<_Span> _spans(String text) {
  final spans = <_Span>[];
  var start = 0;
  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (ch == '\n') {
      spans.add(_Span(start, i, true));
      start = i + 1;
      i++;
      continue;
    }
    if (_marks.contains(ch)) {
      var j = i;
      while (j < text.length && _marks.contains(text[j])) {
        j++;
      }
      final hard = _hardMarks.contains(text[j - 1]);
      var k = j;
      while (k < text.length && _closers.contains(text[k])) {
        k++;
      }
      final atBreak = k >= text.length || text[k] == ' ' || text[k] == '\t' || text[k] == '\n' || text[k] == '\r';
      if (hard || atBreak) {
        spans.add(_Span(start, k, true));
        start = k;
        i = k;
        continue;
      }
      i = j;
      continue;
    }
    i++;
  }
  if (start < text.length || spans.isEmpty) spans.add(_Span(start, text.length, false));
  return spans;
}
