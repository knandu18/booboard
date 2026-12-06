// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help inside the real keyboard view: the tool row button (hidden, shown, greyed out in password
// fields), every state of the full panel (the keys are hidden while it shows), the version cards (the fix, then a
// card per style, made one after another) with the "Undo fix" chip, the way back to the keys, and the Finish chips.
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
import 'package:booboard/src/settings/booboard_settings.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart' show AxisDirection, Offset, Scrollable, ScrollableState;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../app/support/app_fakes.dart' show disableAnimationsForTest;
import '../../keyboard/support/app_harness.dart';

const String _typed = 'i has went to the store yesterday and buyed some apple';
const String _fixed = 'I went to the store yesterday and bought some apples.';
const String _clearer = 'I went to the store yesterday and bought a few apples.';
const String _shorter = 'I bought some apples at the store yesterday.';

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

  // What the "model" answers: the fix for a fix request, the style versions (in the order asked) for a rewrite
  // request, nothing for the others (no finish requests are made any more).
  late WriterResultMessage Function() fixAnswer;
  late List<String> versionAnswers;
  late Completer<void>? holdVersions;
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
    BooBoardSettings settings = const BooBoardSettings(),
    List<String> storeIds = const [],
  }) async {
    disableAnimationsForTest(tester);
    final h = AppHarness(text: text, settings: settings);
    when(() => h.host.storePackIds()).thenAnswer((_) async => storeIds);
    when(() => h.host.writerInfo()).thenAnswer((_) async => info ?? _ready());
    when(() => h.host.writerStop()).thenAnswer((_) async {});
    when(() => h.host.writerRelease()).thenAnswer((_) async {});
    var versionCall = 0;
    when(() => h.host.writerGenerate(any())).thenAnswer((inv) async {
      final r = inv.positionalArguments.single as WriterRequestMessage;
      requests.add(r);
      if (r.prompt.contains('<style>') || r.prompt.contains('Rewrite this message. Style:')) {
        final hold = holdVersions;
        if (hold != null) await hold.future;
        final text = versionCall < versionAnswers.length ? versionAnswers[versionCall] : '';
        versionCall++;
        return WriterResultMessage(status: 'ok', text: text, millis: 200);
      }
      if (r.prompt.contains('Correct this message:')) {
        final hold = holdFix;
        if (hold != null) await hold.future;
        return fixAnswer();
      }
      return WriterResultMessage(status: 'ok', text: '', millis: 100);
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
    holdVersions = null;
    versionAnswers = const [_clearer, _shorter];
    fixAnswer = () => WriterResultMessage(status: 'ok', text: _fixed, millis: 300);
  });

  Future<void> tapWrite(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Writing help'));
    await settle(tester);
  }

  KeyboardPanel? panelOf(_Probe p) => p.session!.panel.value;

  /// A request for a style version (not the fix, not a way to finish).
  bool isStyle(WriterRequestMessage r) =>
      r.prompt.contains('<style>') || r.prompt.contains('Rewrite this message. Style:');

  /// Scrolls a card into view (the test font is wide, so lower cards may sit below the fold) and taps it.
  Future<void> tapCard(WidgetTester tester, String label) async {
    final card = find.bySemanticsLabel(label);
    await tester.ensureVisible(card);
    await tester.pump();
    await tester.tap(card);
    await settle(tester);
  }

  group('the tool row button', () {
    testWidgets('is hidden when this build has no writing engine', (tester) async {
      await boot(tester, info: _notBuilt());
      expect(find.bySemanticsLabel('Writing help'), findsNothing);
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

  group('the panel', () {
    testWidgets('takes the whole keyboard area: no keys, no suggestion strip, a way back', (tester) async {
      final (_, p) = await boot(tester, text: _typed, suggestions: true);
      expect(find.byType(KeyboardKeysArea), findsOneWidget);
      await tapWrite(tester);
      expect(panelOf(p), isA<WriterPanel>());
      expect(panelOf(p)!.placement, PanelPlacement.full);
      expect(find.byType(KeyboardKeysArea), findsNothing);
      expect(find.bySemanticsLabel('Suggestion the'), findsNothing);
      expect(find.bySemanticsLabel('Back to the keys'), findsOneWidget);
    });

    testWidgets('the panel fills the keyboard area (strip and keys together)', (tester) async {
      final (_, p) = await boot(tester, text: _typed);
      final keys = tester.getSize(find.byType(KeyboardKeysArea));
      final before = tester.getRect(find.byType(KeyboardView));
      await tapWrite(tester);
      expect(panelOf(p), isA<WriterPanel>());
      final panel = tester.getRect(find.byType(WriterFullView));
      expect(panel.width, before.width);
      expect(panel.height, greaterThan(keys.height), reason: 'the keys and the strip are both under it');
      expect(panel.height, closeTo(before.height, 1));
    });

    testWidgets('empty field: the nudge, nothing is asked of the model', (tester) async {
      final (h, _) = await boot(tester);
      await tapWrite(tester);
      expect(find.textContaining('Type a sentence first'), findsOneWidget);
      expect(find.text('Works offline'), findsOneWidget);
      verifyNever(() => h.host.writerGenerate(any()));
    });

    testWidgets('no pack: one plain sentence, a note, and Download and Import buttons', (tester) async {
      final (h, _) = await boot(tester, info: _noPack(), text: _typed);
      await tapWrite(tester);
      expect(find.text('Writing help runs on your phone. It needs a one-time download of 382 MB.'), findsOneWidget);
      expect(
        find.text('Download opens your browser. The file usually starts by itself. Then come back and tap Import.'),
        findsOneWidget,
      );
      expect(find.text('Download'), findsOneWidget);
      expect(find.text('Import'), findsOneWidget);
      expect(find.text('Get pack'), findsNothing);
      verifyNever(() => h.host.writerGenerate(any()));
    });

    testWidgets('Download remembers the pack as downloaded and opens the browser on its file', (tester) async {
      final (h, _) = await boot(tester, info: _noPack(), text: _typed);
      await tapWrite(tester);
      expect(h.store.value.packs.downloaded, isEmpty);
      await tester.tap(find.text('Download'));
      await settle(tester);
      expect(h.store.value.packs.downloaded, ['writer-qwen3-0-6b-v2']);
      verify(() => h.host.openPackDownload('writer-qwen3-0-6b-v2.boopack')).called(1);
      verifyNever(() => h.host.openSettings(any()));
    });

    testWidgets('after Download, Import is the main button and Download is offered again', (tester) async {
      final (h, _) = await boot(
        tester,
        info: _noPack(),
        text: _typed,
        settings: const BooBoardSettings(packs: PacksSettings(downloaded: ['writer-qwen3-0-6b-v2'])),
      );
      await tapWrite(tester);
      expect(find.text('Downloaded? Tap Import and pick writer-qwen3-0-6b-v2.boopack in Downloads.'), findsOneWidget);
      // The browser note has done its job: the hint says it works offline instead.
      expect(find.text('Works offline'), findsOneWidget);
      expect(find.textContaining('Download opens your browser'), findsNothing);
      expect(find.text('Download'), findsNothing);
      expect(find.text('Download again'), findsOneWidget);
      // Import comes first (the main button), Download again after it (the test font is wide: it may wrap).
      final import = tester.getTopLeft(find.text('Import'));
      final again = tester.getTopLeft(find.text('Download again'));
      expect(import.dy < again.dy || (import.dy == again.dy && import.dx < again.dx), isTrue);
      await tester.tap(find.text('Import'));
      await settle(tester);
      verify(() => h.host.openPackImport('writer-qwen3-0-6b-v2.boopack')).called(1);
      await tester.tap(find.text('Download again'));
      await settle(tester);
      verify(() => h.host.openPackDownload('writer-qwen3-0-6b-v2.boopack')).called(1);
      expect(h.store.value.packs.downloaded, ['writer-qwen3-0-6b-v2'], reason: 'still waiting to be imported');
    });

    testWidgets('Import works without downloading first and does not mark the pack as downloaded', (tester) async {
      final (h, _) = await boot(tester, info: _noPack(), text: _typed);
      await tapWrite(tester);
      await tester.tap(find.text('Import'));
      await settle(tester);
      verify(() => h.host.openPackImport('writer-qwen3-0-6b-v2.boopack')).called(1);
      verifyNever(() => h.host.openPackDownload(any()));
      expect(h.store.value.packs.downloaded, isEmpty);
    });

    testWidgets('where the store delivers the pack, Get pack opens the Packs screen', (tester) async {
      final (h, _) = await boot(tester, info: _noPack(), text: _typed, storeIds: ['writer-qwen3-0-6b-v2']);
      await tapWrite(tester);
      expect(find.text('Download'), findsNothing);
      expect(find.text('Import'), findsNothing);
      await tester.tap(find.text('Get pack'));
      await settle(tester);
      verify(() => h.host.openSettings(BooBoardRoutes.packs)).called(1);
      verifyNever(() => h.host.openPackDownload(any()));
      expect(h.store.value.packs.downloaded, isEmpty);
    });

    testWidgets('no browser: a short note, and the pack is not marked as downloaded', (tester) async {
      final (h, _) = await boot(tester, info: _noPack(), text: _typed);
      when(() => h.host.openPackDownload(any())).thenAnswer((_) async => throw PlatformException(code: 'no_browser'));
      await tapWrite(tester);
      await tester.tap(find.text('Download'));
      await settle(tester);
      expect(find.text('No browser found to download with'), findsOneWidget);
      expect(h.store.value.packs.downloaded, isEmpty);
      expect(find.text('Download'), findsOneWidget, reason: 'can try again');
    });

    testWidgets('another download failure does not crash and shows no note', (tester) async {
      final (h, _) = await boot(tester, info: _noPack(), text: _typed);
      when(() => h.host.openPackDownload(any())).thenAnswer((_) async => throw PlatformException(code: 'bad_link'));
      await tapWrite(tester);
      await tester.tap(find.text('Download'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('No browser found to download with'), findsNothing);
      expect(h.store.value.packs.downloaded, isEmpty);
    });

    testWidgets('a pack that gets installed while the panel is open starts the check and forgets the reminder', (
      tester,
    ) async {
      var info = _noPack();
      final (h, _) = await boot(
        tester,
        info: info,
        text: _typed,
        settings: const BooBoardSettings(packs: PacksSettings(downloaded: ['writer-qwen3-0-6b-v2'])),
      );
      when(() => h.host.writerInfo()).thenAnswer((_) async => info);
      await tapWrite(tester);
      expect(find.text('Import'), findsOneWidget);
      info = _ready();
      await h.events.onSettingsChanged(['data.packs']);
      await settle(tester);
      expect(find.text('Import'), findsNothing);
      expect(find.text(_fixed), findsOneWidget, reason: 'the fix is showing');
      expect(h.store.value.packs.downloaded, isEmpty);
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

    testWidgets('result: the fix card, then a card per style in a fixed order', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.text('Pick a version'), findsOneWidget);
      expect(find.text('Replace'), findsNothing);
      final fix = find.bySemanticsLabel('Fixed sentence: $_fixed');
      expect(fix, findsOneWidget);
      expect(find.text('FIXED'), findsOneWidget);
      // The styles of this pack (a general model: Clearer and Shorter) were asked for without a tap.
      expect(requests.where(isStyle), hasLength(2));
      final clearer = find.bySemanticsLabel('Clearer version: $_clearer');
      final shorter = find.bySemanticsLabel('Shorter version: $_shorter');
      expect([clearer, shorter], everyElement(findsOneWidget));
      expect(find.bySemanticsLabel('Playful version'), findsNothing);
      final ys = [fix, clearer, shorter].map((f) => tester.getTopLeft(f).dy).toList();
      expect(ys, orderedEquals([...ys]..sort()), reason: 'fix, Clearer, Shorter, top to bottom');
      expect(ys.toSet(), hasLength(3));
    });

    testWidgets('result: no FINISH label and no "Finish with:" chips', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.text('FIXED'), findsOneWidget);
      expect(find.text('FINISH'), findsNothing);
      expect(find.text('Fix + finish'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^Finish with:')), findsNothing);
      expect(find.text('No ideas to finish this one'), findsNothing);
      expect(requests.where((r) => !isStyle(r) && !r.prompt.contains('Correct this message:')), isEmpty);
    });

    testWidgets('there is no row of style chips any more', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.bySemanticsLabel('Clearer version'), findsNothing);
      expect(find.bySemanticsLabel('Shorter version'), findsNothing);
      expect(find.bySemanticsLabel('Clearer version is shown'), findsNothing);
      expect(find.bySemanticsLabel('Making the clearer version'), findsNothing);
      expect(find.text('Clearer'), findsNothing);
      expect(find.text('Shorter'), findsNothing);
      final row = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right);
      expect(row, findsNothing, reason: 'nothing scrolls sideways');
    });

    testWidgets('a pack fine-tuned for writing help gets all five cards, in the same order every time', (tester) async {
      versionAnswers = const [
        'Yesterday I went to the store and purchased some apples.',
        'I went to the store yesterday and got some lovely apples.',
        'I went to the store yesterday and got some apples, yay!',
        _clearer,
        _shorter,
      ];
      final (_, _) = await boot(
        tester,
        text: _typed,
        info: _ready(template: 'chatml_tuned'),
      );
      await tapWrite(tester);
      expect(requests.first.cachePrefix, isEmpty, reason: 'short prompts');
      expect(requests.where(isStyle).map((r) => RegExp(r'Style: (\w+)').firstMatch(r.prompt)!.group(1)), [
        'professional',
        'friendly',
        'playful',
        'clearer',
        'shorter',
      ]);
      final labels = ['FIXED', 'PROFESSIONAL', 'FRIENDLY', 'PLAYFUL', 'CLEARER', 'SHORTER'];
      final ys = [for (final l in labels) tester.getTopLeft(find.text(l)).dy];
      expect(ys, orderedEquals([...ys]..sort()));
      expect(ys.toSet(), hasLength(6));
      expect(find.text('I went to the store yesterday and got some apples, yay!'), findsOneWidget);
    });

    testWidgets('the cards scroll when they are taller than the space; the header stays', (tester) async {
      versionAnswers = const [
        'Yesterday I went to the store and purchased some apples.',
        'I went to the store yesterday and got some lovely apples.',
        'I went to the store yesterday and got some apples, yay!',
        _clearer,
        _shorter,
      ];
      final (_, _) = await boot(
        tester,
        text: _typed,
        info: _ready(template: 'chatml_tuned'),
      );
      await tapWrite(tester);
      final list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);
      expect(list, findsOneWidget);
      final state = tester.state<ScrollableState>(list);
      expect(state.position.maxScrollExtent, greaterThan(0), reason: 'six cards do not fit');
      final title = tester.getTopLeft(find.text('Pick a version'));
      final fixTop = tester.getTopLeft(find.text('FIXED'));
      await tester.drag(list, const Offset(0, -2000));
      await tester.pump();
      expect(tester.getTopLeft(find.text('Pick a version')), title);
      expect(tester.getTopLeft(find.text('FIXED')).dy, lessThan(fixTop.dy), reason: 'the cards moved');
    });

    testWidgets('the fix card keeps the word diff (old words struck out, new words marked)', (tester) async {
      final (_, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      final panel = p.session!.panel.value as WriterPanel;
      final kinds = panel.flow.controller.alternatives.first.diff.map((d) => d.kind.name).toSet();
      expect(kinds, {'kept', 'added', 'removed'});
      // The other versions are plain text, without highlights.
      expect(find.text(_clearer), findsOneWidget);
    });

    testWidgets('a card that is not ready is a muted "Writing..." card in its place; it fills in when it arrives', (
      tester,
    ) async {
      holdVersions = Completer<void>();
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.bySemanticsLabel('Fixed sentence: $_fixed'), findsOneWidget);
      expect(find.text(_fixed), findsOneWidget, reason: 'the fix reads as one clean sentence, no crossed-out words');
      expect(find.text('Pick a version'), findsOneWidget);
      // Both styles of this pack have their card, with their name, and wait.
      expect(find.text('CLEARER'), findsOneWidget);
      expect(find.text('SHORTER'), findsOneWidget);
      expect(find.text('Writing...'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Clearer version, writing'), findsOneWidget);
      expect(find.bySemanticsLabel('Shorter version, writing'), findsOneWidget);
      expect(requests.where(isStyle), hasLength(1), reason: 'one style at a time');
      final before = tester.getTopLeft(find.text('SHORTER')).dy;
      holdVersions!.complete();
      await settle(tester);
      expect(find.text('Writing...'), findsNothing);
      expect(find.bySemanticsLabel('Clearer version: $_clearer'), findsOneWidget);
      expect(find.bySemanticsLabel('Shorter version: $_shorter'), findsOneWidget);
      expect(tester.getTopLeft(find.text('SHORTER')).dy, closeTo(before, 40), reason: 'the card stays in its place');
    });

    testWidgets('a version that is the same as the fix is still a card with that sentence', (tester) async {
      versionAnswers = const [_fixed, 'i went to the store yesterday and bought some apples'];
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.text(_fixed), findsNWidgets(2), reason: 'the fix and the Clearer card');
      expect(find.bySemanticsLabel('Clearer version: $_fixed'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Shorter version: i went to the store yesterday and bought some apples'),
        findsOneWidget,
      );
      expect(find.textContaining('same as'), findsNothing);
      expect(find.textContaining('No good version'), findsNothing);
    });

    testWidgets('a style with no good version is a card that says so; a tap on it tries again', (tester) async {
      versionAnswers = const ['Sure! Here is your message.', _shorter, _clearer];
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      const retry = 'No good clearer version. Tap to try again';
      expect(find.bySemanticsLabel(retry), findsOneWidget);
      expect(find.text('No good version · tap to try again'), findsOneWidget);
      expect(find.text('CLEARER'), findsOneWidget, reason: 'the card keeps its place and its name');
      expect(find.bySemanticsLabel('Shorter version: $_shorter'), findsOneWidget, reason: 'the next style still came');
      expect(find.text('Pick a version'), findsOneWidget, reason: 'not an error');
      expect(requests.where(isStyle), hasLength(2));
      await tapCard(tester, retry);
      expect(requests.where(isStyle), hasLength(3), reason: 'a tap asks again');
      expect(requests.last.temperature, 0.5, reason: 'with a little randomness');
      expect(find.bySemanticsLabel(retry), findsNothing);
      final clearer = find.bySemanticsLabel('Clearer version: $_clearer');
      expect(clearer, findsOneWidget);
      // It is back in its own place: above Shorter.
      expect(
        tester.getTopLeft(clearer).dy,
        lessThan(tester.getTopLeft(find.bySemanticsLabel('Shorter version: $_shorter')).dy),
      );
    });

    testWidgets('a retry that fails again stays a card to tap', (tester) async {
      versionAnswers = const ['', _shorter, ''];
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      const retry = 'No good clearer version. Tap to try again';
      await tapCard(tester, retry);
      expect(requests.where(isStyle), hasLength(3));
      expect(find.bySemanticsLabel(retry), findsOneWidget);
    });

    testWidgets('looks good: the typed sentence (calm, not a button), then the style cards', (tester) async {
      fixAnswer = () => WriterResultMessage(status: 'ok', text: 'I will see you tomorrow.', millis: 300);
      versionAnswers = const ['I will see you tomorrow.', 'See you tomorrow.'];
      final (_, _) = await boot(tester, text: 'I will see you tomorrow.');
      await tapWrite(tester);
      expect(find.text('Looks good'), findsOneWidget);
      expect(find.text('Replace'), findsNothing);
      expect(find.text('AS TYPED'), findsOneWidget);
      expect(find.bySemanticsLabel('Looks good: I will see you tomorrow.'), findsOneWidget);
      expect(find.bySemanticsLabel('Shorter version: See you tomorrow.'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Clearer version: I will see you tomorrow.'),
        findsOneWidget,
        reason: 'same: still shown',
      );
      expect(tester.getTopLeft(find.text('AS TYPED')).dy, lessThan(tester.getTopLeft(find.text('CLEARER')).dy));
    });

    testWidgets('while the fix is being made there are no style cards yet; they come with the result', (tester) async {
      holdFix = Completer<void>();
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.text('CLEARER'), findsNothing);
      expect(find.text('Writing...'), findsNothing);
      expect(requests.where(isStyle), isEmpty);
      holdFix!.complete();
      await settle(tester);
      expect(find.bySemanticsLabel('Clearer version: $_clearer'), findsOneWidget);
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
      expect(find.text('Pick a version'), findsOneWidget);
    });

    testWidgets('a bad answer (not a correction) is an error, never shown', (tester) async {
      fixAnswer = () => WriterResultMessage(status: 'ok', text: "I can't send files.", millis: 300);
      final (_, _) = await boot(tester, text: 'can you send me the file when your free');
      await tapWrite(tester);
      expect(find.text("I can't send files."), findsNothing);
      expect(find.text("Couldn't check this one. Try again."), findsOneWidget);
    });

    testWidgets('the back arrow returns to the keys, frees the model and leaves the text as it was', (tester) async {
      final (h, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.byType(KeyboardKeysArea), findsNothing);
      await tester.tap(find.bySemanticsLabel('Back to the keys'));
      await settle(tester);
      expect(panelOf(p), isNull);
      expect(find.byType(KeyboardKeysArea), findsOneWidget);
      expect(find.byType(WriterFullView), findsNothing);
      expect(h.editor.text, _typed);
      expect(h.editor.log.where((l) => l.startsWith('commit') || l.startsWith('delete')), isEmpty);
      expect(find.bySemanticsLabel('Undo fix'), findsNothing);
      verify(() => h.host.writerRelease()).called(1);
    });

    testWidgets('going back while a style is being made stops the queue, the model and keeps the text', (tester) async {
      holdVersions = Completer<void>();
      final (h, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(find.bySemanticsLabel('Clearer version, writing'), findsOneWidget);
      expect(requests.where(isStyle), hasLength(1));
      await tester.tap(find.bySemanticsLabel('Back to the keys'));
      await settle(tester);
      expect(panelOf(p), isNull);
      expect(h.editor.text, _typed);
      verify(() => h.host.writerRelease()).called(1);
      holdVersions!.complete();
      await settle(tester);
      expect(h.editor.text, _typed);
      expect(panelOf(p), isNull);
      expect(requests.where(isStyle), hasLength(1), reason: 'the next style is not asked once the panel is closed');
    });

    testWidgets('typing (or moving the cursor) closes the panel and no more styles are asked', (tester) async {
      var clock = 0;
      holdVersions = Completer<void>();
      final (h, p) = await boot(tester, text: _typed);
      final flow = await WriterFlow.open(
        p.session!,
        info: _ready(template: 'chatml_tuned'),
        clock: () => clock,
      );
      await settle(tester);
      expect(panelOf(p), same(flow!.panel));
      expect(requests.where(isStyle), hasLength(1));
      clock = 5000;
      await h.editor.commitText('!');
      await settle(tester);
      expect(panelOf(p), isNull);
      holdVersions!.complete();
      await settle(tester);
      expect(requests.where(isStyle), hasLength(1), reason: 'the user kept typing: the queue is over');
      expect(flow.controller.disposed, isTrue);
    });

    testWidgets('a tapped card stops the queue: the styles that have not started are not asked', (tester) async {
      holdVersions = Completer<void>();
      final (h, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(requests.where(isStyle), hasLength(1));
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
      await settle(tester);
      expect(h.editor.text, _fixed);
      expect(panelOf(p), isNull);
      holdVersions!.complete();
      await settle(tester);
      expect(requests.where(isStyle), hasLength(1));
      expect(h.editor.text, _fixed);
    });

    testWidgets('a cursor move from the app closes the panel', (tester) async {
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

  group('Tapping a card and Undo fix', () {
    testWidgets('the fix card puts the fixed sentence in the field and goes back to the keys', (tester) async {
      final (h, p) = await boot(tester, text: 'Hello there. $_typed');
      await tapWrite(tester);
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
      await settle(tester);
      expect(h.editor.text, 'Hello there. $_fixed');
      expect(panelOf(p), isNull);
      expect(find.byType(KeyboardKeysArea), findsOneWidget);
      verify(() => h.host.writerRelease()).called(1);
    });

    testWidgets('the clearer card puts the clearer version in the field', (tester) async {
      final (h, p) = await boot(tester, text: 'Hello there. $_typed');
      await tapWrite(tester);
      await tapCard(tester, 'Clearer version: $_clearer');
      expect(h.editor.text, 'Hello there. $_clearer');
      expect(panelOf(p), isNull);
    });

    testWidgets('the shorter card puts the shorter version in the field', (tester) async {
      final (h, p) = await boot(tester, text: 'Hello there. $_typed');
      await tapWrite(tester);
      await tapCard(tester, 'Shorter version: $_shorter');
      expect(h.editor.text, 'Hello there. $_shorter');
      expect(panelOf(p), isNull);
    });

    testWidgets('a version can be used while another one is being made', (tester) async {
      holdVersions = Completer<void>();
      final (h, p) = await boot(tester, text: _typed);
      await tapWrite(tester);
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
      await settle(tester);
      expect(h.editor.text, _fixed);
      expect(panelOf(p), isNull);
      holdVersions!.complete();
      await settle(tester);
      expect(h.editor.text, _fixed);
    });

    testWidgets('Undo after the clearer card puts the typed sentence back', (tester) async {
      final (h, p) = await boot(tester, text: _typed);
      await WriterFlow.open(p.session!, undo: p.tools!.undo, info: _ready());
      await settle(tester);
      await tapCard(tester, 'Clearer version: $_clearer');
      expect(h.editor.text, _clearer);
      await tester.tap(find.bySemanticsLabel('Undo fix'));
      await settle(tester);
      expect(h.editor.text, _typed);
      expect(find.bySemanticsLabel('Undo fix'), findsNothing);
    });

    testWidgets('Undo fix waits at the left of the suggestion bar and puts the typed sentence back', (tester) async {
      final (h, p) = await boot(tester, text: _typed, suggestions: true);
      await WriterFlow.open(p.session!, undo: p.tools!.undo, info: _ready());
      await settle(tester);
      expect(find.text('Pick a version'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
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
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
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
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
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
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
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
      await tester.tap(find.bySemanticsLabel('Fixed sentence: $_fixed'));
      await settle(tester);
      // Something else changed the field without a selection event reaching the chip.
      h.editor.onSelectionChanged = null;
      await h.editor.commitText(' more');
      await undo.undo();
      expect(h.editor.text, '$_fixed more');
    });
  });

  group('requests', () {
    testWidgets('the requests: the fix, then a version per style, and nothing else', (tester) async {
      final (_, _) = await boot(tester, text: _typed);
      await tapWrite(tester);
      expect(requests, hasLength(3));
      expect(requests.map(isStyle), [false, true, true]);
      expect(requests[1].prompt, contains('<style>clearer</style>'));
      expect(requests[2].prompt, contains('<style>shorter</style>'));
    });
  });
}
