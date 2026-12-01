// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help inside the real keyboard view: the tool row button (hidden, shown, greyed out in password
// fields), every state of the strip, Replace with its "Undo fix" chip, and the Finish chips.
import 'dart:async';

import 'package:booboard/src/app/routes.dart';
import 'package:booboard/src/bridge/messages.g.dart';
import 'package:booboard/src/core/input_field_info.dart';
import 'package:booboard/src/features/writer/writer_feature.dart';
import 'package:booboard/src/features/writer/writer_flow.dart';
import 'package:booboard/src/features/writer/writer_panel.dart';
import 'package:booboard/src/features/writer/writer_undo.dart';
import 'package:booboard/src/keyboard/keyboard_app.dart';
import 'package:booboard/src/keyboard/keyboard_session.dart';
import 'package:booboard/src/keyboard/panels/keyboard_panel.dart';
import 'package:booboard/src/keyboard/view/keyboard_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../app/support/app_fakes.dart' show disableAnimationsForTest;
import '../../keyboard/support/app_harness.dart';

const String _typed = 'i has went to the store yesterday and buyed some apple';
const String _fixed = 'I went to the store yesterday and bought some apples.';

WriterInfoMessage _ready({String template = 'chatml_nothink'}) =>
    WriterInfoMessage(availability: WriterAvailability.ready, template: template, bos: '', modelName: 'Qwen3.5 0.8B');

WriterInfoMessage _noPack() =>
    WriterInfoMessage(availability: WriterAvailability.noPack, template: '', bos: '', modelName: '');

WriterInfoMessage _notBuilt() =>
    WriterInfoMessage(availability: WriterAvailability.notBuilt, template: '', bos: '', modelName: '');

class _Probe extends KeyboardFeature {
  KeyboardSession? session;
  WriterTools? tools;

  @override
  KeyboardHooks attach(KeyboardSession s) {
    session = s;
    final t = WriterTools(s);
    tools = t;
    return KeyboardHooks(onWriter: t.open, writerAvailable: t.available);
  }

  @override
  void detach() => tools?.dispose();
}

