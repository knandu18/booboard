// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: a word-level difference between the sentence as typed and the fixed one, for the highlights in the
// strip (added words: tinted and underlined; removed words: struck through and faded).

enum DiffKind { kept, added, removed }

/// A run of words that were kept, added or removed. [text] has the words joined by single spaces.
class DiffSegment {
  const DiffSegment(this.kind, this.text);

  final DiffKind kind;
  final String text;

  @override
  bool operator ==(Object other) => other is DiffSegment && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);

  @override
  String toString() => '${kind.name}($text)';
}

/// Compares [before] and [after] word by word (words are split at white space and must match exactly, so a new
/// capital letter or full stop counts as a change). The result reads left to right: at each change the removed
/// words come first, then the added ones. Neighbouring words of the same kind are one segment.
List<DiffSegment> wordDiff(String before, String after) {
  final a = _words(before);
  final b = _words(after);
  final n = a.length;
  final m = b.length;
  // Longest common subsequence table, built from the end so the walk below runs forwards.
  final lcs = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      lcs[i][j] = a[i] == b[j]
          ? lcs[i + 1][j + 1] + 1
          : (lcs[i + 1][j] >= lcs[i][j + 1] ? lcs[i + 1][j] : lcs[i][j + 1]);
    }
  }
  final out = <DiffSegment>[];
  final removed = <String>[];
  final added = <String>[];
  void flush() {
    if (removed.isNotEmpty) out.add(DiffSegment(DiffKind.removed, removed.join(' ')));
    if (added.isNotEmpty) out.add(DiffSegment(DiffKind.added, added.join(' ')));
    removed.clear();
    added.clear();
  }

  void keep(String word) {
    flush();
    if (out.isNotEmpty && out.last.kind == DiffKind.kept) {
      out[out.length - 1] = DiffSegment(DiffKind.kept, '${out.last.text} $word');
    } else {
      out.add(DiffSegment(DiffKind.kept, word));
    }
  }

  var i = 0;
  var j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && a[i] == b[j]) {
      keep(a[i]);
      i++;
      j++;
    } else if (j >= m || (i < n && lcs[i + 1][j] >= lcs[i][j + 1])) {
      removed.add(a[i]);
      i++;
    } else {
      added.add(b[j]);
      j++;
    }
  }
  flush();
  return out;
}

/// Whether the diff has anything added or removed.
bool hasChanges(List<DiffSegment> diff) => diff.any((s) => s.kind != DiffKind.kept);

List<String> _words(String text) => text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
