// SPDX-License-Identifier: GPL-3.0-or-later
//
// Every view of the writing panel (it fills the whole keyboard area), at the smallest and the biggest sizes the
// keyboard can give it (landscape, key rows at 70% and at 150% height) and at narrow and wide widths, in both
// brightnesses: nothing overflows, also with long sentences, with all five style cards (a pack fine-tuned for writing
// help), while the style versions are still being made ("Writing..." cards) and when some have no good version
// (cards to retry).
import 'dart:async';

import 'package:booboard/src/bridge/messages.g.dart';
import 'package:booboard/src/features/shared/pack_getter.dart';
import 'package:booboard/src/features/writer/writer_controller.dart';
import 'package:booboard/src/features/writer/writer_panel.dart';
import 'package:booboard/src/features/writer/writer_prompts.dart';
import 'package:booboard/src/settings/booboard_settings.dart';
import 'package:booboard/src/settings/settings_store.dart';
import 'package:booboard/src/theme/keyboard_theme_data.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../app/support/app_fakes.dart' show disableAnimationsForTest;
import '../../keyboard/support/app_harness.dart' show MockImeHost;
import '../../support/fake_editor.dart';

const String _typed = 'i has went to the store yesterday and buyed some apple and then we was going home';
const String _fixed = 'I went to the store yesterday and bought some apples and then we were going home.';
const String _clearer = 'Yesterday I went to the store and bought some apples, and then we went home.';
const String _shorter = 'I bought some apples yesterday, then we went home.';

/// Strip plus key rows: 44 dp and 4 rows, from the smallest (landscape, 70%) to the biggest (150%) keyboard.
const List<Size> _sizes = [
  Size(320, 160),
  Size(360, 200),
  Size(360, 262),
  Size(411, 300),
  Size(700, 170),
  Size(360, 380),
  Size(1000, 300),
];

/// A tuned pack: all five style cards, the tallest list.
WriterInfoMessage _info(WriterAvailability a) =>
    WriterInfoMessage(availability: a, template: 'chatml_tuned', bos: '', modelName: 'x');

bool _isRewrite(WriterRequestMessage r) => r.prompt.contains('Rewrite this message. Style:');
bool _isFix(WriterRequestMessage r) => r.prompt.contains('Correct this message:');

Widget _panel(WriterController c, Size size, Brightness brightness, {PackGetter? packs}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: WriterFullView(
      controller: c,
      theme: KeyboardThemeData.fallback(brightness),
      size: size,
      onClose: () {},
      packs: packs ?? _getter(),
    ),
  ),
);

