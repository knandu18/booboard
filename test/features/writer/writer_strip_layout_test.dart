// SPDX-License-Identifier: GPL-3.0-or-later
//
// Every view of the writing strip, at the smallest and the biggest heights the keyboard can give it (key rows at 70%
// and at 150% height, landscape) and at narrow and wide widths, in both brightnesses: nothing overflows.
import 'package:booboard/src/bridge/messages.g.dart';
import 'package:booboard/src/features/writer/writer_controller.dart';
import 'package:booboard/src/features/writer/writer_panel.dart';
import 'package:booboard/src/theme/keyboard_theme_data.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../app/support/app_fakes.dart' show disableAnimationsForTest;
import '../../keyboard/support/app_harness.dart' show MockImeHost;
import '../../support/fake_editor.dart';

const String _typed = 'i has went to the store yesterday and buyed some apple and then we was going home';
const String _fixed = 'I went to the store yesterday and bought some apples and then we were going home.';

WriterInfoMessage _info(WriterAvailability a) =>
    WriterInfoMessage(availability: a, template: 'chatml_nothink', bos: '', modelName: 'x');

void main() {
  setUpAll(() {
    registerFallbackValue(
      WriterRequestMessage(cachePrefix: '', prompt: '', maxTokens: 1, temperature: 0, seed: 0, stopAtNewline: true),
    );
  });

  Future<WriterController> controllerIn(WriterView view, {String ideas = 'for the pie.'}) async {
    final host = MockImeHost();
    when(() => host.writerStop()).thenAnswer((_) async {});
    when(() => host.writerRelease()).thenAnswer((_) async {});
    when(() => host.writerGenerate(any())).thenAnswer((inv) async {
      final r = inv.positionalArguments.single as WriterRequestMessage;
      if (r.cachePrefix.isNotEmpty) {
        if (view == WriterView.error) return WriterResultMessage(status: 'failed', text: '', millis: 1);
        if (view == WriterView.looksGood) return WriterResultMessage(status: 'ok', text: _typed, millis: 1);
        return WriterResultMessage(status: 'ok', text: _fixed, millis: 1);
      }
      return WriterResultMessage(status: 'ok', text: ideas, millis: 1);
    });
    final c = WriterController(
      host: host,
      editor: FakeEditor(text: view == WriterView.empty ? '' : _typed),
      info: _info(view == WriterView.noPack ? WriterAvailability.noPack : WriterAvailability.ready),
    );
    await c.start();
    for (var i = 0; i < 12; i++) {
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
      for (final brightness in Brightness.values) {
        for (final size in const [
          Size(320, 91),
          Size(360, 91),
          Size(360, 111),
          Size(411, 124),
          Size(700, 97),
          Size(360, 160),
        ]) {
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                alignment: Alignment.topLeft,
                child: WriterStrip(
                  controller: c,
                  theme: KeyboardThemeData.fallback(brightness),
                  size: size,
                  onClose: () {},
                  onGetPack: () {},
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull, reason: '$view at $size in ${brightness.name}');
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
    for (final size in const [Size(320, 91), Size(360, 111), Size(700, 97)]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: WriterStrip(
              controller: c,
              theme: KeyboardThemeData.fallback(Brightness.dark),
              size: size,
              onClose: () {},
              onGetPack: () {},
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: 'at $size');
    }
  });

  testWidgets('long ideas are cut with dots, never overflow', (tester) async {
    disableAnimationsForTest(tester);
    final c = await controllerIn(WriterView.result, ideas: 'and then we all went to the big market by the river.');
    addTearDown(c.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: WriterStrip(
            controller: c,
            theme: KeyboardThemeData.fallback(Brightness.light),
            size: const Size(320, 91),
            onClose: () {},
            onGetPack: () {},
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
