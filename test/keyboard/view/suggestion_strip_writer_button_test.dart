// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Writing help (sparkles) button at the right end of the suggestion strip: shown after the three suggestions,
// hidden when writing help is off and in password fields, and the toolbar keeps its own writer button.
import 'package:booboard/src/core/input_field_info.dart';
import 'package:booboard/src/engine/contracts.dart';
import 'package:booboard/src/keyboard/input/input_controller.dart';
import 'package:booboard/src/keyboard/panels/keyboard_panel.dart' show StripChip;
import 'package:booboard/src/keyboard/view/keyboard_hooks.dart';
import 'package:booboard/src/keyboard/view/suggestion_strip.dart';
import 'package:booboard/src/theme/keyboard_theme_data.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart' show SemanticsFlag;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Icons;

const double _width = 360;

const _threeWords = SuggestionBarState(
  suggestions: [
    Suggestion('hello', kind: SuggestionKind.prediction),
    Suggestion('help', kind: SuggestionKind.prediction),
    Suggestion('hell', kind: SuggestionKind.prediction),
  ],
);

const _passwordField = InputFieldInfo(
  inputType: AndroidInputType.classText | AndroidInputType.textVariationPassword,
  imeOptions: AndroidImeOptions.actionUnspecified,
);

void main() {
  Future<void> pumpStrip(
    WidgetTester tester, {
    SuggestionBarState bar = _threeWords,
    InputFieldInfo field = InputFieldInfo.plainText,
    KeyboardHooks? hooks,
    ValueListenable<List<StripChip>>? chips,
  }) {
    return tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _width,
            child: SuggestionStrip(
              theme: KeyboardThemeData.fallback(Brightness.light),
              bar: ValueNotifier<SuggestionBarState>(bar),
              field: field,
              suggestionsEnabled: true,
              incognito: false,
              onPick: (_) {},
              onOpenSettings: () {},
              hooks: hooks ?? KeyboardHooks(onWriter: () {}),
              chips: chips,
            ),
          ),
        ),
      ),
    );
  }

  final sparkles = find.byIcon(Icons.auto_awesome);

  testWidgets('shows at the right end after the three suggestions and calls onWriter', (tester) async {
    var taps = 0;
    await pumpStrip(tester, hooks: KeyboardHooks(onWriter: () => taps++));
    expect(sparkles, findsOneWidget);
    expect(find.text('hello'), findsOneWidget);
    final centre = tester.getCenter(sparkles);
    expect(centre.dx, greaterThan(_width - SuggestionStrip.toggleWidth));
    expect(centre.dx, lessThan(_width));
    // After the right-hand suggestion, not before it.
    expect(centre.dx, greaterThan(tester.getCenter(find.text('hell')).dx));
    await tester.tap(sparkles);
    expect(taps, 1);
  });

  testWidgets('keeps the three suggestions centred (as wide as the toggle at the left)', (tester) async {
    await pumpStrip(tester);
    final left = tester.getCenter(find.byIcon(Icons.apps));
    final right = tester.getCenter(sparkles);
    expect(left.dx + right.dx, closeTo(_width, 1));
    expect(tester.getCenter(find.text('hello')).dx, closeTo(_width / 2, 1));
  });

  testWidgets('has the label Writing help and is a button', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpStrip(tester);
    final node = tester.getSemantics(find.bySemanticsLabel('Writing help'));
    // ignore: deprecated_member_use
    expect(node.hasFlag(SemanticsFlag.isButton), isTrue);
    handle.dispose();
  });

  testWidgets('shows beside the chips when chips replace the suggestions', (tester) async {
    var taps = 0;
    final chips = ValueNotifier<List<StripChip>>([StripChip(id: 'clipboard.recent', label: 'Paste', onTap: () {})]);
    await pumpStrip(
      tester,
      bar: SuggestionBarState.empty,
      chips: chips,
      hooks: KeyboardHooks(onWriter: () => taps++),
    );
    expect(find.text('Paste'), findsOneWidget);
    expect(sparkles, findsOneWidget);
    expect(tester.getCenter(sparkles).dx, greaterThan(_width - SuggestionStrip.toggleWidth));
    await tester.tap(sparkles);
    expect(taps, 1);
  });

  testWidgets('is hidden when writing help is not available, and comes back when it is', (tester) async {
    final available = ValueNotifier<bool>(false);
    await pumpStrip(
      tester,
      hooks: KeyboardHooks(onWriter: () {}, writerAvailable: available),
    );
    expect(find.text('hello'), findsOneWidget);
    expect(sparkles, findsNothing);
    available.value = true;
    await tester.pump();
    expect(sparkles, findsOneWidget);
    available.value = false;
    await tester.pump();
    expect(sparkles, findsNothing);
  });

  testWidgets('is hidden when there is no writer hook', (tester) async {
    await pumpStrip(tester, hooks: const KeyboardHooks());
    expect(find.text('hello'), findsOneWidget);
    expect(sparkles, findsNothing);
  });

  testWidgets('is hidden in a password field (only the toolbar shows there)', (tester) async {
    await pumpStrip(tester, field: _passwordField);
    expect(find.text('hello'), findsNothing);
    // The toolbar button stays, greyed out with its lock, and is the only sparkles on screen.
    expect(sparkles, findsOneWidget);
    expect(find.byIcon(Icons.lock), findsOneWidget);
    expect(tester.getCenter(sparkles).dx, lessThan(_width - SuggestionStrip.toggleWidth));
  });

  testWidgets('the toolbar still has its own writer button, and no second one at the right end', (tester) async {
    var taps = 0;
    await pumpStrip(tester, hooks: KeyboardHooks(onWriter: () => taps++));
    await tester.tap(find.byIcon(Icons.apps));
    await tester.pump();
    expect(find.text('hello'), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(sparkles, findsOneWidget);
    await tester.tap(sparkles);
    expect(taps, 1);
  });

  testWidgets('the toolbar shown with nothing to suggest has a single writer button', (tester) async {
    await pumpStrip(tester, bar: SuggestionBarState.empty);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(sparkles, findsOneWidget);
  });
}
