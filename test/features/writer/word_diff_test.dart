// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:booboard/src/features/writer/word_diff.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const kept = DiffKind.kept;
  const added = DiffKind.added;
  const removed = DiffKind.removed;

  test('the design example: removed words come first, then what replaces them', () {
    final d = wordDiff(
      'i has went to the store yesterday and buyed some apple',
      'I went to the store yesterday and bought some apples.',
    );
    expect(d, const [
      DiffSegment(removed, 'i has'),
      DiffSegment(added, 'I'),
      DiffSegment(kept, 'went to the store yesterday and'),
      DiffSegment(removed, 'buyed'),
      DiffSegment(added, 'bought'),
      DiffSegment(kept, 'some'),
      DiffSegment(removed, 'apple'),
      DiffSegment(added, 'apples.'),
    ]);
  });

  test('the same text has one kept segment and no changes', () {
    final d = wordDiff('Sounds good, see you then!', 'Sounds good, see you then!');
    expect(d, const [DiffSegment(kept, 'Sounds good, see you then!')]);
    expect(hasChanges(d), isFalse);
  });

  test('a new full stop is an added word', () {
    final d = wordDiff('me and him was late', 'me and him was late.');
    expect(d, const [DiffSegment(kept, 'me and him was'), DiffSegment(removed, 'late'), DiffSegment(added, 'late.')]);
    expect(hasChanges(d), isTrue);
  });

  test('a word that is only added, and one that is only removed', () {
    expect(wordDiff('go home', 'go back home'), const [
      DiffSegment(kept, 'go'),
      DiffSegment(added, 'back'),
      DiffSegment(kept, 'home'),
    ]);
    expect(wordDiff('go back home', 'go home'), const [
      DiffSegment(kept, 'go'),
      DiffSegment(removed, 'back'),
      DiffSegment(kept, 'home'),
    ]);
  });

  test('empty sides', () {
    expect(wordDiff('', 'hello there'), const [DiffSegment(added, 'hello there')]);
    expect(wordDiff('hello there', ''), const [DiffSegment(removed, 'hello there')]);
    expect(wordDiff('', ''), isEmpty);
  });

  test('white space does not matter, only the words', () {
    expect(wordDiff('a  b\tc', 'a b c'), const [DiffSegment(kept, 'a b c')]);
  });

  test('putting the kept and added words back together gives the fixed sentence', () {
    const before = 'she dont like coffee but she drink tea every morning';
    const after = "She doesn't like coffee, but she drinks tea every morning.";
    final d = wordDiff(before, after);
    expect(d.where((s) => s.kind != removed).map((s) => s.text).join(' '), after);
    expect(d.where((s) => s.kind != added).map((s) => s.text).join(' '), before);
  });
}
