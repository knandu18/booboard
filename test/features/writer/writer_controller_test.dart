// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: the state machine (no pack, empty, working, result, looks good, error), the requests it makes, the
// guards on the answers, the style cards (the other versions, made one after another right after the fix, in a fixed
// order), the tuned pack's short prompts, and Replace / version edits, against a mocked host and an
// in-memory field.
import 'dart:async';
import 'dart:math' show min;

import 'package:booboard/src/bridge/messages.g.dart';
import 'package:booboard/src/features/writer/writer_controller.dart';
import 'package:booboard/src/features/writer/writer_prompts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../keyboard/support/app_harness.dart' show MockImeHost;
import '../../support/fake_editor.dart';

WriterInfoMessage _info({
  WriterAvailability availability = WriterAvailability.ready,
  String template = 'chatml_nothink',
  String bos = '',
}) => WriterInfoMessage(availability: availability, template: template, bos: bos, modelName: 'Qwen3.5 0.8B');

WriterResultMessage _ok(String text) => WriterResultMessage(status: 'ok', text: text, millis: 400);

WriterResultMessage _status(String status, [String text = '']) =>
    WriterResultMessage(status: status, text: text, millis: 10);

Future<void> _settle() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

bool _isRewrite(WriterRequestMessage r) =>
    r.prompt.contains('<style>') || r.prompt.contains('Rewrite this message. Style:');
bool _isFix(WriterRequestMessage r) => !_isRewrite(r) && r.prompt.contains('Correct this message:');
bool _isFinish(WriterRequestMessage r) => !_isRewrite(r) && !_isFix(r); // finish ideas are gone: none expected

const String _typed = 'i has went to the store yesterday and buyed some apple';
const String _fixedText = 'I went to the store yesterday and bought some apples.';
const String _clearer = 'I went to the store yesterday and bought a few apples.';
const String _shorter = 'I bought some apples at the store yesterday.';

