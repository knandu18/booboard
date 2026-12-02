// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Home Images page: a how-to with a Model packs button when this build makes pictures, "coming soon" without.
import 'package:booboard/src/app/app_services.dart';
import 'package:booboard/src/app/images/images_screen.dart';
import 'package:booboard/src/app/l10n.dart';
import 'package:booboard/src/app/routes.dart';
import 'package:booboard/src/app/shell/booboard_theme.dart';
import 'package:booboard/src/settings/booboard_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_fakes.dart';

Future<void> _pump(WidgetTester tester, {required bool engine}) async {
  disableAnimationsForTest(tester);
  final fakes = AppFakes(settings: const BooBoardSettings(languages: LanguageSettings(onboardingDone: true)));
  await tester.pumpWidget(
    AppScope(
      services: fakes.services,
      child: MaterialApp(
        localizationsDelegates: booboardLocalizationsDelegates,
        theme: booboardThemeData(booboardBrandScheme(Brightness.light)),
        routes: {BooBoardRoutes.packs: (_) => const Scaffold(body: Text('packs page'))},
        home: ImagesScreen(engine: engine),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('with the engine: three steps and a button to Model packs', (tester) async {
    await _pump(tester, engine: true);
    expect(find.text('Get the Images pack'), findsOneWidget);
    expect(find.text('Open Images in the keyboard'), findsOneWidget);
    expect(find.text('Type what you want, tap Make'), findsOneWidget);
    await tester.ensureVisible(find.text('Open Model packs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open Model packs'));
    await tester.pumpAndSettle();
    expect(find.text('packs page'), findsOneWidget);
  });

  testWidgets('without the engine: the coming-soon page, no pack button', (tester) async {
    await _pump(tester, engine: false);
    expect(find.text('Open Model packs'), findsNothing);
    expect(find.text('Get the Images pack'), findsNothing);
  });
}
