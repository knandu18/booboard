// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: the state machine (no pack, empty, working, result, looks good, error), the requests it makes, the
// guards on the answers, and Replace / Finish edits, against a mocked host and an in-memory field.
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
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

bool _isFix(WriterRequestMessage r) => r.cachePrefix.isNotEmpty;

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

  /// Answers fix requests with [fix] and finish requests with the given list (one per call).
  void answers({Object fix = 'I went to the store yesterday and bought some apples.', List<Object> finish = const []}) {
    var finishCalls = 0;
    var fixCalls = 0;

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
      } else {
        spec = finishCalls < finish.length ? finish[finishCalls] : '';
        finishCalls++;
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
      answers(finish: const ['for the pie.', 'and some milk.', 'but forgot the bread.']);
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

    test('the same text back means "Looks good", with the finish ideas', () async {
      answers(fix: 'I will see you tomorrow.', finish: const ['at the cafe.']);
      c = make(text: 'I will see you tomorrow.');
      await c.start();
      await _settle();
      expect(c.view, WriterView.looksGood);
      expect(c.fixed, 'I will see you tomorrow.');
      expect(c.ideas, ['at the cafe.']);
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

    test('two bad answers: "couldn\'t check this one", and no finish ideas are asked for', () async {
      answers(fix: "I can't send files.");
      c = make(text: 'can you send me the file when your free');
      await c.start();
      expect((c.view, c.errorCode, c.canRetry), (WriterView.error, 'failed', true));
      expect(requests, hasLength(kFixAttempts));
      expect(requests.every(_isFix), isTrue);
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

  group('finish ideas', () {
    test('three requests: greedy, then two random ones with different seeds, 16 tokens, new line stops', () async {
      answers(finish: const ['for the pie.', 'and some milk.', 'but forgot the bread.']);
      c = make(
        text: 'I went to the store yesterday and bought some apples',
        info: _info(bos: '<s>'),
      );
      await c.start();
      await _settle();
      final finish = requests.where((r) => !_isFix(r)).toList();
      expect(finish, hasLength(3));
      expect(finish.map((r) => r.temperature), [0, 0.8, 0.8]);
      expect(finish.map((r) => r.seed).toSet().length, 3);
      for (final r in finish) {
        expect((r.cachePrefix, r.maxTokens, r.stopAtNewline), ('', 16, true));
        expect(r.prompt, '<s>I went to the store yesterday and bought some apples');
      }
    });

    test('the fix shows first, the ideas follow one by one', () async {
      answers(finish: const ['for the pie.', 'and some milk.', 'but forgot the bread.']);
      c = make();
      final shown = <(WriterView, int, bool)>[];
      c.addListener(() => shown.add((c.view, c.ideas.length, c.ideasLoading)));
      await c.start();
      await _settle();
      final firstResult = shown.indexWhere((s) => s.$1 == WriterView.result);
      expect(shown[firstResult].$2, 0, reason: 'the fix is on screen before any idea');
      expect(shown.map((s) => s.$2).toList(), orderedEquals([...shown.map((s) => s.$2)]..sort()));
      expect(shown.last, (WriterView.result, 3, false));
    });

    test('each idea is cut at the first sentence end; empty, repeated and echoed ones are dropped', () async {
      answers(
        finish: const [
          'for the pie. Then I went home.',
          'For the pie.',
          'I went to the store yesterday and bought some apples',
        ],
      );
      c = make(text: 'I went to the store yesterday and bought some apples');
      await c.start();
      await _settle();
      expect(c.ideas, ['for the pie.']);
      expect(c.ideasLoading, isFalse);
    });

    test('a failing idea request ends the list without an error', () async {
      answers(finish: [_ok('for the pie.'), _status('failed')]);
      c = make();
      await c.start();
      await _settle();
      expect(c.view, WriterView.result);
      expect(c.ideas, ['for the pie.']);
      expect(c.ideasLoading, isFalse);
      expect(requests.where((r) => !_isFix(r)), hasLength(2));
    });

    test('only one request runs at a time', () async {
      answers(finish: const ['a.', 'b b.', 'c c c.']);
      c = make();
      await c.start();
      await _settle();
      expect(maxInFlight, 1);
    });

    test('at the start of a paragraph there is nothing to continue', () async {
      answers(fix: 'Hello.');
      c = make(text: 'Done\nhello', cursor: 10);
      await c.start();
      await _settle();
      expect(c.view, WriterView.result);
      expect(requests.where((r) => !_isFix(r)), isNotEmpty, reason: 'the paragraph is "hello"');
      c.dispose();
      requests.clear();
      c = make(text: 'Done\nhello', cursor: 5);
      await c.start();
      await _settle();
      expect(c.view, WriterView.result);
      expect(requests.where((r) => !_isFix(r)), isEmpty, reason: 'nothing before the cursor in the paragraph');
    });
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

  group('tapping an idea', () {
    test('types it at the cursor with a space in front', () async {
      answers(fix: 'I went to the store.', finish: const ['and bought milk.']);
      c = make(text: 'I went to the store');
      await c.start();
      await _settle();
      await c.insertIdea(c.ideas.single);
      expect(editor.text, 'I went to the store and bought milk.');
      expect(closed, isTrue);
      expect(events.last, 'after');
    });

    test('no extra space after a space or at the start', () async {
      answers(fix: 'I went to the store.');
      c = make(text: 'I went to the store ');
      await c.start();
      await c.insertIdea('and bought milk.');
      expect(editor.text, 'I went to the store and bought milk.');
    });

    test('is also possible from "Looks good"', () async {
      answers(fix: 'I will see you', finish: const ['tomorrow.']);
      c = make(text: 'I will see you');
      await c.start();
      await _settle();
      expect(c.view, WriterView.looksGood);
      await c.insertIdea('tomorrow.');
      expect(editor.text, 'I will see you tomorrow.');
    });
  });
}
