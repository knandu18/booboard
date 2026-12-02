// SPDX-License-Identifier: GPL-3.0-or-later
//
// Settings -> Model packs: an installed writer pack shows in its own "Writing help" group.
import 'package:booboard/src/app/l10n.dart';
import 'package:booboard/src/app/packs/packs_screen.dart';
import 'package:booboard/src/bridge/messages.g.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../app/support/app_fakes.dart';

PackInfoMessage _writer() => PackInfoMessage(
  id: 'writer-qwen35-0-8b', // the published pack's id, so its Download row is gone once installed
  kind: PackKind.writer,
  name: 'Writing help (Qwen3.5 0.8B)',
  version: 1,
  languages: const ['en'],
  sizeBytes: 600 * 1024 * 1024,
  engine: 'llama-gguf',
  license: 'Apache-2.0',
);

void main() {
  testWidgets('an installed writer pack is listed under Writing help', (tester) async {
    final f = AppFakes();
    when(() => f.platform.listPacks()).thenAnswer((_) async => [_writer()]);
    await pumpWithServices(
      tester,
      f.services,
      const MaterialApp(localizationsDelegates: booboardLocalizationsDelegates, home: PacksScreen()),
    );
    await tester.scrollUntilVisible(
      find.text('Writing help (Qwen3.5 0.8B)'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Writing help'), findsOneWidget);
    expect(find.textContaining('Apache-2.0'), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
  });

  testWidgets('without a writer pack there is no Writing help group', (tester) async {
    final f = AppFakes();
    when(() => f.platform.listPacks()).thenAnswer((_) async => const []);
    await pumpWithServices(
      tester,
      f.services,
      const MaterialApp(localizationsDelegates: booboardLocalizationsDelegates, home: PacksScreen()),
    );
    expect(find.text('Writing help'), findsNothing);
  });
}
