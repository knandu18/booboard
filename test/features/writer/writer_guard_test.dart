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

  group('other versions (loose)', () {
    const typed = 'i was wondering if you could maybe send me the file when you get a chance';

    test('a much shorter version passes (down to 0.4 times as long), the strict rules would drop it', () {
      const short = 'Could you send me the file soon?';
      expect(judgeFix(typed, short), isA<FixRejected>());
      expect(judgeFix(typed, short, loose: true), isA<FixAccepted>());
    });

    test('a clearer version with a few new words passes', () {
      final v = judgeFix('can u tell me were the station is', 'Could you tell me where the station is?', loose: true);
      expect((v as FixAccepted).text, 'Could you tell me where the station is?');
    });

    test('the typed sentence back is "unchanged", so it is not a version', () {
      expect(judgeFix(typed, typed, loose: true), isA<FixUnchanged>());
    });

    test('still too short or too little kept: dropped', () {
      expect(((judgeFix(typed, 'Send me the file.', loose: true)) as FixRejected).reason, FixRejection.length);
      expect(
        (judgeFix(
          'please call me back when you get this',
          'Dial my number soon, thanks.',
          loose: true,
        ) as FixRejected).reason,
        FixRejection.overlap,
      );
    });

    test('answers, other languages and lost details are dropped as before', () {
      expect(
        (judgeFix(typed, "I can't send files, sorry about that.", loose: true) as FixRejected).reason,
        FixRejection.answer,
      );
      expect(
        (judgeFix('call me at 5 tomorrow', 'Please call me tomorrow.', loose: true) as FixRejected).reason,
        FixRejection.details,
      );
    });

    test('a version that moves the words around and got shorter is not a made-up ending', () {
      const input = 'i has went to the store yesterday and buyed some apple';
      expect(judgeFix(input, 'I bought some apples at the store yesterday.', loose: true), isA<FixAccepted>());
    });

    test('a made-up ending drops the version (it is not cut, a rewrite moves words around)', () {
      const input = 'i has went to the store yesterday and buyed some apple';
      const out = 'I went to the store yesterday and bought some apples at the big mall.';
      expect(judgeFix(input, out), isA<FixAccepted>(), reason: 'the strict rules cut the ending');
      expect((judgeFix(input, out, loose: true) as FixRejected).reason, FixRejection.ending);
    });

    test('an apology or a "cant" the user typed may open a version, but not one the user did not type', () {
      const input = 'im sorry i cant come tonight';
      const out = "I'm sorry, but I can't make it tonight.";
      expect(judgeFix(input, out, loose: true), isA<FixAccepted>());
      expect(
        (judgeFix('send me the file', "Sorry, I can't send you the file.", loose: true) as FixRejected).reason,
        FixRejection.answer,
      );
    });
  });

  group('people and facts must stay (seen on the phone: "him" was dropped)', () {
    const typed = 'me and him was late for the meeting yesterday and the boss dont like it';

    FixRejection? why(String input, String out, {bool loose = true}) {
      final v = judgeFix(input, out, loose: loose);
      return v is FixRejected ? v.reason : null;
    }

    test('both versions that lost "him" are thrown away', () {
      expect(why(typed, "I was late for the meeting yesterday, and the boss doesn't like it."), FixRejection.lost);
      expect(why(typed, "I was late for yesterday's meeting, and the boss doesn't like it."), FixRejection.lost);
      expect(
        why(typed, "I was late for the meeting yesterday, and the boss doesn't like it.", loose: false),
        FixRejection.lost,
      );
    });

    test('versions that keep every person and fact pass', () {
      for (final out in [
        "He and I were late for the meeting yesterday, and the boss doesn't like it.",
        "He and I were late for yesterday's meeting, and the boss doesn't like it.",
        "He and I were late to yesterday's meeting and the boss is unhappy.",
        "He and I were late yesterday, and the boss isn't happy.",
      ]) {
        expect(why(typed, out), isNull, reason: out);
      }
    });

    test('the examples of the prompt pass', () {
      expect(why('me and him was late to class', 'He and I were late to class.'), isNull);
      expect(
        why(
          'me and my sister went to the shop and bought some milk and bread for mom',
          'My sister and I bought milk and bread for Mom at the shop.',
        ),
        isNull,
      );
      expect(
        why(
          'she told me that her brother and her was going to move to chicago in june',
          'She told me she and her brother are moving to Chicago in June.',
        ),
        isNull,
      );
    });

    test('he, she, they, "me", "my" and "your" must stay in some form', () {
      expect(why('she said he can come', 'She said they can come.'), FixRejection.lost);
      expect(why('she said he can come', 'She said he can come, too.'), isNull);
      expect(why('tell them that i will call', 'Tell everyone that I will call.'), FixRejection.lost);
      expect(why('they said their dog is sick', 'They said the dog is sick.'), isNull, reason: 'they is still there');
      expect(why('i love my dog so much', 'I love the dog so much.'), isNull, reason: 'I is still there');
      expect(why('thanks for your help with my car', 'Thanks for the help with my car.'), FixRejection.lost);
      expect(why('send me the file when your free', "Send me the file when you're free."), isNull);
      expect(why('whats he doing here', "What's he doing here?", loose: false), isNull);
      expect(why('im sure hes fine', "I'm sure he's fine."), isNull);
    });

    test('"I", "we" and "you" may go in a shorter version (I think, let you know)', () {
      expect(
        why(
          'I just wanted to let you know that the meeting is a little bit late today',
          'The meeting is a little late today.',
        ),
        isNull,
      );
      expect(
        why('I hope you are doing well and enjoying the sun', 'Hope you are doing well and enjoying the sun.'),
        isNull,
      );
      expect(
        why('we went to the beach and then we got some ice cream', 'Went to the beach and got some ice cream.'),
        isNull,
      );
    });

    test(
      'a name must stay (any case, a possessive does not matter), a name at the start of a sentence is not known',
      () {
        expect(
          why('tell Sarah the meeting is moved to room five', 'Tell her the meeting is moved to room five.'),
          FixRejection.lost,
        );
        expect(why('i saw John at the store with Mary', 'I saw John at the store.'), FixRejection.lost);
        expect(why('i saw John at the store with Mary', 'I saw john at the store with mary.'), isNull);
        expect(why('i met Alex and Johns brother at the gym', "I met Alex and John's brother at the gym."), isNull);
        expect(why('we are going to Paris with Tom next month', 'We are going to Paris with Tom next month.'), isNull);
        expect(
          why('we are going to Paris with Tom next month', 'We are going to France with Tom next month.'),
          FixRejection.lost,
        );
        expect(
          why('my sister called and I told Mom the news', 'My sister called and I told her the news.'),
          FixRejection.lost,
        );
      },
    );

    test('a name written better is still there, Title Case and shouting are not names', () {
      expect(
        why('i talked to Jonathon about the plan yesterday', 'I talked to Jonathan about the plan yesterday.'),
        isNull,
      );
      expect(why('Please Call Me Back When You Get This', 'Please call me back when you see this.'), isNull);
      expect(why('please call me back when you get this OK', 'Please call me back when you get this.'), isNull);
    });

    test('days and times must stay, slang spellings are written out', () {
      expect(
        why('lets meet on monday at the cafe near the park', 'Let us meet at the cafe near the park.'),
        FixRejection.lost,
      );
      expect(
        why('lets meet on monday at the cafe near the park', 'Lets meet on Monday at the cafe near the park.'),
        isNull,
      );
      expect(
        why('im free tmrw morning for the call with the team', "I'm free tomorrow morning for the call with the team."),
        isNull,
      );
      expect(
        why('im free tmrw morning for the call with the team', "I'm free for the call with the team tomorrow."),
        FixRejection.lost,
      );
      expect(
        why('im free tmrw morning for the call with the team', "I'm free for the call with the team in the morning."),
        FixRejection.lost,
      );
      expect(why('whos coming to the party tonight', "Who's coming to the party this evening?", loose: false), isNull);
      expect(
        why('the meeting was moved to friday', 'The meeting was moved to the next day, I think.'),
        FixRejection.lost,
      );
      expect(why('i was late today and yesterday too', 'I was late today.'), FixRejection.lost);
    });

    test('words that only look like facts are fine: capitals at the start, "I", the plain fix', () {
      expect(why('Yesterday i went home and I slept', 'I went home yesterday and slept.'), isNull);
      expect(
        judgeFix('me and him was late for the meeting', 'He and I were late for the meeting.'),
        isA<FixAccepted>(),
      );
    });
  });

  test('keptShare counts a spelling fix as kept', () {
    expect(keptShare(['recieve', 'the', 'package'], ['receive', 'the', 'package']), 1);
    expect(keptShare(['hello', 'there'], ['goodbye', 'now']), 0);
    expect(keptShare(const [], ['a']), 1);
  });
}
