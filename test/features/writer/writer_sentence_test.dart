// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:booboard/src/features/writer/writer_finish.dart';
import 'package:booboard/src/features/writer/writer_sentence.dart';
import 'package:flutter_test/flutter_test.dart';

/// Marks the cursor with "|" and returns the sentence for it.
WriterSentence? find(String marked) {
  final i = marked.indexOf('|');
  return WriterSentence.find(marked.substring(0, i), marked.substring(i + 1));
}

void main() {
  group('the sentence around the cursor', () {
    test('at the end of the text', () {
      final s = find('Hello there. i has went to the store|')!;
      expect(s.text, 'i has went to the store');
      expect((s.deleteBefore, s.deleteAfter, s.prefix, s.suffix), (23, 0, '', ''));
      expect(s.tooLong, isFalse);
    });

    test('in the middle: it runs on to the next sentence end', () {
      final s = find('One. i has went to |the store. Next one.')!;
      expect(s.text, 'i has went to the store.');
      expect((s.deleteBefore, s.deleteAfter), (14, 10));
    });

    test('the first sentence', () {
      final s = find('i has went|. Then more.')!;
      expect(s.text, 'i has went.');
      expect((s.deleteBefore, s.deleteAfter), (10, 1));
    });

    test('right after a full stop means the sentence just finished', () {
      final s = find('Sounds good. See you then.|')!;
      expect(s.text, 'See you then.');
      expect(s.deleteBefore, 13);
    });

    test('in the spaces after a sentence: they are put back after the fix', () {
      final s = find('Hello there.  |')!;
      expect(s.text, 'Hello there.');
      expect((s.deleteBefore, s.deleteAfter, s.prefix, s.suffix), (14, 0, '', '  '));
      expect(s.committed('Hi there.'), 'Hi there.  ');
    });

    test('before the first word of the next sentence', () {
      final s = find('Done. |i has went home')!;
      expect(s.text, 'i has went home');
      expect((s.deleteBefore, s.deleteAfter), (0, 15));
    });

    test('in the spaces before a sentence: they are put back before the fix', () {
      final s = find('Done.|  i has went home')!;
      // Right after the full stop the sentence just finished is meant.
      expect(s.text, 'Done.');
      final t = find('Done. |  i has went home')!;
      expect(t.text, 'i has went home');
      expect((t.deleteBefore, t.deleteAfter, t.prefix), (0, 17, '  '));
      expect(t.committed('I went home'), '  I went home');
    });

    test('a new line ends a sentence', () {
      final s = find('first line\nsecond one has errors|')!;
      expect(s.text, 'second one has errors');
      final t = find('first line|\nsecond one')!;
      expect(t.text, 'first line');
    });

    test('? and ! end sentences, with closing quotes', () {
      expect(find('Really? yes it is|')!.text, 'yes it is');
      expect(find('Wow! i seen it|')!.text, 'i seen it');
      expect(find('He said "go." then i went|')!.text, 'then i went');
    });

    test('a full stop inside a number or a word does not end the sentence', () {
      expect(find('It costs 3.5 dollars today|')!.text, 'It costs 3.5 dollars today');
      expect(find('see www.example.com for more|')!.text, 'see www.example.com for more');
    });

    test('several full stops (an ellipsis) end it once', () {
      expect(find('Well... i dont know|')!.text, 'i dont know');
    });

    test('Chinese and Japanese end marks end sentences without a space', () {
      expect(find('你好。我今天很高兴|')!.text, '我今天很高兴');
    });

    test('emoji do not break the counts', () {
      final s = find('Hi 😀 i has went|')!;
      expect(s.text, 'Hi 😀 i has went');
      expect(s.deleteBefore, 'Hi 😀 i has went'.length);
    });

    test('nothing to check', () {
      expect(WriterSentence.find('', ''), isNull);
      expect(WriterSentence.find('   ', ''), isNull);
      expect(WriterSentence.find('  \n  ', '  '), isNull);
    });

    test('too long: more than 400 characters, or the window cut the start', () {
      expect(find('${'word ' * 90}|')!.tooLong, isTrue);
      final cut = WriterSentence.find('x' * kWriterWindow, '')!;
      expect(cut.tooLong, isTrue, reason: 'no sentence start was seen');
      final ok = WriterSentence.find('${'x' * (kWriterWindow - 40)}. i has went', '')!;
      expect(ok.tooLong, isFalse);
    });
  });

  group('the paragraph to continue', () {
    test('only the current paragraph', () {
      expect(WriterSentence.paragraphBefore('First.\nSecond one has '), 'Second one has');
      expect(WriterSentence.paragraphBefore('First.\n'), '');
    });

    test('the last 300 characters, cut at a word', () {
      final text = List.generate(100, (i) => 'word$i').join(' ');
      final p = WriterSentence.paragraphBefore(text);
      expect(p.length, lessThanOrEqualTo(300));
      expect(text.endsWith(p), isTrue);
      expect(p.startsWith('word'), isTrue, reason: 'not a word cut in half');
    });
  });

  group('finish ideas', () {
    test('cut at the first sentence end', () {
      expect(
        cleanFinish('for the pie. Then I went home.', 'I went to the store and bought some apples'),
        'for the pie.',
      );
      expect(cleanFinish('a great day! Happy birthday', 'Happy birthday! I hope you have'), 'a great day!');
    });

    test('a continuation that only ends the sentence is dropped', () {
      expect(cleanFinish('. How many apples did I buy?', 'I went to the store'), isNull);
    });

    test('empty, markup and chat talk are dropped', () {
      expect(cleanFinish('', 'I went'), isNull);
      expect(cleanFinish('   ', 'I went'), isNull);
      expect(cleanFinish(r'the problem. $$\int_{0}', 'Thanks so much for your help with'), 'the problem.');
      expect(cleanFinish(r'$$\int_{0}', 'Thanks'), isNull);
      expect(cleanFinish("I'm here to help you finish your sentence.", 'Thanks'), isNull);
      expect(cleanFinish('As an AI, I think so.', 'Can we'), isNull);
    });

    test('a repeat of the input is dropped', () {
      const before = 'Happy birthday! I hope you have';
      expect(cleanFinish('Happy birthday! I hope you have', before), isNull);
      expect(cleanFinish('I hope you have a great day!', before), isNull);
      expect(cleanFinish('birthday', before), isNull);
    });

    test('another script is dropped', () {
      expect(cleanFinish('привет', 'Hello and'), isNull);
    });

    test('only the first line counts, and tokens are removed', () {
      expect(cleanFinish('next week.\n\nQuestion: what?', 'Can we move the meeting to'), 'next week.');
      expect(cleanFinish('next week.<|im_end|>', 'Can we move the meeting to'), 'next week.');
    });

    test('a long idea without an end loses its last word, which may be cut', () {
      expect(
        cleanFinish('go to the beach and enjoy the sunshine with all', "The weather is so nice today, let's"),
        'go to the beach and enjoy the sunshine with',
      );
      expect(cleanFinish('go outside', "The weather is so nice today, let's"), 'go outside');
    });

    test('the list: empties and duplicates go', () {
      final list = cleanFinishAll(['for the pie.', '', 'For the pie.', 'and some milk.', ' '], 'I bought apples');
      expect(list, ['for the pie.', 'and some milk.']);
    });

    test('where the idea is typed', () {
      expect(finishInsertion('for the pie.', 's'), ' for the pie.');
      expect(finishInsertion('for the pie.', ' '), 'for the pie.');
      expect(finishInsertion('for the pie.', null), 'for the pie.');
      expect(finishInsertion('for the pie.', '\n'), 'for the pie.');
      expect(finishInsertion(', then home.', 's'), ', then home.');
      expect(finishInsertion('and more.', '.'), ' and more.');
    });
  });
}
