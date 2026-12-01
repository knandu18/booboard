// SPDX-License-Identifier: GPL-3.0-or-later
//
// The mic follows the voice pack: it is re-read each time the keyboard window is shown, a failed read keeps the
// last good answer and is retried, and a pack change event updates it. Only English keyboards show the mic.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:booboard/src/bridge/messages.g.dart';
import 'package:booboard/src/core/data_sections.dart';
import 'package:booboard/src/features/voice/voice_controller.dart';
import 'package:booboard/src/features/voice/voice_feature.dart';
import 'package:booboard/src/settings/booboard_settings.dart';

import '../../keyboard/support/app_harness.dart';

void main() {
  setUpAll(registerKeyboardFallbacks);

  // The shape of the signed release pack: kind voice, languages ['en'].
  final parakeet = PackInfoMessage(
    id: 'voice-parakeet-en',
    kind: PackKind.voice,
    name: 'Parakeet English',
    version: 1,
    languages: const ['en'],
    sizeBytes: 660000000,
    engine: 'sherpa-onnx-nemo-transducer',
    license: 'CC-BY-4.0',
  );

  PackInfoMessage translation() => PackInfoMessage(
    id: 'translate-en-es',
    kind: PackKind.translation,
    name: 'English to Spanish',
    version: 1,
    languages: const ['en', 'es'],
    sizeBytes: 1,
    engine: 'opus-mt-onnx',
    license: 'CC-BY-4.0',
  );

  Finder mic() => find.bySemanticsLabel('Voice typing');

  Future<void> showToolbar(WidgetTester tester) async {
    final toggle = find.bySemanticsLabel(RegExp('Show toolbar'));
    if (toggle.evaluate().isNotEmpty) {
      await tester.tap(toggle);
      await tester.pump();
    }
  }

  Future<void> showWindow(AppHarness h, WidgetTester tester) async {
    await h.events.onWindowHidden();
    await h.events.onWindowShown();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
  }

  Future<AppHarness> start(WidgetTester tester, {BooBoardSettings? settings}) async {
    final h = settings == null ? AppHarness() : AppHarness(settings: settings);
    return h;
  }

  testWidgets('a pack installed after attach shows the mic the next time the window is shown', (tester) async {
    final h = await start(tester);
    var packs = <PackInfoMessage>[];
    when(() => h.platform.listPacks()).thenAnswer((_) async => packs);
    await h.pump(tester, features: [createVoiceFeature()]);
    await h.focus(tester);
    await showToolbar(tester);
    expect(mic(), findsNothing);

    packs = [parakeet]; // installed without any pack event reaching the keyboard
    await showWindow(h, tester);

    expect(mic(), findsOneWidget);
    verify(() => h.platform.listPacks()).called(2);
  });

  testWidgets('showing the window while a read runs does not start a second read', (tester) async {
    final h = await start(tester);
    when(() => h.platform.listPacks()).thenAnswer((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return [parakeet];
    });
    await h.pump(tester, features: [createVoiceFeature()]);
    await h.focus(tester);

    await showWindow(h, tester); // the attach read is still running
    await tester.pump(const Duration(milliseconds: 300));
    await showToolbar(tester);

    expect(mic(), findsOneWidget);
    verify(() => h.platform.listPacks()).called(1);
  });

  testWidgets('a read that throws once is retried and the mic appears', (tester) async {
    final h = await start(tester);
    var calls = 0;
    when(() => h.platform.listPacks()).thenAnswer((_) async {
      if (calls++ == 0) throw StateError('not ready');
      return [parakeet];
    });
    await h.pump(tester, features: [createVoiceFeature()]);
    await h.focus(tester);
    await showToolbar(tester);
    expect(mic(), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();

    expect(mic(), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('a failed read is also tried again the next time the window is shown', (tester) async {
    final h = await start(tester);
    var calls = 0;
    when(() => h.platform.listPacks()).thenAnswer((_) async {
      calls++;
      if (calls <= 2) throw StateError('not ready'); // the attach read and its one retry
      return [parakeet];
    });
    await h.pump(tester, features: [createVoiceFeature()]);
    await h.focus(tester);
    await showToolbar(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(mic(), findsNothing);
    expect(calls, 2);

    await showWindow(h, tester);

    expect(mic(), findsOneWidget);
    expect(calls, 3);
  });

  testWidgets('a read that throws after a good read keeps the mic', (tester) async {
    final h = await start(tester);
    var fail = false;
    var calls = 0;
    when(() => h.platform.listPacks()).thenAnswer((_) async {
      calls++;
      if (fail) throw StateError('io');
      return [parakeet];
    });
    await h.pump(tester, features: [createVoiceFeature()]);
    await h.focus(tester);
    await showToolbar(tester);
    expect(mic(), findsOneWidget);

    fail = true;
    await showWindow(h, tester);
    expect(mic(), findsOneWidget);
    await tester.pump(const Duration(seconds: 2)); // the one retry fails too
    await tester.pump(const Duration(seconds: 5)); // and nothing more is scheduled

    expect(mic(), findsOneWidget);
    expect(calls, 3);
  });

  testWidgets('removing the pack (a pack event) hides the mic', (tester) async {
    final h = await start(tester);
    var packs = [parakeet];
    when(() => h.platform.listPacks()).thenAnswer((_) async => packs);
    await h.pump(tester, features: [createVoiceFeature()]);
    await h.focus(tester);
    await showToolbar(tester);
    expect(mic(), findsOneWidget);

    packs = [translation()];
    await h.events.onSettingsChanged([DataSections.packs]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(mic(), findsNothing);
  });

  testWidgets('a pack event while a read runs lets the newest read win', (tester) async {
    final h = await start(tester);
    var calls = 0;
    when(() => h.platform.listPacks()).thenAnswer((_) async {
      final n = ++calls;
      // The first read is slow and stale (no pack); the second one is quick and sees the pack.
      await Future<void>.delayed(Duration(milliseconds: n == 1 ? 300 : 10));
      return n == 1 ? <PackInfoMessage>[] : [parakeet];
    });
    await h.pump(tester, features: [createVoiceFeature()]);
    await h.focus(tester);
    await h.events.onSettingsChanged([DataSections.packs]);
    await tester.pump(const Duration(milliseconds: 400));
    await showToolbar(tester);

    expect(mic(), findsOneWidget);
  });

  testWidgets('Hindi and Hinglish keyboards hide the mic even with the English pack', (tester) async {
    for (final hinglish in [false, true]) {
      final h = await start(
        tester,
        settings: BooBoardSettings(
          languages: LanguageSettings(enabled: const ['hi'], active: 'hi', hinglishOutput: hinglish),
        ),
      );
      when(() => h.platform.listPacks()).thenAnswer((_) async => [parakeet]);
      await h.pump(tester, features: [createVoiceFeature()]);
      await h.focus(tester);
      await showToolbar(tester);

      expect(mic(), findsNothing, reason: 'hinglishOutput=$hinglish');
      expect(find.bySemanticsLabel('Settings'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  test('the mic accepts the release pack manifest and every English language id', () {
    expect(hasEnglishVoicePack([parakeet]), isTrue);
    expect(hasEnglishVoicePack([translation()]), isFalse);
    expect(hasEnglishVoicePack(const []), isFalse);
    for (final id in ['en', 'en-US', 'en-IN', 'en-GB', 'EN', ' en ']) {
      expect(isVoiceLanguage(id), isTrue, reason: id);
      expect(
        voiceMicVisible(packs: [parakeet], language: id),
        isTrue,
        reason: id,
      );
    }
    for (final id in ['hi', 'hi-Latn', 'es', 'de', 'ent', 'english', '']) {
      expect(isVoiceLanguage(id), isFalse, reason: id);
      expect(
        voiceMicVisible(packs: [parakeet], language: id),
        isFalse,
        reason: id,
      );
    }
  });
}
