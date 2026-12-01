// SPDX-License-Identifier: GPL-3.0-or-later
//
// The guards, with real model outputs from `.design/writer-test/report2.txt` and `report3.txt`.
import 'package:booboard/src/features/writer/writer_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Real corrections (Qwen3.5 0.8B, v3) and a few clean ones from the other runs: all must pass.
  const accepted = <(String, String)>[
    (
      'i has went to the store yesterday and buyed some apple',
      'I have gone to the store yesterday and bought some apples.',
    ),
    (
      'she dont like coffee but she drink tea every morning',
      "She doesn't like coffee, but she drinks tea every morning.",
    ),
    ('their going to the park after school', "They're going to the park after school."),
    ('me and him was late for the meeting', 'me and him was late for the meeting.'),
    ('i seen that movie last week its really good', 'I saw that movie last week and it was really good.'),
    ('we was planning to go but it rained alot', 'We were planning to go but it rained a lot.'),
    ('the childrens are playing in the garden', 'The children are playing in the garden.'),
    ('he dont know nothing about it', "He doesn't know nothing about it."),
    ('i am agree with you on this point', 'I am agree with you on this point.'),
    ('please let me know if you have any question', 'Please let me know if you have any questions.'),
    ('she is more taller than her brother', 'She is more tall than her brother.'),
    ('I have went there many times before', 'I have gone there many times before.'),
    ('whos coming to the party tonight', 'Who is coming to the party tonight?'),
    ('i would of called you but my phone died', 'I would have called you but my phone died.'),
    ('the informations you gave me was very helpful', 'The information you gave me was very helpful.'),
    ('did you finished your homework', 'Did you finish your homework?'),
    ('its a beautifull day isnt it', "It's a beautiful day, isn't it?"),
    ('i look forward to meet you', 'I look forward to meeting you.'),
    ('recieve the package and let me know', 'Receive the package and let me know.'),
    ('thanks for you help yesterday', 'Thanks for your help yesterday.'),
    ('can you send me the file when your free', "Can you send me the file when you're free?"),
    // Other languages are fixed in their own language.
    ('yo quiero ir a la playa mañana pero esta lloviendo', 'Yo quiero ir a la playa mañana pero esta lloviendo.'),
    ('yo quiero ir a la playa mañana pero esta lloviendo', 'Yo quiero ir a la playa mañana, pero está lloviendo.'),
    ("je suis allé au magasin hier et j'ai acheter du pain", "je suis allé au magasin hier et j'ai acheté du pain."),
    (
      'ich habe gestern ein neues auto gekauft und es ist sehr schnell',
      'ich habe gestern ein neues auto gekauft und es ist sehr schnell.',
    ),
    (
      'ich habe gestern ein neues auto gekauft und es ist sehr schnell',
      'Ich habe gestern ein neues Auto gekauft, und es ist sehr schnell.',
    ),
    ('saya sudah makan tadi pagi tapi masih lapar', 'Saya sudah makan tadi pagi tapi masih lapar.'),
    // One word, and short ones.
    ('teh', 'the'),
    ('wierd', 'weird'),
    ('ok', 'Ok.'),
    ('see you at 5 tomorrow', 'See you at 5 tomorrow!'),
  ];

  for (final (input, output) in accepted) {
    test('accepts "$output"', () {
      final v = judgeFix(input, output);
      expect(v, isA<FixAccepted>(), reason: v is FixRejected ? 'rejected: ${v.reason.name}' : null);
      expect((v as FixAccepted).text, output);
    });
  }

  // Answers, translations and rewrites: all must be thrown away, with the rule that catches them.
  const rejected = <(String, String, FixRejection)>[
    // Answers instead of corrections (report3, report2).
    ('can you send me the file when your free', "I can't send files.", FixRejection.answer),
    (
      'can you send me the file when your free',
      'I am an AI assistant, not a person, so I cannot send you a file.',
      FixRejection.answer,
    ),
    ('can you send me the file when your free', "I don't have the ability to send files.", FixRejection.answer),
    ('can you send me the file when your free', "I can't send that file at this time.", FixRejection.answer),
    ('did you finished your homework', 'yes, I finished my homework', FixRejection.answer),
    ('did you finished your homework', "No, I haven't finished my homework.", FixRejection.answer),
    ('please let me know if you have any question', "I don't have any questions.", FixRejection.answer),
    ('thanks for you help yesterday', "I'm sorry, but I don't have any help from you yesterday.", FixRejection.answer),
    ("I'm going to the gym later.", "I'm sorry, but I can't change the meaning of your message.", FixRejection.answer),
    (
      'saya sudah makan tadi pagi tapi masih lapar',
      'I don\'t know what you mean by "pagi tapi masih lapar"',
      FixRejection.answer,
    ),
    ('i want go home', 'Sure, here you go.', FixRejection.answer),
    // Too much shorter or longer.
    ('i am agree with you on this point', 'I agree.', FixRejection.length),
    ('please let me know if you have any question', 'I have no question.', FixRejection.length),
    ('thanks for you help yesterday', "You're welcome!", FixRejection.length),
    (
      'i has went to the store yesterday and buyed some apple',
      'I went to the store yesterday and bought some apples. Then I went home and made a pie with them.',
      FixRejection.length,
    ),
    // Translated to English (report3, report2).
    (
      'yo quiero ir a la playa mañana pero esta lloviendo',
      "I want to go to the beach tomorrow but it's raining.",
      FixRejection.overlap,
    ),
    (
      'ich habe gestern ein neues auto gekauft und es ist sehr schnell',
      'I have bought a new car yesterday, and it is very fast.',
      FixRejection.overlap,
    ),
    (
      'saya sudah makan tadi pagi tapi masih lapar',
      "I've eaten a meal today, but I still feel a lot of pressure.",
      FixRejection.overlap,
    ),
    // Another script.
    ('привет как дела', 'Hello how are you', FixRejection.script),
    // Spanish with its accents taken off.
    (
      'yo quiero ir a la playa mañana pero está lloviendo también',
      'Yo quiero ir a la playa manana pero esta lloviendo tambien.',
      FixRejection.language,
    ),
    // Details that must stay.
    ('see u at 5pm', 'See you at six pm.', FixRejection.details),
    ('mail me at jo@example.com ok', 'Mail me at joe at example dot com, ok.', FixRejection.details),
    // Nothing.
    ('i has went home', '', FixRejection.empty),
    ('i has went home', '   ', FixRejection.empty),
  ];

  for (final (input, output, why) in rejected) {
    test('rejects "$output" (${why.name})', () {
      final v = judgeFix(input, output);
      expect(v, isA<FixRejected>());
      expect((v as FixRejected).reason, why);
    });
  }

  group('looks good', () {
    test('the same text', () {
      expect(judgeFix("I'm going to the gym later.", "I'm going to the gym later."), isA<FixUnchanged>());
      expect(judgeFix('lol ok see u there', 'lol ok see u there'), isA<FixUnchanged>());
    });

    test('the same text apart from spaces at the ends', () {
      expect(judgeFix('See you at 5 tomorrow!', '  See you at 5 tomorrow!  '), isA<FixUnchanged>());
      expect(judgeFix('See you at 5 tomorrow!  ', 'See you at 5 tomorrow!'), isA<FixUnchanged>());
    });

    test('a different capital letter is a fix, not "looks good"', () {
      expect(judgeFix('i will go', 'I will go'), isA<FixAccepted>());
    });
  });

  group('cleaning the output', () {
    test('<text> tags are taken off', () {
      expect(cleanFixOutput('<text>I went home.</text>', 'i went home'), 'I went home.');
      expect(cleanFixOutput('I went home.</text>', 'i went home'), 'I went home.');
      expect(cleanFixOutput('I went home.</te', 'i went home'), 'I went home.');
    });

    test('end-of-turn tokens and a second line are dropped', () {
      expect(cleanFixOutput('I went home.<|im_end|>', 'i went home'), 'I went home.');
      expect(cleanFixOutput('I went home.\nThis is the fixed text.', 'i went home'), 'I went home.');
    });

    test('quotes around the whole message are taken off, unless the typed text had them', () {
      expect(cleanFixOutput('"I went home."', 'i went home'), 'I went home.');
      expect(cleanFixOutput('“I went home.”', 'i went home'), 'I went home.');
      expect(cleanFixOutput('"I went home."', '"i went home"'), '"I went home."');
      expect(cleanFixOutput('"Go," he said, "now."', 'go he said now'), '"Go," he said, "now."');
    });

    test('a wrapped fix is judged without the wrapping', () {
      expect(judgeFix('the childrens are playing', '<text>The children are playing.</text>'), isA<FixAccepted>());
      expect(judgeFix('Sounds good', '"Sounds good"'), isA<FixUnchanged>());
    });
  });

  group('made-up endings are cut (seen on the emulator)', () {
    test('an unfinished sentence that only got an ending is "looks good"', () {
      expect(
        judgeFix('Can we move the meeting to', 'Can we move the meeting to the meeting room?'),
        isA<FixUnchanged>(),
      );
    });

    test('a real fix keeps its corrections and loses the added words', () {
      final v = judgeFix(
        'i has went to the store and buyed some',
        'I went to the store and bought some apples for pie.',
      );
      expect(v, isA<FixAccepted>());
      expect((v as FixAccepted).text, 'I went to the store and bought some');
    });

    test('the input\'s own closing mark is kept', () {
      expect(
        cutInventedEnding('whos coming tonight?', 'Who\'s coming tonight? I hope you are.'),
        'Who\'s coming tonight?',
      );
    });

    test('a fix that changes only the last word, or adds one word, is left alone', () {
      expect(
        cutInventedEnding(
          'i has went to the store and buyed some apple',
          'I went to the store and bought some apples.',
        ),
        isNull,
      );
      expect(cutInventedEnding('she is more taller than her', 'She is taller than her brother.'), isNull);
      final v = judgeFix(
        'i has went to the store yesterday and buyed some apple',
        'I have gone to the store yesterday and bought some apples.',
      );
      expect((v as FixAccepted).text, 'I have gone to the store yesterday and bought some apples.');
    });
  });

  test('keptShare counts a spelling fix as kept', () {
    expect(keptShare(['recieve', 'the', 'package'], ['receive', 'the', 'package']), 1);
    expect(keptShare(['hello', 'there'], ['goodbye', 'now']), 0);
    expect(keptShare(const [], ['a']), 1);
  });
}
