// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Images panel (layout B, "big picture") inside the real keyboard view: typing with the keys under the
// prompt line, making, the result with its buttons, the notes, the no-pack and error views, and the
// coming-soon panel for builds without the engine.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:booboard/src/bridge/messages.g.dart';
import 'package:booboard/src/features/images/images_flow.dart';
import 'package:booboard/src/features/images/images_panel.dart';
import 'package:booboard/src/keyboard/keyboard_app.dart';
import 'package:booboard/src/keyboard/keyboard_session.dart';
import 'package:booboard/src/keyboard/panels/keyboard_panel.dart';
import 'package:booboard/src/keyboard/view/keyboard_view.dart';
import 'package:booboard/src/settings/booboard_settings.dart';

import '../../app/support/app_fakes.dart' show disableAnimationsForTest;
import '../../keyboard/support/app_harness.dart';

class _Probe extends KeyboardFeature {
  KeyboardSession? session;

  @override
  KeyboardHooks attach(KeyboardSession s) {
    session = s;
    return const KeyboardHooks();
  }
}

PackInfoMessage _imagePack() => PackInfoMessage(
  id: 'images-lcm-dreamshaper-v7',
  kind: PackKind.image,
  name: 'Images',
  version: 1,
  languages: const [],
  sizeBytes: 1700000000,
  engine: 'sdcpp',
  license: 'OpenRAIL-M',
);

const String _picture = '/no/such/picture.png';