void main() {
  setUpAll(() {
    registerFallbackValue(
      WriterRequestMessage(cachePrefix: '', prompt: '', maxTokens: 1, temperature: 0, seed: 0, stopAtNewline: true),
    );
  });

  late MockImeHost host;
  late FakeEditor editor;
  late List<WriterRequestMessage> requests;
  late int inFlight;
  late int maxInFlight;
  late bool closed;
  late List<WriterReplacement> replaced;
  late List<String> events;

  /// Answers fix requests with [fix] and the style requests with [versions] (one entry per call, in the order
  /// asked; nothing left means an empty answer).
  void answers({
    Object fix = 'I went to the store yesterday and bought some apples.',
    List<Object> versions = const [],
  }) {
    var fixCalls = 0;
    var versionCalls = 0;

    when(() => host.writerGenerate(any())).thenAnswer((inv) async {
      final r = inv.positionalArguments.single as WriterRequestMessage;
      requests.add(r);
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      await Future<void>.delayed(Duration.zero);
      inFlight--;
      Object spec;
      if (_isFix(r)) {
        spec = fix is List<Object> ? fix[min(fixCalls, fix.length - 1)] : fix;
        fixCalls++;
      } else if (_isRewrite(r)) {
        spec = versionCalls < versions.length ? versions[versionCalls] : '';
        versionCalls++;
      } else {
        spec = '';
      }
      return spec is WriterResultMessage ? spec : _ok(spec as String);
    });
  }

  WriterController make({
    WriterInfoMessage? info,
    String text = 'i has went to the store yesterday and buyed some apple',
    int? cursor,
    bool blocked = false,
    Duration timeout = const Duration(seconds: 120),
  }) {
    editor = FakeEditor(text: text, cursor: cursor);
    return WriterController(
      host: host,
      editor: editor,
      info: info ?? _info(),
      fieldBlocked: () => blocked,
      prepareEdit: () => events.add('prepare'),
      afterEdit: () => events.add('after'),
      onReplaced: replaced.add,
      onClose: () => closed = true,
      timeout: timeout,
    );
  }

  late WriterController c;

  setUp(() {
    host = MockImeHost();
    requests = [];
    inFlight = 0;
    maxInFlight = 0;
    closed = false;
    replaced = [];
    events = [];
    when(() => host.writerStop()).thenAnswer((_) async {});
    when(() => host.writerRelease()).thenAnswer((_) async {});
  });

  tearDown(() => c.dispose());

  group('states', () {
    test('no pack: the no-pack view, and nothing is asked of the model', () async {
      answers();
      c = make(
        info: _info(availability: WriterAvailability.noPack, template: ''),
      );
      await c.start();
      expect(c.view, WriterView.noPack);
      expect(requests, isEmpty);
    });

    test('a build without the engine, or a pack with an unknown format, is unavailable', () async {
      answers();
      c = make(info: _info(availability: WriterAvailability.notBuilt));
      await c.start();
      expect((c.view, c.errorCode, c.canRetry), (WriterView.error, 'unsupported', false));
      c.dispose();
      c = make(info: _info(template: 'llama3'));
      await c.start();
      expect((c.view, c.errorCode), (WriterView.error, 'unsupported'));
      expect(requests, isEmpty);
    });

    test('an empty field: the nudge, and nothing is asked of the model', () async {
      answers();
      c = make(text: '');
      await c.start();
      expect(c.view, WriterView.empty);
      c.dispose();
      c = make(text: '   ');
      await c.start();
      expect(c.view, WriterView.empty);
      expect(requests, isEmpty);
    });

    test('a password field is never read: the strip closes', () async {
      answers();
      c = make(blocked: true);
      await c.start();
      expect(closed, isTrue);
      expect(requests, isEmpty);
      expect(editor.log, isEmpty);
      expect(events, isEmpty);
    });

    test('a sentence that is too long is not sent', () async {
      answers();
      c = make(text: 'word ' * 120);
      await c.start();
      expect((c.view, c.errorCode), (WriterView.error, 'too_long'));
      expect(requests, isEmpty);
    });
  });

  group('the fix', () {
    test('working first, then the fixed sentence with its highlights', () async {
      answers();
      c = make();
      final seen = <WriterView>[];
      c.addListener(() => seen.add(c.view));
      await c.start();
      await _settle();
      expect(seen.first, WriterView.working);
      expect(c.view, WriterView.result);
      expect(c.original, 'i has went to the store yesterday and buyed some apple');
      expect(c.fixed, 'I went to the store yesterday and bought some apples.');
      expect(c.diff.map((s) => s.kind.name).toSet(), {'kept', 'added', 'removed'});
    });

    test('the request is the v3 prompt: cache prefix, greedy, stops at a new line', () async {
      answers();
      c = make(info: _info(bos: '<s>'));
      await c.start();
      final r = requests.first;
      final expected = WriterPrompts.fix(
        template: 'chatml_nothink',
        bos: '<s>',
        text: 'i has went to the store yesterday and buyed some apple',
      )!;
      expect(r.cachePrefix, expected.cachePrefix);
      expect(r.prompt, expected.prompt);
      expect(r.temperature, 0);
      expect(r.stopAtNewline, isTrue);
      expect(r.maxTokens, inInclusiveRange(48, 400));
    });

    test('the text is read after composing ends, and the field is not changed', () async {
      answers();
      c = make();
      await c.start();
      expect(events.first, 'prepare');
      expect(editor.text, 'i has went to the store yesterday and buyed some apple');
      expect(editor.log.where((l) => l.startsWith('commit') || l.startsWith('delete')), isEmpty);
    });

    test('only the sentence around the cursor is sent', () async {
      answers();
      c = make(text: 'Hello there. i has went to the store. Bye now.', cursor: 25);
      await c.start();
      expect(requests.first.prompt, contains('<text>i has went to the store.</text>'));
      expect(requests.first.prompt, isNot(contains('Hello there')));
      expect(c.original, 'i has went to the store.');
    });

    test('the same text back means "Looks good"', () async {
      answers(fix: 'I will see you tomorrow.');
      c = make(text: 'I will see you tomorrow.');
      await c.start();
      await _settle();
      expect(c.view, WriterView.looksGood);
      expect(c.fixed, 'I will see you tomorrow.');
    });

    test('an answer instead of a correction is tried again with some randomness, then used if it is good', () async {
      answers(fix: ["I can't send files.", "Can you send me the file when you're free?"]);
      c = make(text: 'can you send me the file when your free');
      await c.start();
      expect(c.view, WriterView.result);
      expect(c.fixed, "Can you send me the file when you're free?");
      expect(requests.where(_isFix).map((r) => r.temperature), [0, 0.5]);
      expect(requests.where(_isFix).map((r) => r.seed).toSet().length, 2);
    });

    test('two bad answers: "couldn\'t check this one", and nothing else is asked for', () async {
      answers(fix: "I can't send files.");
      c = make(text: 'can you send me the file when your free');
      await c.start();
      expect((c.view, c.errorCode, c.canRetry), (WriterView.error, 'failed', true));
      expect(requests, hasLength(kFixAttempts));
      expect(requests.every(_isFix), isTrue, reason: 'no versions for a failed fix');
    });

    test('a translation is thrown away', () async {
      answers(fix: "I want to go to the beach tomorrow but it's raining.");
      c = make(text: 'yo quiero ir a la playa mañana pero esta lloviendo');
      await c.start();
      expect((c.view, c.errorCode), (WriterView.error, 'failed'));
    });

    test('<text> tags and quotes around the answer are taken off', () async {
      answers(fix: '<text>The children are playing in the garden.</text>');
      c = make(text: 'the childrens are playing in the garden');
      await c.start();
      expect(c.view, WriterView.result);
      expect(c.fixed, 'The children are playing in the garden.');
    });
  });

  group('statuses', () {
    for (final (status, code) in [
      ('busy', 'busy'),
      ('failed', 'failed'),
      ('load_failed', 'load_failed'),
      ('unsupported', 'unsupported'),
    ]) {
      test('$status gives the error "$code"', () async {
        answers(fix: _status(status));
        c = make();
        await c.start();
        expect((c.view, c.errorCode), (WriterView.error, code));
        expect(requests, hasLength(1), reason: 'no second try for a failure');
        expect(writerErrorText(code), isNotEmpty);
      });
    }

    test('no_pack from the host shows the no-pack view', () async {
      answers(fix: _status('no_pack'));
      c = make();
      await c.start();
      expect(c.view, WriterView.noPack);
    });

    test('a failed call (the platform threw) is an error, not a crash', () async {
      when(() => host.writerGenerate(any())).thenThrow(StateError('gone'));
      c = make();
      await c.start();
      expect((c.view, c.errorCode), (WriterView.error, 'failed'));
    });

    test('a request that takes too long fails and is stopped', () async {
      when(() => host.writerGenerate(any())).thenAnswer((_) => Completer<WriterResultMessage>().future);
      c = make(timeout: const Duration(milliseconds: 20));
      await c.start();
      expect((c.view, c.errorCode), (WriterView.error, 'failed'));
      verify(() => host.writerStop()).called(1);
    });

    test('Try again reads the text again and asks with some randomness', () async {
      answers(fix: [_status('failed'), 'I went to the store yesterday and bought some apples.']);
      c = make();
      await c.start();
      expect(c.view, WriterView.error);
      await c.retry();
      expect(c.view, WriterView.result);
      final fixes = requests.where(_isFix).toList();
      expect(fixes.first.temperature, 0);
      expect(fixes.last.temperature, 0.5);
    });
  });

  group('no finish ideas', () {
    test('after the fix and all the styles, no further request is made', () async {
      answers(versions: const ['a a.', 'b b.', 'c c.', 'd d.', 'e e.']);
      c = make(info: _info(template: 'chatml_tuned'));
      await c.start();
      await _settle();
      expect(c.view, WriterView.result);
      expect(requests, hasLength(1 + c.styles.length));
      expect(requests.where(_isFix), hasLength(1));
      expect(requests.where(_isFinish), isEmpty);
    });

    test('only one request runs at a time', () async {
      answers(versions: const ['a a.', 'b b.', 'c c c.']);
      c = make();
      await c.start();
      await _settle();
      expect(maxInFlight, 1);
    });
  });

  group('style cards', () {
    List<(WriterAltKind, String)> cards() => [for (final a in c.alternatives) (a.kind, a.text)];
    Map<WriterStyle, WriterStyleState> states() => {for (final st in c.styles) st: c.styleState(st)};

    /// What a request is for, by name: 'fix', 'finish', or the name of the style it asks for.
    String kindOf(WriterRequestMessage r) => _isFix(r)
        ? 'fix'
        : _isRewrite(r)
        ? WriterStyle.values
              .firstWhere((s) => r.prompt.contains('Style: ${s.name}') || r.prompt.contains('<style>${s.name}</style>'))
              .name
        : 'finish';

    /// Holds every style request until the matching completer in the returned list is completed (the fix is answered at once).
    List<Completer<WriterResultMessage>> holdStyles() {
      final held = [for (var i = 0; i < 5; i++) Completer<WriterResultMessage>()];
      var rewrites = 0;
      when(() => host.writerGenerate(any())).thenAnswer((inv) {
        final r = inv.positionalArguments.single as WriterRequestMessage;
        requests.add(r);
        if (_isFix(r)) return Future.value(_ok(_fixedText));
        if (_isRewrite(r)) return held[rewrites++].future;
        return Future.value(_ok('for the pie.'));
      });
      return held;
    }

    test(
      'nothing waits for a tap: right after the fix the styles are asked, one after another, in a fixed order',
      () async {
        answers(
          versions: const [
            'Yesterday I went to the store and purchased some apples.',
            'I went to the store yesterday and got some lovely apples.',
            'I went to the store yesterday and got some apples, yay!',
            _clearer,
            _shorter,
          ],
        );
        c = make(info: _info(template: 'chatml_tuned'));
        await c.start();
        await _settle();
        expect(requests.map(kindOf), ['fix', 'professional', 'friendly', 'playful', 'clearer', 'shorter']);
        expect(maxInFlight, 1);
        expect(c.styles, WriterStyle.values);
        expect(c.alternatives.map((a) => a.kind), [
          WriterAltKind.fix,
          WriterAltKind.professional,
          WriterAltKind.friendly,
          WriterAltKind.playful,
          WriterAltKind.clearer,
          WriterAltKind.shorter,
        ]);
        expect(states().values.toSet(), {WriterStyleState.done});
        // The fix card keeps its word diff; the others have none.
        expect(c.alternatives.first.diff, c.diff);
        expect(c.alternatives.first.diff, isNotEmpty);
        expect(c.alternatives.skip(1).expand((a) => a.diff), isEmpty);
      },
    );

    test(
      'a pack for a general model writes two styles: Clearer, then Shorter; each request is one greedy try',
      () async {
        answers(versions: const [_clearer, _shorter]);
        c = make(info: _info(bos: '<s>'));
        expect(c.stylesQueued, isFalse, reason: 'not before the fix');
        await c.start();
        await _settle();
        expect(c.styles, [WriterStyle.clearer, WriterStyle.shorter]);
        expect(cards(), [
          (WriterAltKind.fix, _fixedText),
          (WriterAltKind.clearer, _clearer),
          (WriterAltKind.shorter, _shorter),
        ]);
        final clearer = WriterPrompts.rewrite(
          template: 'chatml_nothink',
          bos: '<s>',
          text: _typed,
          style: WriterStyle.clearer,
        )!;
        final shorter = WriterPrompts.rewrite(
          template: 'chatml_nothink',
          bos: '<s>',
          text: _typed,
          style: WriterStyle.shorter,
        )!;
        final rewrites = requests.where(_isRewrite).toList();
        expect(rewrites.map((r) => r.prompt), [clearer.prompt, shorter.prompt]);
        expect(rewrites.map((r) => r.cachePrefix).toSet(), {clearer.cachePrefix}, reason: 'one prefix for both');
        expect(rewrites.map((r) => (r.temperature, r.stopAtNewline)), [(0, true), (0, true)]);
        expect(rewrites.map((r) => r.seed).toSet().length, 2);
        for (final r in rewrites) {
          expect(r.maxTokens, inInclusiveRange(48, 400));
        }
        // A card that shows asks nothing more.
        await c.askStyle(WriterStyle.clearer);
        expect(requests.where(_isRewrite), hasLength(2));
      },
    );

    test('a tuned pack: short prompts with no cache prefix, for the fix and for all five styles', () async {
      answers(versions: const ['I went to the store yesterday and got some apples, yay!']);
      c = make(
        info: _info(template: 'chatml_tuned', bos: '<s>'),
      );
      await c.start();
      await _settle();
      final fix = requests.firstWhere(_isFix);
      expect(fix.cachePrefix, isEmpty);
      expect(fix.prompt, WriterPrompts.fix(template: 'chatml_tuned', bos: '<s>', text: _typed)!.prompt);
      expect(fix.prompt, startsWith('<s><|im_start|>user\nCorrect this message:\n<text>$_typed</text>'));
      final playful = requests.singleWhere((r) => kindOf(r) == 'playful');
      expect(playful.cachePrefix, isEmpty);
      expect(playful.prompt, contains('Rewrite this message. Style: playful\n<text>$_typed</text>'));
      expect(requests.where(_isRewrite), hasLength(5));
    });

    test('a style the pack cannot write is never asked', () async {
      answers(versions: const [_clearer]);
      c = make();
      await c.start();
      await _settle();
      requests.clear();
      await c.askStyle(WriterStyle.playful);
      expect(requests, isEmpty);
      expect(c.styleState(WriterStyle.playful), WriterStyleState.idle);
      expect(c.styleText(WriterStyle.playful), isNull);
    });

    test(
      'a card that is not ready is a placeholder in its place; the cards fill in as they arrive, in order',
      () async {
        final held = holdStyles();
        c = make();
        unawaited(c.start());
        await _settle();
        // The fix shows, the first style is being made, the second waits its turn.
        expect(c.view, WriterView.result);
        expect(c.stylesQueued, isTrue);
        expect(states(), {WriterStyle.clearer: WriterStyleState.working, WriterStyle.shorter: WriterStyleState.idle});
        expect(cards(), [(WriterAltKind.fix, _fixedText)]);
        expect(requests.where(_isRewrite), hasLength(1), reason: 'one at a time');
        held[0].complete(_ok(_clearer));
        await _settle();
        expect(states(), {WriterStyle.clearer: WriterStyleState.done, WriterStyle.shorter: WriterStyleState.working});
        expect(cards(), [(WriterAltKind.fix, _fixedText), (WriterAltKind.clearer, _clearer)]);
        held[1].complete(_ok(_shorter));
        await _settle();
        expect(states().values.toSet(), {WriterStyleState.done});
        expect(cards().map((e) => e.$1), [WriterAltKind.fix, WriterAltKind.clearer, WriterAltKind.shorter]);
      },
    );

    test('a card that is tried again later takes its own place, not the end', () async {
      answers(versions: [_status('failed'), _shorter, _clearer]);
      c = make();
      await c.start();
      await _settle();
      expect(states(), {WriterStyle.clearer: WriterStyleState.none, WriterStyle.shorter: WriterStyleState.done});
      expect(cards(), [(WriterAltKind.fix, _fixedText), (WriterAltKind.shorter, _shorter)]);
      await c.askStyle(WriterStyle.clearer);
      expect(cards(), [
        (WriterAltKind.fix, _fixedText),
        (WriterAltKind.clearer, _clearer),
        (WriterAltKind.shorter, _shorter),
      ]);
    });

    test('a version that reads like the fix, or like the typed sentence, is still a card', () async {
      answers(
        fix: _fixedText,
        versions: const [
          // The fix again, only in lower case and without the full stop.
          'i went to the store yesterday and bought some apples',
          _typed,
        ],
      );
      c = make();
      await c.start();
      await _settle();
      expect(states().values.toSet(), {WriterStyleState.done});
      expect(cards(), [
        (WriterAltKind.fix, _fixedText),
        (WriterAltKind.clearer, 'i went to the store yesterday and bought some apples'),
        (WriterAltKind.shorter, _typed),
      ]);
      c.dispose();
      answers(versions: const [_fixedText, _fixedText]);
      c = make();
      await c.start();
      await _settle();
      expect(cards(), [
        (WriterAltKind.fix, _fixedText),
        (WriterAltKind.clearer, _fixedText),
        (WriterAltKind.shorter, _fixedText),
      ]);
    });

    test('the guards apply: an answer, a made-up ending and a translation never become cards', () async {
      answers(
        versions: const [
          'Sure! Here is your message.',
          'I went to the store yesterday and bought some apples at the big mall.',
          "Je suis allé au magasin hier et j'ai acheté des pommes.",
          '',
          '   ',
        ],
      );
      c = make(info: _info(template: 'chatml_tuned'));
      await c.start();
      await _settle();
      expect(cards(), [(WriterAltKind.fix, _fixedText)]);
      expect(states().values.toSet(), {WriterStyleState.none});
      expect(c.view, WriterView.result, reason: 'no error: only the cards say so');
    });

    test('an apology the user typed may stay in a style version (loose guards)', () async {
      answers(fix: "I'm sorry, I can't come tonight.", versions: const ["I'm sorry, but I can't make it tonight."]);
      c = make(
        text: 'im sorry i cant come tonight',
        info: _info(template: 'chatml_tuned'),
      );
      await c.start();
      await _settle();
      expect(c.styleText(WriterStyle.professional), "I'm sorry, but I can't make it tonight.");
    });

    test('a shorter version may be much shorter than the typed sentence', () async {
      const long = 'i was wondering if you could maybe send me the file when you get a chance';
      answers(
        fix: 'I was wondering if you could maybe send me the file when you get a chance.',
        versions: const ['', 'Could you send me the file when you can?'],
      );
      c = make(text: long);
      await c.start();
      await _settle();
      expect(c.alternatives.map((a) => a.kind), [WriterAltKind.fix, WriterAltKind.shorter]);
    });

    test('a failing request: its card says so, with no error, and the next style is still made', () async {
      answers(versions: [_status('failed'), _shorter]);
      c = make();
      await c.start();
      await _settle();
      expect(c.view, WriterView.result);
      expect(states(), {WriterStyle.clearer: WriterStyleState.none, WriterStyle.shorter: WriterStyleState.done});
      expect(cards(), [(WriterAltKind.fix, _fixedText), (WriterAltKind.shorter, _shorter)]);
    });

    test('a tap on a card with no good version tries again with some randomness', () async {
      answers(versions: [_status('failed'), _shorter, _clearer]);
      c = make();
      await c.start();
      await _settle();
      expect(c.styleState(WriterStyle.clearer), WriterStyleState.none);
      await c.askStyle(WriterStyle.clearer);
      expect(c.styleState(WriterStyle.clearer), WriterStyleState.done);
      final tries = requests.where((r) => _isRewrite(r) && r.prompt.contains('clearer')).toList();
      expect(tries.map((r) => r.temperature), [0, 0.5]);
      expect(tries.first.seed, isNot(tries.last.seed));
      // Another miss stays a card to tap again.
      c.dispose();
      answers(versions: [_status('failed'), _shorter, _status('failed')]);
      c = make();
      await c.start();
      await _settle();
      await c.askStyle(WriterStyle.clearer);
      expect(c.styleState(WriterStyle.clearer), WriterStyleState.none);
    });

    test('"Looks good" gets the cards too; the typed sentence is not a version', () async {
      answers(fix: 'I will see you tomorrow.', versions: const ['I will see you tomorrow', 'See you tomorrow.']);
      c = make(text: 'I will see you tomorrow.');
      await c.start();
      await _settle();
      expect(c.view, WriterView.looksGood);
      expect(c.stylesReady, isTrue);
      expect(cards().map((e) => e.$1), [WriterAltKind.clearer, WriterAltKind.shorter]);
      expect(cards().last.$2, 'See you tomorrow.');
    });

    test('before the fix is done, nothing is asked for the styles', () async {
      final fix = Completer<WriterResultMessage>();
      when(() => host.writerGenerate(any())).thenAnswer((inv) {
        final r = inv.positionalArguments.single as WriterRequestMessage;
        requests.add(r);
        return _isFix(r) ? fix.future : Future.value(_ok(''));
      });
      c = make();
      final started = c.start();
      await _settle();
      expect(c.view, WriterView.working);
      expect(c.stylesQueued, isFalse);
      await c.askStyle(WriterStyle.clearer);
      expect(requests.where(_isRewrite), isEmpty);
      expect(c.styleState(WriterStyle.clearer), WriterStyleState.idle);
      fix.complete(_ok(_fixedText));
      await started;
    });

    test('no styles are asked when the fix failed', () async {
      answers(fix: _status('failed'));
      c = make();
      await c.start();
      await _settle();
      expect(c.view, WriterView.error);
      expect(requests.where(_isRewrite), isEmpty);
      expect(c.stylesQueued, isFalse);
    });

    test('Try again starts over: the cards go, and the styles are asked again with some randomness', () async {
      answers(versions: const [_clearer, _shorter, _clearer, _shorter]);
      c = make();
      await c.start();
      await _settle();
      expect(cards(), hasLength(3));
      requests.clear();
      final again = c.retry();
      expect(cards(), isEmpty);
      expect(states().values.toSet(), {WriterStyleState.idle});
      await again;
      await _settle();
      expect(cards(), hasLength(3));
      expect(requests.where(_isRewrite).map((r) => r.temperature), [0.5, 0.5]);
    });

    test('a tap on a card with no good version waits for the card being made: one request at a time', () async {
      answers(versions: [_status('failed'), _shorter, _clearer]);
      c = make();
      final started = c.start();
      while (c.view != WriterView.result || c.styleState(WriterStyle.shorter) != WriterStyleState.done) {
        await Future<void>.delayed(Duration.zero);
      }
      final asked = c.askStyle(WriterStyle.clearer);
      await started;
      await asked;
      await _settle();
      expect(maxInFlight, 1);
      expect(cards().map((e) => e.$1), [WriterAltKind.fix, WriterAltKind.clearer, WriterAltKind.shorter]);
    });

    test(
      'stop ends the queue: a working card goes back to waiting, nothing more is asked, a late answer adds nothing',
      () async {
        final held = holdStyles();
        c = make();
        unawaited(c.start());
        await _settle();
        expect(c.styleState(WriterStyle.clearer), WriterStyleState.working);
        c.stop();
        expect(c.stylesQueued, isFalse);
        expect(c.styleState(WriterStyle.clearer), WriterStyleState.idle);
        held[0].complete(_ok(_clearer));
        await _settle();
        expect(cards(), [(WriterAltKind.fix, _fixedText)]);
        expect(requests.where(_isRewrite), hasLength(1), reason: 'the second style was never asked');
        verify(() => host.writerStop()).called(1);
      },
    );

    test('the closing of the panel stops the queue and releases the model, whatever a card is doing', () async {
      final held = holdStyles();
      c = make();
      unawaited(c.start());
      await _settle();
      expect(requests.where(_isRewrite), hasLength(1));
      c.dispose();
      await _settle();
      verify(() => host.writerRelease()).called(1);
      held[0].complete(_ok(_clearer));
      await _settle();
      expect(requests.where(_isRewrite), hasLength(1), reason: 'closed: the second style is not asked');
      expect(c.alternatives, hasLength(1));
    });

    test('a tapped card stops the queue: the styles that have not started are not asked', () async {
      final held = holdStyles();
      c = make(text: 'Hello there. $_typed');
      unawaited(c.start());
      await _settle();
      expect(c.stylesQueued, isTrue);
      await c.pick(c.alternatives.single);
      expect(editor.text, 'Hello there. $_fixedText');
      expect(c.stylesQueued, isFalse);
      held[0].complete(_ok(_clearer));
      await _settle();
      expect(requests.where(_isRewrite), hasLength(1), reason: 'the second style is not asked after the tap');
    });

    test(
      'when the text changed (the user kept typing), a tapped card stops the queue and nothing is replaced',
      () async {
        final held = holdStyles();
        c = make();
        unawaited(c.start());
        await _settle();
        await editor.commitText(' really');
        await c.pick(c.alternatives.single);
        expect((c.view, c.errorCode), (WriterView.error, 'changed'));
        expect(c.stylesQueued, isFalse);
        held[0].complete(_ok(_clearer));
        await _settle();
        expect(requests.where(_isRewrite), hasLength(1));
        expect(editor.text, '$_typed really');
      },
    );
  });

  group('stop and close', () {
    test('stop asks the host to stop, and a late answer changes nothing', () async {
      final late = Completer<WriterResultMessage>();
      when(() => host.writerGenerate(any())).thenAnswer((_) => late.future);
      c = make();
      final started = c.start();
      await _settle();
      expect(c.view, WriterView.working);
      c.stop();
      verify(() => host.writerStop()).called(1);
      late.complete(_ok('I went to the store yesterday and bought some apples.'));
      await started;
      await _settle();
      expect(c.view, WriterView.working);
      expect(requests, isEmpty);
    });

    test('dispose stops the request and releases the model, once', () async {
      final late = Completer<WriterResultMessage>();
      when(() => host.writerGenerate(any())).thenAnswer((_) => late.future);
      c = make();
      unawaited(c.start());
      await _settle();
      c.dispose();
      c.dispose();
      await _settle();
      verify(() => host.writerStop()).called(1);
      verify(() => host.writerRelease()).called(1);
      late.complete(_ok('x'));
    });

    test('nothing to release when the model was never asked', () async {
      answers();
      c = make(text: '');
      await c.start();
      c.dispose();
      await _settle();
      verifyNever(() => host.writerStop());
      verifyNever(() => host.writerRelease());
    });
  });

  group('Replace', () {
    test('puts the fixed sentence in place of the typed one and tells the caller how to undo it', () async {
      answers();
      c = make(text: 'Hello there. i has went to the store yesterday and buyed some apple');
      await c.start();
      await c.replace();
      expect(editor.text, 'Hello there. I went to the store yesterday and bought some apples.');
      expect(editor.selectionStart, editor.text.length);
      expect(replaced, hasLength(1));
      expect(replaced.single.committed, 'I went to the store yesterday and bought some apples.');
      expect(replaced.single.restored, 'i has went to the store yesterday and buyed some apple');
      expect(closed, isTrue);
      expect(events, containsAllInOrder(['prepare', 'prepare', 'after']));
    });

    test('works with the cursor in the middle of the sentence, and keeps what follows', () async {
      answers();
      c = make(text: 'i has went to the store yesterday and buyed some apple. Bye.', cursor: 12);
      await c.start();
      await c.replace();
      expect(editor.text, 'I went to the store yesterday and bought some apples. Bye.');
    });

    test('keeps the spaces after the sentence when the cursor stands in them', () async {
      answers();
      c = make(text: 'i has went to the store yesterday and buyed some apple.  ');
      await c.start();
      await c.replace();
      expect(editor.text, 'I went to the store yesterday and bought some apples.  ');
      expect(replaced.single.committed, endsWith('apples.  '));
    });

    test('is one batch edit', () async {
      answers();
      c = make();
      await c.start();
      await c.replace();
      final log = editor.log.where((l) => !l.startsWith('finishComposing')).toList();
      expect(log.first, startsWith('delete('));
      expect(log.last, startsWith('commit('));
    });

    test('if the text changed since the check, nothing is replaced', () async {
      answers();
      c = make();
      await c.start();
      await editor.commitText(' really');
      await c.replace();
      expect(editor.text, 'i has went to the store yesterday and buyed some apple really');
      expect((c.view, c.errorCode), (WriterView.error, 'changed'));
      expect(replaced, isEmpty);
      expect(closed, isFalse);
    });

    test('does nothing when there is no fix to apply', () async {
      answers(fix: 'I will see you tomorrow.');
      c = make(text: 'I will see you tomorrow.');
      await c.start();
      await c.replace();
      expect(replaced, isEmpty);
      expect(closed, isFalse);
    });
  });

  group('tapping a version', () {
    test('puts that version in place of the typed sentence, and tells the caller how to undo it', () async {
      answers(versions: const [_clearer, _shorter]);
      c = make(text: 'Hello there. $_typed');
      await c.start();
      await _settle();
      expect(c.alternatives[2].kind, WriterAltKind.shorter);
      await c.pick(c.alternatives[2]);
      expect(editor.text, 'Hello there. $_shorter');
      expect(editor.selectionStart, editor.text.length);
      expect(replaced.single.committed, _shorter);
      expect(replaced.single.restored, _typed);
      expect(closed, isTrue);
      expect(events, containsAllInOrder(['prepare', 'prepare', 'after']));
    });

    test('the fix card does what Replace did', () async {
      answers();
      c = make();
      await c.start();
      await _settle();
      await c.pick(c.alternatives.first);
      expect(editor.text, _fixedText);
      expect(replaced.single.committed, _fixedText);
    });

    test('works while a style version is still being made', () async {
      final late = Completer<WriterResultMessage>();
      when(() => host.writerGenerate(any())).thenAnswer((inv) {
        final r = inv.positionalArguments.single as WriterRequestMessage;
        if (_isFix(r)) return Future.value(_ok(_fixedText));
        if (_isRewrite(r)) return late.future;
        return Future.value(_ok(''));
      });
      c = make();
      unawaited(c.start());
      await _settle();
      expect(c.styleState(WriterStyle.clearer), WriterStyleState.working);
      await c.pick(c.alternatives.single);
      expect(editor.text, _fixedText);
      expect(closed, isTrue);
      late.complete(_ok(_clearer));
    });

    test('from "Looks good" too, and the spaces around the sentence are kept', () async {
      answers(fix: 'I will see you tomorrow.', versions: const ['See you tomorrow.']);
      c = make(text: 'I will see you tomorrow.  ');
      await c.start();
      await _settle();
      expect(c.view, WriterView.looksGood);
      await c.pick(c.alternatives.single);
      expect(editor.text, 'See you tomorrow.  ');
      expect(replaced.single.committed, 'See you tomorrow.  ');
      expect(replaced.single.restored, 'I will see you tomorrow.  ');
    });

    test('if the text changed since the check, nothing is replaced', () async {
      answers(versions: const [_clearer]);
      c = make();
      await c.start();
      await _settle();
      await editor.commitText(' really');
      await c.pick(c.alternatives[1]);
      expect(editor.text, '$_typed really');
      expect((c.view, c.errorCode), (WriterView.error, 'changed'));
      expect(replaced, isEmpty);
      expect(closed, isFalse);
    });

    test('a password field is never edited', () async {
      answers(versions: const [_clearer]);
      var blocked = false;
      editor = FakeEditor(text: _typed);
      c = WriterController(
        host: host,
        editor: editor,
        info: _info(),
        fieldBlocked: () => blocked,
        onReplaced: replaced.add,
        onClose: () => closed = true,
      );
      await c.start();
      await _settle();
      blocked = true;
      await c.pick(c.alternatives[1]);
      expect(editor.text, _typed);
      expect(replaced, isEmpty);
      expect(closed, isTrue, reason: 'the panel closes, the text stays');
    });
  });
}