void main() {
  setUpAll(() {
    registerKeyboardFallbacks();
    registerFallbackValue(
      WriterRequestMessage(cachePrefix: '', prompt: '', maxTokens: 1, temperature: 0, seed: 0, stopAtNewline: true),
    );
  });

  // What the "model" answers: the fix for a request with a cache prefix, the ideas (in order) for the others.
  late WriterResultMessage Function() fixAnswer;
  late List<String> ideaAnswers;
  late List<WriterRequestMessage> requests;
  late Completer<void>? holdFix;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<(AppHarness, _Probe)> boot(
    WidgetTester tester, {
    WriterInfoMessage? info,
    String text = '',
    EditorInfoMessage? field,
    bool suggestions = false,
  }) async {
    disableAnimationsForTest(tester);
    final h = AppHarness(text: text);
    when(() => h.host.writerInfo()).thenAnswer((_) async => info ?? _ready());
    when(() => h.host.writerStop()).thenAnswer((_) async {});
    when(() => h.host.writerRelease()).thenAnswer((_) async {});
    var ideaCall = 0;
    when(() => h.host.writerGenerate(any())).thenAnswer((inv) async {
      final r = inv.positionalArguments.single as WriterRequestMessage;
      requests.add(r);
      if (r.cachePrefix.isNotEmpty) {
        final hold = holdFix;
        if (hold != null) await hold.future;
        return fixAnswer();
      }
      final text = ideaCall < ideaAnswers.length ? ideaAnswers[ideaCall] : '';
      ideaCall++;
      return WriterResultMessage(status: 'ok', text: text, millis: 100);
    });
    final probe = _Probe();
    await h.pump(tester, features: [probe]);
    if (!suggestions) h.predictor.next = const [];
    await h.focus(tester, field);
    await settle(tester);
    return (h, probe);
  }

  setUp(() {
    requests = [];
    holdFix = null;
    ideaAnswers = const ['for the pie.', 'and some milk.', 'but forgot the bread.'];
    fixAnswer = () => WriterResultMessage(status: 'ok', text: _fixed, millis: 300);
  });

  Future<void> tapWrite(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Writing help'));
    await settle(tester);
  }

  KeyboardPanel? panelOf(_Probe p) => p.session!.panel.value;

  group('the tool row button', () {
    testWidgets('is hidden when this build has no writing engine', (tester) async {
      await boot(tester, info: _notBuilt());
      expect(find.bySemanticsLabel('Writing help'), findsNothing);
      expect(find.bySemanticsLabel('Create images'), findsNothing, reason: 'no Images feature in this probe');
    });

    testWidgets('is hidden when the pack has a format this version does not know', (tester) async {
      await boot(tester, info: _ready(template: 'llama3'));
      expect(find.bySemanticsLabel('Writing help'), findsNothing);
    });

    testWidgets('shows with a pack, and also without one (it then offers the download)', (tester) async {
      await boot(tester);
      expect(find.bySemanticsLabel('Writing help'), findsOneWidget);
      await boot(tester, info: _noPack());
      expect(find.bySemanticsLabel('Writing help'), findsOneWidget);
    });

    testWidgets('is hidden when the host cannot answer', (tester) async {
      disableAnimationsForTest(tester);
      final h = AppHarness();
      when(() => h.host.writerInfo()).thenThrow(StateError('no host'));
      await h.pump(tester, features: [_Probe()]);
      h.predictor.next = const [];
      await h.focus(tester);
      await settle(tester);
      expect(find.bySemanticsLabel('Writing help'), findsNothing);
    });

    testWidgets('appears when a pack is installed while the keyboard is open', (tester) async {
      disableAnimationsForTest(tester);
      final h = AppHarness();
      var info = _notBuilt();
      when(() => h.host.writerInfo()).thenAnswer((_) async => info);
      await h.pump(tester, features: [_Probe()]);
      h.predictor.next = const [];
      await h.focus(tester);
      await settle(tester);
      expect(find.bySemanticsLabel('Writing help'), findsNothing);
      info = _ready();
      await h.events.onSettingsChanged(['data.packs']);
      await settle(tester);
      expect(find.bySemanticsLabel('Writing help'), findsOneWidget);
    });

    testWidgets('is greyed out in password fields, says why, and does not open', (tester) async {
      final (h, p) = await boot(
        tester,
        field: editorInfo(inputType: AndroidInputType.classText | AndroidInputType.textVariationPassword),
      );
      expect(find.bySemanticsLabel('Writing help'), findsNothing);
      final off = find.bySemanticsLabel('Writing help, off in password fields');
      expect(off, findsOneWidget);
      await tester.tap(off);
      await tester.pump();
      expect(find.text('Off in password fields'), findsOneWidget);
      expect(panelOf(p), isNull);
      verifyNever(() => h.host.writerGenerate(any()));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Off in password fields'), findsNothing);
      expect(off, findsOneWidget);
    });

    testWidgets('works in a field that only asks for no suggestions', (tester) async {
      await boot(
        tester,
        field: editorInfo(inputType: AndroidInputType.classText | AndroidInputType.textFlagNoSuggestions),
      );
      expect(find.bySemanticsLabel('Writing help'), findsOneWidget);
    });

    testWidgets('never opens in a password field, even asked directly', (tester) async {
      final (h, p) = await boot(
        tester,
        text: _typed,
        field: editorInfo(inputType: AndroidInputType.classText | AndroidInputType.textVariationPassword),
      );
      expect(await WriterFlow.open(p.session!, info: _ready()), isNull);
      expect(panelOf(p), isNull);
      verifyNever(() => h.host.writerGenerate(any()));
    });
  });

  group('the strip', () {
    testWidgets('opens over the suggestion strip, the keys stay', (tester) async {
      final (_, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(panelOf(p), isA<WriterPanel>());
      expect(panelOf(p)!.placement, PanelPlacement.strip);
      expect(find.byType(KeyboardKeysArea), findsOneWidget);
      expect(find.bySemanticsLabel('Close writing help'), findsOneWidget);
    });

    testWidgets('empty field: the nudge, nothing is asked of the model', (tester) async {
      final (h, _) = await boot(tester);
      await tapWrite(tester);
      expect(find.textContaining('Type a sentence first'), findsOneWidget);
      expect(find.text('Works offline'), findsOneWidget);
      verifyNever(() => h.host.writerGenerate(any()));
    });

    testWidgets('no pack: one plain sentence and Get pack, which opens the Packs screen', (tester) async {
      final (h, _) = await boot(tester, info: _noPack(), text: _typed);
      await tapWrite(tester);
      expect(find.textContaining('one-time download'), findsOneWidget);
      expect(find.text('Works offline'), findsOneWidget);
      await tester.tap(find.text('Get pack'));
      await tester.pump();
      verify(() => h.host.openSettings(BooBoardRoutes.packs)).called(1);
      verifyNever(() => h.host.writerGenerate(any()));
    });

    testWidgets('checking: the sentence, "Stays on this phone" and Stop; Stop closes and stops the model', (
      tester,
    ) async {
      holdFix = Completer<void>();
      final (h, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.text('Checking your sentence...'), findsOneWidget);
      expect(find.text(_typed), findsOneWidget);
      expect(find.text('Stays on this phone'), findsOneWidget);
      await tester.tap(find.text('Stop'));
      await settle(tester);
      expect(panelOf(p), isNull);
      verify(() => h.host.writerStop()).called(greaterThanOrEqualTo(1));
      verify(() => h.host.writerRelease()).called(1);
      holdFix!.complete();
      await settle(tester);
      expect(panelOf(p), isNull);
    });

    testWidgets('result: Fixed, Replace and three ways to finish', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.text('Fixed'), findsOneWidget);
      expect(find.text('Replace'), findsOneWidget);
      expect(find.bySemanticsLabel('Fixed sentence: $_fixed'), findsOneWidget);
      expect(find.text('for the pie.'), findsOneWidget);
      expect(find.text('and some milk.'), findsOneWidget);
      expect(find.text('but forgot the bread.'), findsOneWidget);
    });

    testWidgets('the fix shows before the ideas arrive', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tester.tap(find.bySemanticsLabel('Writing help'));
      // Two frames: the fix is there, the ideas are still being made.
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Fixed'), findsOneWidget);
      await settle(tester);
      expect(find.text('for the pie.'), findsOneWidget);
    });

    testWidgets('looks good: the same sentence, calm, with the ideas', (tester) async {
      fixAnswer = () => WriterResultMessage(status: 'ok', text: 'I will see you tomorrow.', millis: 300);
      final (_, _) = await boot(tester, text: 'I will see you tomorrow.');
      await tapWrite(tester);
      expect(find.text('Looks good'), findsOneWidget);
      expect(find.text('Replace'), findsNothing);
      expect(find.text('for the pie.'), findsOneWidget);
    });

    testWidgets('error: plain words and Try again, which asks again', (tester) async {
      fixAnswer = () => WriterResultMessage(status: 'failed', text: '', millis: 1);
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.text("Couldn't check this one. Try again."), findsOneWidget);
      expect(find.text('Your keyboard keeps working'), findsOneWidget);
      fixAnswer = () => WriterResultMessage(status: 'ok', text: _fixed, millis: 300);
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('Fixed'), findsOneWidget);
    });

    testWidgets('a bad answer (not a correction) is an error, never shown', (tester) async {
      fixAnswer = () => WriterResultMessage(status: 'ok', text: "I can't send files.", millis: 300);
      final (_, _) = await boot(tester, text: 'can you send me the file when your free');
      await tapWrite(tester);
      expect(find.text("I can't send files."), findsNothing);
      expect(find.text("Couldn't check this one. Try again."), findsOneWidget);
    });

    testWidgets('the close button closes the strip and frees the model', (tester) async {
      final (h, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      await tester.tap(find.bySemanticsLabel('Close writing help'));
      await settle(tester);
      expect(panelOf(p), isNull);
      verify(() => h.host.writerRelease()).called(1);
    });

    testWidgets('typing a key closes the strip', (tester) async {
      var clock = 0;
      final (h, p) = await boot(tester, text: _typed);
      final flow = await WriterFlow.open(p.session!, info: _ready(), clock: () => clock);
      await settle(tester);
      expect(panelOf(p), same(flow!.panel));
      clock = 5000;
      await h.editor.commitText('!');
      await settle(tester);
      expect(panelOf(p), isNull);
    });

    testWidgets('its own edits do not close it before they are done', (tester) async {
      final clock = 0;
      final (h, p) = await boot(tester, text: _typed);
      // A word being typed is ended when the strip opens: that is an echo, not the user.
      await WriterFlow.open(p.session!, info: _ready(), clock: () => clock);
      await h.editor.finishComposingText();
      await settle(tester);
      expect(panelOf(p), isA<WriterPanel>());
    });

    testWidgets('only a field the keyboard is in: moving to another field closes it', (tester) async {
      final (h, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      await h.focus(tester, editorInfo(packageName: 'other.app'));
      expect(panelOf(p), isNull);
    });
  });

  group('Replace and Undo fix', () {
    testWidgets('Replace puts the fixed sentence in the field and closes the strip', (tester) async {
      final (h, p) = await boot(tester, text: 'Hello there. $_typed');
      await tapWrite(tester);
      await tester.tap(find.text('Replace'));
      await settle(tester);
      expect(h.editor.text, 'Hello there. $_fixed');
      expect(panelOf(p), isNull);
      verify(() => h.host.writerRelease()).called(1);
    });

    testWidgets('Undo fix waits at the left of the suggestion bar and puts the typed sentence back', (tester) async {
      final (h, p) = await boot(tester, text: _typed, suggestions: true);
      await WriterFlow.open(p.session!, undo: p.tools!.undo, info: _ready());
      await settle(tester);
      expect(find.text('Fixed'), findsOneWidget);
      await tester.tap(find.text('Replace'));
      await settle(tester);
      final undo = find.bySemanticsLabel('Undo fix');
      expect(undo, findsOneWidget);
      // Suggestions are still there, to the right of the chip.
      final chip = tester.getRect(undo);
      final firstSuggestion = tester.getRect(find.bySemanticsLabel('Suggestion the'));
      expect(chip.left, lessThan(firstSuggestion.left));
      expect(p.session!.stripChips.value.single.id, WriterUndo.chipId);
      await tester.tap(undo);
      await settle(tester);
      expect(h.editor.text, _typed);
      expect(find.bySemanticsLabel('Undo fix'), findsNothing);
      expect(p.session!.stripChips.value, isEmpty);
    });

    testWidgets('Undo fix also shows on the tool row when there is nothing to suggest', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      await tester.tap(find.text('Replace'));
      await settle(tester);
      expect(find.bySemanticsLabel('Undo fix'), findsOneWidget);
      expect(find.bySemanticsLabel('Writing help'), findsOneWidget, reason: 'the toolbar is still there');
    });

    testWidgets('the chip goes away on the next key press', (tester) async {
      var clock = 0;
      final (h, p) = await boot(tester, text: _typed);
      final undo = WriterUndo(p.session!, clock: () => clock);
      addTearDown(undo.dispose);
      await WriterFlow.open(p.session!, undo: undo, info: _ready(), clock: () => clock);
      await settle(tester);
      await tester.tap(find.text('Replace'));
      await settle(tester);
      expect(find.bySemanticsLabel('Undo fix'), findsOneWidget);
      // The echo of the replace itself does not remove it.
      clock = 100;
      await h.editor.finishComposingText();
      await tester.pump();
      expect(find.bySemanticsLabel('Undo fix'), findsOneWidget);
      // A key press does.
      clock = 5000;
      await h.editor.commitText('x');
      await tester.pump();
      expect(find.bySemanticsLabel('Undo fix'), findsNothing);
    });

    testWidgets('the chip goes away when another field gets focus', (tester) async {
      final (h, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      await tester.tap(find.text('Replace'));
      await settle(tester);
      expect(find.bySemanticsLabel('Undo fix'), findsOneWidget);
      await h.focus(tester, editorInfo(packageName: 'other.app'));
      expect(find.bySemanticsLabel('Undo fix'), findsNothing);
    });

    testWidgets('Undo does nothing when the text is no longer there', (tester) async {
      final clock = 0;
      final (h, p) = await boot(tester, text: _typed);
      final undo = WriterUndo(p.session!, clock: () => clock);
      addTearDown(undo.dispose);
      await WriterFlow.open(p.session!, undo: undo, info: _ready(), clock: () => clock);
      await settle(tester);
      await tester.tap(find.text('Replace'));
      await settle(tester);
      // Something else changed the field without a selection event reaching the chip.
      h.editor.onSelectionChanged = null;
      await h.editor.commitText(' more');
      await undo.undo();
      expect(h.editor.text, '$_fixed more');
    });
  });

  group('Finish chips', () {
    testWidgets('tapping one types it at the cursor and closes the strip', (tester) async {
      final (h, p) = await boot(tester, text: 'I went to the store yesterday and bought some apples');
      fixAnswer = () =>
          WriterResultMessage(status: 'ok', text: 'I went to the store yesterday and bought some apples.', millis: 1);
      await tapWrite(tester);
      await tester.tap(find.text('and some milk.'));
      await settle(tester);
      expect(h.editor.text, 'I went to the store yesterday and bought some apples and some milk.');
      expect(panelOf(p), isNull);
    });

    testWidgets('when the model has no idea, the strip says so', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      ideaAnswers = const [];
      await tapWrite(tester);
      expect(find.text('No ideas to finish this one'), findsOneWidget);
    });

    testWidgets('the requests: fix first, then three ideas with 16 tokens each', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(requests.map((r) => r.cachePrefix.isNotEmpty), [true, false, false, false]);
      expect(requests.skip(1).map((r) => r.maxTokens), [16, 16, 16]);
    });
  });
}