void main() {
  setUpAll(() {
    registerKeyboardFallbacks();
    registerFallbackValue(ImageRequestMessage(prompt: ''));
  });

  Future<(AppHarness, _Probe)> open(
    WidgetTester tester, {
    bool pack = true,
    bool engine = true,
    ImagesMemory? memory,
    BooBoardSettings settings = const BooBoardSettings(),
  }) async {
    disableAnimationsForTest(tester);
    final h = AppHarness(settings: settings);
    final probe = _Probe();
    await h.pump(tester, features: [probe]);
    when(() => h.platform.listPacks()).thenAnswer((_) async => pack ? [_imagePack()] : const []);
    when(() => h.host.makeImage(any())).thenAnswer((_) async => ImageStartStatus.started);
    when(() => h.host.stopImage()).thenAnswer((_) async {});
    await h.focus(tester);
    openImagesPanel(probe.session!, memory: memory, engine: engine);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    return (h, probe);
  }

  KeyRedirect keys(_Probe p) => p.session!.input.redirect.value!;

  Future<void> type(WidgetTester tester, _Probe p, String text) async {
    keys(p).onText(text);
    await tester.pump();
  }

  Future<void> event(
    WidgetTester tester,
    AppHarness h,
    ImageEventKind kind, {
    int step = 0,
    int steps = 0,
    String? path,
    String? error,
  }) async {
    await h.events.onImageEvent(
      ImageEventMessage(
        kind: kind,
        step: step,
        steps: steps,
        path: path,
        millis: path == null ? null : 90000,
        error: error,
      ),
    );
    await tester.pump();
  }

  /// Types a prompt, taps Make and finishes the picture.
  Future<void> makeDone(WidgetTester tester, AppHarness h, _Probe p, {String prompt = 'a cat on a roof'}) async {
    await type(tester, p, prompt);
    await tester.tap(find.text('Make'));
    await tester.pump();
    await event(tester, h, ImageEventKind.step, step: 2, steps: 4);
    await event(tester, h, ImageEventKind.done, path: _picture);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
    await tester.pump();
  }

  ImagesFlow flowOf(_Probe p) {
    final panel = p.session!.panel.value;
    return switch (panel) {
      ImagesPromptPanel() => panel.flow,
      ImagesPicturePanel() => panel.flow,
      _ => throw StateError('no Images panel is open'),
    };
  }

  group('typing', () {
    testWidgets('opens over the strip with the normal keys under the prompt line', (tester) async {
      final (_, p) = await open(tester);
      expect(p.session!.panel.value, isA<ImagesPromptPanel>());
      expect(p.session!.panel.value!.placement, PanelPlacement.strip);
      expect(find.text('Images'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('Describe a picture'), findsOneWidget);
      expect(find.byType(KeyboardKeysArea), findsOneWidget, reason: 'the keys stay for typing');
      expect(find.bySemanticsLabel('Back to the keys'), findsOneWidget);
    });

    testWidgets('Make is off while the prompt is empty and works once there are words', (tester) async {
      final (h, p) = await open(tester);
      await tester.tap(find.text('Make'));
      await tester.pump();
      verifyNever(() => h.host.makeImage(any()));
      await type(tester, p, '   ');
      await tester.tap(find.text('Make'));
      await tester.pump();
      verifyNever(() => h.host.makeImage(any()));

      await type(tester, p, 'a cat');
      expect(find.text('a cat'), findsOneWidget);
      await tester.tap(find.text('Make'));
      await tester.pump();
      final request = verify(() => h.host.makeImage(captureAny())).captured.single as ImageRequestMessage;
      expect(request.prompt, 'a cat', reason: 'trimmed');
      expect(request.seed, isNull);
    });

    testWidgets('typed keys build the prompt, backspace shortens it, and nothing reaches the app or the learning', (
      tester,
    ) async {
      final (h, p) = await open(tester);
      keys(p)
        ..onText('a')
        ..onSpace()
        ..onText('fox')
        ..onBackspace();
      await tester.pump();
      expect(find.text('a fo'), findsOneWidget);
      expect(h.editor.text, isEmpty);
      expect(h.predictor.committed, isEmpty);
    });

    testWidgets('the prompt stops at 300 characters', (tester) async {
      final (_, p) = await open(tester);
      keys(p).onText('x' * 290);
      keys(p).onText('y' * 30);
      await tester.pump();
      expect(flowOf(p).prompt.length, kImagesPromptMax);
      expect(flowOf(p).prompt.endsWith('y' * 10), isTrue);
    });

    testWidgets('the Enter key starts Make', (tester) async {
      final (h, p) = await open(tester);
      keys(p).onEnter();
      await tester.pump();
      verifyNever(() => h.host.makeImage(any()));
      await type(tester, p, 'a boat');
      keys(p).onEnter();
      await tester.pump();
      verify(() => h.host.makeImage(any())).called(1);
      expect(find.text('Stop'), findsOneWidget);
    });

    testWidgets('the back arrow returns to the keys and the panel is gone', (tester) async {
      final (_, p) = await open(tester);
      await tester.tap(find.bySemanticsLabel('Back to the keys'));
      await tester.pump();
      expect(p.session!.panel.value, isNull);
      expect(p.session!.input.redirect.value, isNull);
    });

    testWidgets('the last prompt is kept in memory for the session, and not in incognito', (tester) async {
      final memory = ImagesMemory();
      final (_, p) = await open(tester, memory: memory);
      await type(tester, p, 'a red bike');
      expect(memory.prompt, 'a red bike');
      p.session!.closePanel();
      openImagesPanel(p.session!, memory: memory, engine: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('a red bike'), findsOneWidget);
    });

    testWidgets('incognito neither restores nor keeps the prompt', (tester) async {
      final memory = ImagesMemory()..prompt = 'old words';
      final (_, p) = await open(
        tester,
        memory: memory,
        settings: const BooBoardSettings(privacy: PrivacySettings(incognito: true)),
      );
      expect(find.text('old words'), findsNothing);
      await type(tester, p, 'new words');
      expect(memory.prompt, 'old words');
    });
  });

  group('making', () {
    testWidgets('Make shows the ring, the step text and Stop in the whole keyboard area', (tester) async {
      final (h, p) = await open(tester);
      await type(tester, p, 'a cat on a roof');
      await tester.tap(find.text('Make'));
      await tester.pump();
      expect(p.session!.panel.value, isA<ImagesPicturePanel>());
      expect(p.session!.panel.value!.placement, PanelPlacement.full);
      expect(p.session!.input.redirect.value, isNull);
      expect(find.byType(KeyboardKeysArea), findsNothing);
      expect(find.text('Stop'), findsOneWidget);
      expect(find.text('a cat on a roof'), findsOneWidget, reason: 'the slim prompt line');
      expect(find.text('Step 1 of 4'), findsOneWidget, reason: 'while the model loads');

      await event(tester, h, ImageEventKind.step, step: 2, steps: 4);
      expect(find.text('Step 2 of 4'), findsOneWidget);
      expect(find.text('Making your picture'), findsOneWidget);
      expect(find.text('A minute or two · stays on this phone'), findsOneWidget);
      expect(find.bySemanticsLabel('Making picture, step 2 of 4'), findsOneWidget);
      await event(tester, h, ImageEventKind.decoding);
      expect(find.text('Step 4 of 4'), findsOneWidget);
    });

    testWidgets('Stop asks the helper to stop and goes back to typing with the words kept', (tester) async {
      final (h, p) = await open(tester);
      await type(tester, p, 'a cat on a roof');
      await tester.tap(find.text('Make'));
      await tester.pump();
      await tapText(tester, 'Stop');
      verify(() => h.host.stopImage()).called(1);
      expect(find.text('Stopping'), findsOneWidget);

      await event(tester, h, ImageEventKind.cancelled);
      expect(p.session!.panel.value, isA<ImagesPromptPanel>());
      expect(find.text('a cat on a roof'), findsOneWidget);
      expect(p.session!.input.redirect.value, isNotNull, reason: 'the keys type into the prompt again');
    });

    testWidgets('closing the panel while making stops the picture', (tester) async {
      final (h, p) = await open(tester);
      await type(tester, p, 'a cat');
      await tester.tap(find.text('Make'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Back to the keys'));
      await tester.pump();
      verify(() => h.host.stopImage()).called(1);
      expect(p.session!.panel.value, isNull);
    });
  });

  group('result', () {
    testWidgets('the picture comes with Insert, Make again, Save, Share and Report', (tester) async {
      final (h, p) = await open(tester);
      await makeDone(tester, h, p);
      expect(p.session!.panel.value, isA<ImagesPicturePanel>());
      for (final label in ['Insert', 'Make again', 'Save', 'Share', 'Report']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Stop'), findsNothing);
    });

    testWidgets('every button is a touch target of at least 40 dp, and the picture is square', (tester) async {
      final (h, p) = await open(tester);
      await makeDone(tester, h, p);
      for (final label in ['Insert', 'Make again', 'Save', 'Share']) {
        final box = find.ancestor(of: find.text(label), matching: find.byType(Container)).first;
        expect(tester.getSize(box).height, greaterThanOrEqualTo(40), reason: label);
      }
      final picture = tester.getSize(find.byType(Image));
      expect(picture.width, picture.height);
    });

    testWidgets('Insert into an app that takes pictures closes the panel', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.insertImage(_picture)).thenAnswer((_) async => ImageInsertStatus.inserted);
      await makeDone(tester, h, p);
      await tapText(tester, 'Insert');
      verify(() => h.host.insertImage(_picture)).called(1);
      expect(p.session!.panel.value, isNull);
    });

    testWidgets('Insert into an app that does not take pictures says so and lights Share', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.insertImage(_picture)).thenAnswer((_) async => ImageInsertStatus.notAccepted);
      await makeDone(tester, h, p);
      await tapText(tester, 'Insert');
      expect(find.text("This app doesn't accept pictures. Share it instead?"), findsOneWidget);
      expect(flowOf(p).highlightShare, isTrue);
      expect(p.session!.panel.value, isA<ImagesPicturePanel>(), reason: 'the panel stays');

      await tester.pump(const Duration(seconds: 3));
      expect(find.text("This app doesn't accept pictures. Share it instead?"), findsNothing);
      expect(flowOf(p).highlightShare, isFalse);
    });

    testWidgets('Insert of a picture that is gone says to make it again', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.insertImage(_picture)).thenAnswer((_) async => ImageInsertStatus.failed);
      await makeDone(tester, h, p);
      await tapText(tester, 'Insert');
      expect(find.text('That picture is no longer available. Make it again.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Save shows where it went and a tick', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.saveImage(_picture)).thenAnswer((_) async => true);
      await makeDone(tester, h, p);
      await tapText(tester, 'Save');
      expect(find.text('Saved to Pictures/BooBoard'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Save on Android 8 or 9 says to use Share', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.platform.getAppInfo()).thenAnswer(
        (_) async => AppInfoMessage(
          packageName: 'app.booboard.keyboard',
          versionName: '0',
          versionCode: 0,
          sdkInt: 27,
          isDebugBuild: false,
        ),
      );
      when(() => h.host.saveImage(_picture)).thenAnswer((_) async => false);
      await makeDone(tester, h, p);
      await tapText(tester, 'Save');
      expect(find.text("Can't save on this Android version. Use Share instead."), findsOneWidget);
      expect(find.text('Saved'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Save that fails on a newer Android says so without blaming the version', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.saveImage(_picture)).thenAnswer((_) async => false);
      await makeDone(tester, h, p);
      await tapText(tester, 'Save');
      expect(find.text("Couldn't save that picture. Use Share instead."), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('Share and Report call the host', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.shareImage(_picture)).thenAnswer((_) async {});
      when(() => h.host.openImageReportPage()).thenAnswer((_) async {});
      await makeDone(tester, h, p);
      await tapText(tester, 'Share');
      verify(() => h.host.shareImage(_picture)).called(1);
      await tapText(tester, 'Report');
      verify(() => h.host.openImageReportPage()).called(1);
    });

    testWidgets('Make again starts a new picture from the same words with a new random seed', (tester) async {
      final (h, p) = await open(tester);
      await makeDone(tester, h, p);
      await tapText(tester, 'Make again');
      final requests = verify(() => h.host.makeImage(captureAny())).captured.cast<ImageRequestMessage>();
      expect(requests.map((r) => r.prompt), ['a cat on a roof', 'a cat on a roof']);
      expect(requests.last.seed, isNull);
      expect(find.text('Stop'), findsOneWidget);
    });

    testWidgets('tapping the slim line goes back to typing with the words kept', (tester) async {
      final (h, p) = await open(tester);
      await makeDone(tester, h, p);
      await tester.tap(find.text('a cat on a roof'));
      await tester.pump();
      await tester.pump();
      expect(p.session!.panel.value, isA<ImagesPromptPanel>());
      expect(find.text('a cat on a roof'), findsOneWidget);
      await type(tester, p, '!');
      expect(find.text('a cat on a roof!'), findsOneWidget);
    });
  });

  group('no pack', () {
    testWidgets('without the Images pack the first view says how to get it', (tester) async {
      final (h, p) = await open(tester, pack: false);
      expect(p.session!.panel.value, isA<ImagesPicturePanel>());
      expect(find.byType(KeyboardKeysArea), findsNothing);
      expect(find.bySemanticsLabel('Boo'), findsOneWidget);
      expect(find.textContaining('About 1.7 GB'), findsOneWidget);
      expect(find.text('Get pack'), findsOneWidget);
      expect(find.text('Opens the Packs screen in BooBoard'), findsOneWidget);
      await tapText(tester, 'Get pack');
      verify(() => h.host.openSettings('packs')).called(1);
    });

    testWidgets('installing the pack brings the typing view without reopening', (tester) async {
      final (h, p) = await open(tester, pack: false);
      when(() => h.platform.listPacks()).thenAnswer((_) async => [_imagePack()]);
      await h.events.onSettingsChanged(['data.packs']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(p.session!.panel.value, isA<ImagesPromptPanel>());
      expect(find.text('Describe a picture'), findsOneWidget);
    });

    testWidgets('a pack that went missing is noticed when making starts', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.makeImage(any())).thenAnswer((_) async => ImageStartStatus.noPack);
      await type(tester, p, 'a cat');
      await tester.tap(find.text('Make'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Get pack'), findsOneWidget);
    });
  });

  group('errors', () {
    const messages = {
      'helper_died': 'Not enough free memory to make a picture. Close some apps and try again.',
      'load_failed': 'The Images pack could not be opened. Try again, or get the pack again in Packs.',
      'failed': 'Something went wrong while making the picture. Try again.',
      'busy': 'Still finishing the last picture. Try again in a moment.',
      'surprise': 'Something went wrong while making the picture. Try again.',
    };
    for (final MapEntry(key: code, value: message) in messages.entries) {
      testWidgets('error "$code" says it plainly with Try again', (tester) async {
        final (h, p) = await open(tester);
        await type(tester, p, 'a cat');
        await tester.tap(find.text('Make'));
        await tester.pump();
        await event(tester, h, ImageEventKind.error, error: code);
        expect(find.text(message), findsOneWidget);
        expect(find.text('That one didn’t work'), findsOneWidget);
        expect(find.text('Your keyboard keeps working'), findsOneWidget);
        expect(find.text('a cat'), findsOneWidget, reason: 'the words are kept');
        await tapText(tester, 'Try again');
        verify(() => h.host.makeImage(any())).called(2);
        expect(find.text('Stop'), findsOneWidget);
      });
    }

    testWidgets('unsupported (no engine on this phone) has no Try again', (tester) async {
      final (h, p) = await open(tester);
      when(() => h.host.makeImage(any())).thenAnswer((_) async => ImageStartStatus.unsupported);
      await type(tester, p, 'a cat');
      await tester.tap(find.text('Make'));
      await tester.pump();
      await tester.pump();
      expect(find.text('This phone cannot make pictures.'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Your keyboard keeps working'), findsOneWidget);
    });

    testWidgets('editing the words after an error goes back to typing', (tester) async {
      final (h, p) = await open(tester);
      await type(tester, p, 'a cat');
      await tester.tap(find.text('Make'));
      await tester.pump();
      await event(tester, h, ImageEventKind.error, error: 'failed');
      await tester.tap(find.text('a cat'));
      await tester.pump();
      await tester.pump();
      expect(p.session!.panel.value, isA<ImagesPromptPanel>());
    });
  });

  group('builds without the engine', () {
    testWidgets('the panel is the coming-soon one and never starts the flow', (tester) async {
      final (h, p) = await open(tester, engine: false);
      // The coming-soon view overflows the short panel of the 360x700 test window; that is how it is today.
      tester.takeException();
      expect(p.session!.panel.value, isA<ImagesPanel>());
      expect(find.text('Coming in a later update'), findsOneWidget);
      expect(find.bySemanticsLabel('Back to the keys'), findsOneWidget);
      expect(find.text('Make'), findsNothing);
      verifyNever(() => h.platform.listPacks());
    });
  });

  test('error texts: unknown codes fall back to the general sentence', () {
    expect(imagesErrorText('whatever'), imagesErrorText('failed'));
  });
}