PackGetter _getter({bool store = false, bool pending = false}) {
  final host = MockImeHost();
  when(() => host.storePackIds()).thenAnswer((_) async => store ? ['writer-qwen3-0-6b-v2'] : const []);
  final settings = SettingsStore.memory(
    BooBoardSettings(
      packs: pending ? const PacksSettings(downloaded: ['writer-qwen3-0-6b-v2']) : const PacksSettings(),
    ),
  );
  return PackGetter(host: host, settings: settings);
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      WriterRequestMessage(cachePrefix: '', prompt: '', maxTokens: 1, temperature: 0, seed: 0, stopAtNewline: true),
    );
  });

  Future<WriterController> controllerIn(
    WriterView view, {
    String text = _typed,
    String clearer = _clearer,
    String shorter = _shorter,
    String fixed = _fixed,
  }) async {
    final host = MockImeHost();
    when(() => host.writerStop()).thenAnswer((_) async {});
    when(() => host.writerRelease()).thenAnswer((_) async {});
    var versionCall = 0;
    when(() => host.writerGenerate(any())).thenAnswer((inv) async {
      final r = inv.positionalArguments.single as WriterRequestMessage;
      if (_isRewrite(r)) {
        return WriterResultMessage(status: 'ok', text: versionCall++ == 0 ? clearer : shorter, millis: 1);
      }
      if (_isFix(r)) {
        if (view == WriterView.error) return WriterResultMessage(status: 'failed', text: '', millis: 1);
        if (view == WriterView.looksGood) return WriterResultMessage(status: 'ok', text: text, millis: 1);
        return WriterResultMessage(status: 'ok', text: fixed, millis: 1);
      }
      return WriterResultMessage(status: 'failed', text: '', millis: 1);
    });
    final c = WriterController(
      host: host,
      editor: FakeEditor(text: view == WriterView.empty ? '' : text),
      info: _info(view == WriterView.noPack ? WriterAvailability.noPack : WriterAvailability.ready),
    );
    await c.start();
    for (var i = 0; i < 40; i++) {
      await Future<void>.value();
    }
    expect(c.view, view);
    return c;
  }

  for (final view in WriterView.values) {
    if (view == WriterView.working) continue;
    testWidgets('$view fits every size', (tester) async {
      disableAnimationsForTest(tester);
      final c = await controllerIn(view);
      addTearDown(c.dispose);
      if (view == WriterView.result) expect(c.alternatives, hasLength(6), reason: 'the fix and five styles');
      for (final brightness in Brightness.values) {
        for (final size in _sizes) {
          await tester.pumpWidget(_panel(c, size, brightness));
          expect(tester.takeException(), isNull, reason: '$view at $size in ${brightness.name}');
        }
      }
    });
  }

  for (final (name, store, pending) in [
    ('Download and Import', false, false),
    ('Import and Download again', false, true),
    ('Get pack (the store delivers it)', true, false),
  ]) {
    testWidgets('no pack with $name fits every size', (tester) async {
      disableAnimationsForTest(tester);
      final c = await controllerIn(WriterView.noPack);
      addTearDown(c.dispose);
      final packs = _getter(store: store, pending: pending);
      addTearDown(packs.dispose);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      for (final brightness in Brightness.values) {
        for (final size in _sizes) {
          await tester.pumpWidget(_panel(c, size, brightness, packs: packs));
          expect(tester.takeException(), isNull, reason: '$name at $size in ${brightness.name}');
        }
      }
    });
  }

  testWidgets('the checking view fits every size', (tester) async {
    disableAnimationsForTest(tester);
    final host = MockImeHost();
    when(() => host.writerStop()).thenAnswer((_) async {});
    when(() => host.writerRelease()).thenAnswer((_) async {});
    final c = WriterController(
      host: host,
      editor: FakeEditor(text: _typed),
      info: _info(WriterAvailability.ready),
    );
    addTearDown(c.dispose);
    // Not started: the controller begins in the working view.
    expect(c.view, WriterView.working);
    for (final size in _sizes) {
      await tester.pumpWidget(_panel(c, size, Brightness.dark));
      expect(tester.takeException(), isNull, reason: 'at $size');
    }
  });

  testWidgets('the "Writing..." cards fit every size', (tester) async {
    disableAnimationsForTest(tester);
    final host = MockImeHost();
    when(() => host.writerStop()).thenAnswer((_) async {});
    when(() => host.writerRelease()).thenAnswer((_) async {});
    final hold = Completer<WriterResultMessage>();
    when(() => host.writerGenerate(any())).thenAnswer((inv) {
      final r = inv.positionalArguments.single as WriterRequestMessage;
      if (_isFix(r)) return Future.value(WriterResultMessage(status: 'ok', text: _fixed, millis: 1));
      return _isRewrite(r) ? hold.future : Future.value(WriterResultMessage(status: 'ok', text: '', millis: 1));
    });
    final c = WriterController(
      host: host,
      editor: FakeEditor(text: _typed),
      info: _info(WriterAvailability.ready),
    );
    addTearDown(c.dispose);
    // The first style is being made and never answers; the other four wait behind it.
    unawaited(c.start());
    for (var i = 0; i < 40; i++) {
      await Future<void>.value();
    }
    expect(c.view, WriterView.result);
    expect(c.alternatives, hasLength(1));
    expect(c.styleState(WriterStyle.professional), WriterStyleState.working);
    expect(c.styleState(WriterStyle.shorter), WriterStyleState.idle);
    expect(c.stylesQueued, isTrue);
    for (final brightness in Brightness.values) {
      for (final size in _sizes) {
        await tester.pumpWidget(_panel(c, size, brightness));
        expect(tester.takeException(), isNull, reason: 'loading at $size in ${brightness.name}');
      }
    }
    hold.complete(WriterResultMessage(status: 'ok', text: '', millis: 1));
  });

  testWidgets('the cards with no good version (tap to try again) fit every size', (tester) async {
    disableAnimationsForTest(tester);
    final host = MockImeHost();
    when(() => host.writerStop()).thenAnswer((_) async {});
    when(() => host.writerRelease()).thenAnswer((_) async {});
    when(() => host.writerGenerate(any())).thenAnswer((inv) async {
      final r = inv.positionalArguments.single as WriterRequestMessage;
      return WriterResultMessage(status: 'ok', text: _isFix(r) ? _fixed : '', millis: 1);
    });
    final c = WriterController(
      host: host,
      editor: FakeEditor(text: _typed),
      info: _info(WriterAvailability.ready),
    );
    addTearDown(c.dispose);
    await c.start();
    expect(c.styles.map(c.styleState), everyElement(WriterStyleState.none));
    for (final brightness in Brightness.values) {
      for (final size in _sizes) {
        await tester.pumpWidget(_panel(c, size, brightness));
        expect(tester.takeException(), isNull, reason: 'retry cards at $size in ${brightness.name}');
      }
    }
  });

  testWidgets('long versions wrap or are cut, never overflow', (tester) async {
    disableAnimationsForTest(tester);
    const long =
        'i has went to the big market by the river yesterday and buyed some apple and some pears and a lot of '
        'other things that we was needing for the party we are having on the weekend with all of our friends';
    final c = await controllerIn(
      WriterView.result,
      text: long,
      fixed:
          'I went to the big market by the river yesterday and bought some apples and some pears and a lot of '
          'other things that we were needing for the party we are having on the weekend with all of our friends.',
      clearer:
          'Yesterday I went to the big market by the river and bought apples, pears and many other things we '
          'needed for the party this weekend with all of our friends.',
      shorter: 'I bought apples, pears and other things for the weekend party yesterday, and all our friends had fun.',
    );
    addTearDown(c.dispose);
    expect(c.alternatives, hasLength(6));
    for (final size in _sizes) {
      await tester.pumpWidget(_panel(c, size, Brightness.light));
      expect(tester.takeException(), isNull, reason: 'at $size');
    }
  });
}
