// SPDX-License-Identifier: GPL-3.0-or-later
//
// Model packs: after Download the row reminds the user that the saved file still has to be imported, with an
// Import button right on the row. The reminder survives a restart and goes away when the pack is installed.
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:booboard/src/app/app_services.dart';
import 'package:booboard/src/app/l10n.dart';
import 'package:booboard/src/app/packs/packs_screen.dart';
import 'package:booboard/src/bridge/messages.g.dart';
import 'package:booboard/src/packs/pack_catalog.dart';
import 'package:booboard/src/core/secure_blob_store.dart';
import 'package:booboard/src/settings/booboard_settings.dart';
import 'package:booboard/src/settings/settings_store.dart';

import '../support/app_fakes.dart';

const _voiceId = 'voice-parakeet-en';
const _hint = 'Downloaded? Tap Import to install it.';
const _why =
    "BooBoard can't install it by itself: it has no internet, so your browser downloads it and you import it here.";

PackInfoMessage _voice() => PackInfoMessage(
  id: _voiceId,
  kind: PackKind.voice,
  name: 'Parakeet English',
  version: 1,
  languages: const ['en'],
  sizeBytes: 74 * 1024 * 1024,
  engine: 'sherpa-onnx-nemo-transducer',
  license: 'CC-BY-4.0',
);

PackInfoMessage _translation() => PackInfoMessage(
  id: 'translate-en-es',
  kind: PackKind.translation,
  name: 'English → Spanish',
  version: 1,
  languages: const ['en', 'es'],
  sizeBytes: 110 * 1024 * 1024,
  engine: 'opus-mt-onnx',
  license: 'Apache-2.0',
);

/// Services over the fake host calls but a real in-memory settings store, so saved reminders stay saved.
AppServices _services(AppFakes f, SettingsStore store) =>
    AppServices(settings: store, secureStore: InMemorySecureBlobStore(), platform: f.platform, app: f.app);

Widget _screen() => const MaterialApp(localizationsDelegates: booboardLocalizationsDelegates, home: PacksScreen());

AppFakes _fakes() {
  final f = AppFakes();
  when(() => f.platform.listPacks()).thenAnswer((_) async => const []);
  when(() => f.app.openPackDownload(any())).thenAnswer((_) async {});
  return f;
}

Finder get _downloadButton => find.widgetWithText(TextButton, 'Download');

void main() {
  testWidgets('without a download there is no hint and no Import button on the rows', (tester) async {
    final f = _fakes();
    await pumpWithServices(tester, _services(f, SettingsStore.memory()), _screen());
    expect(find.text(_hint), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Import'), findsNothing);
    expect(_downloadButton, findsWidgets);
  });

  testWidgets('Download opens the browser, then the row shows the hint, the reason and an Import button', (
    tester,
  ) async {
    final f = _fakes();
    final store = SettingsStore.memory();
    await pumpWithServices(tester, _services(f, store), _screen());

    await tester.tap(_downloadButton.first);
    await tester.pumpAndSettle();

    verify(() => f.app.openPackDownload('voice-parakeet-en.boopack')).called(1);
    expect(store.value.packs.downloaded, [_voiceId]);
    expect(find.text(_hint), findsOneWidget);
    expect(find.text(_why), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Import'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Download again'), findsOneWidget);
    // Only that row changed: the other packs still offer Download.
    expect(_downloadButton, findsNWidgets(kPackCatalog.length - 1));
  });

  testWidgets('the hint is still there after the app restarts (a new screen over the same saved state)', (
    tester,
  ) async {
    final f = _fakes();
    final store = SettingsStore.memory(const BooBoardSettings(packs: PacksSettings(downloaded: [_voiceId])));
    await pumpWithServices(tester, _services(f, store), _screen());
    expect(find.text(_hint), findsOneWidget);

    // Throw the screen away, then build a new one from the same store.
    await tester.pumpWidget(const SizedBox());
    await pumpWithServices(tester, _services(f, store), _screen());
    expect(find.text(_hint), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Import'), findsOneWidget);
  });

  testWidgets('a browser that cannot be opened leaves no reminder', (tester) async {
    final f = _fakes();
    when(() => f.app.openPackDownload(any())).thenThrow(PlatformException(code: 'no_browser'));
    final store = SettingsStore.memory();
    await pumpWithServices(tester, _services(f, store), _screen());

    await tester.tap(_downloadButton.first);
    await tester.pumpAndSettle();
    expect(store.value.packs.downloaded, isEmpty);
    expect(find.text(_hint), findsNothing);
  });

  testWidgets('Hide removes the hint and keeps the pack downloadable', (tester) async {
    final f = _fakes();
    final store = SettingsStore.memory(const BooBoardSettings(packs: PacksSettings(downloaded: [_voiceId])));
    await pumpWithServices(tester, _services(f, store), _screen());

    await tester.tap(find.byTooltip('Hide this hint'));
    await tester.pumpAndSettle();
    expect(find.text(_hint), findsNothing);
    expect(store.value.packs.downloaded, isEmpty);
    expect(_downloadButton, findsNWidgets(kPackCatalog.length));
  });

  testWidgets('Download again asks the browser again and keeps the hint', (tester) async {
    final f = _fakes();
    final store = SettingsStore.memory(const BooBoardSettings(packs: PacksSettings(downloaded: [_voiceId])));
    await pumpWithServices(tester, _services(f, store), _screen());

    await tester.tap(find.widgetWithText(TextButton, 'Download again'));
    await tester.pumpAndSettle();
    verify(() => f.app.openPackDownload('voice-parakeet-en.boopack')).called(1);
    expect(find.text(_hint), findsOneWidget);
    expect(store.value.packs.downloaded, [_voiceId]);
  });

  testWidgets('Import on the row runs the same import, then the hint is gone and the keyboard is told', (tester) async {
    final f = _fakes();
    final installed = <PackInfoMessage>[];
    when(() => f.platform.listPacks()).thenAnswer((_) async => List.of(installed));
    when(() => f.app.openDocument(any())).thenAnswer((_) async => 'content://downloads/voice-parakeet-en.boopack');
    when(() => f.app.importPack(any())).thenAnswer((_) async {
      installed.add(_voice());
      return _voice();
    });
    final store = SettingsStore.memory(
      const BooBoardSettings(packs: PacksSettings(downloaded: [_voiceId, 'translate-en-es'])),
    );
    await pumpWithServices(tester, _services(f, store), _screen());

    await tester.tap(find.widgetWithText(FilledButton, 'Import').first);
    await tester.pumpAndSettle();

    // The same picker call as "Import a pack file", for pack files.
    verify(() => f.app.openDocument(const ['application/octet-stream', 'application/x-boopack'])).called(1);
    verify(() => f.app.importPack('content://downloads/voice-parakeet-en.boopack')).called(1);
    verify(() => f.platform.notifySettingsChanged(const ['data.packs'])).called(1);
    // The installed pack lost its reminder; the other downloaded pack kept its own.
    expect(store.value.packs.downloaded, ['translate-en-es']);
    expect(find.text(_hint), findsOneWidget);
  });

  testWidgets('a pack installed through the general Import clears only its own hint', (tester) async {
    final f = _fakes();
    final installed = <PackInfoMessage>[];
    when(() => f.platform.listPacks()).thenAnswer((_) async => List.of(installed));
    when(() => f.app.openDocument(any())).thenAnswer((_) async => 'content://downloads/x.boopack');
    when(() => f.app.importPack(any())).thenAnswer((_) async {
      installed.add(_translation());
      return _translation();
    });
    final store = SettingsStore.memory(
      const BooBoardSettings(packs: PacksSettings(downloaded: [_voiceId, 'translate-en-es'])),
    );
    await pumpWithServices(tester, _services(f, store), _screen());
    expect(find.text(_hint), findsNWidgets(2));

    await tester.tap(find.text('Import a pack file'));
    await tester.pumpAndSettle();
    expect(store.value.packs.downloaded, [_voiceId]);
    expect(find.text(_hint), findsOneWidget);
  });

  testWidgets('a pack that is already installed shows no hint, and the saved reminder is dropped', (tester) async {
    final f = _fakes();
    when(() => f.platform.listPacks()).thenAnswer((_) async => [_voice()]);
    final store = SettingsStore.memory(const BooBoardSettings(packs: PacksSettings(downloaded: [_voiceId])));
    await pumpWithServices(tester, _services(f, store), _screen());
    expect(find.text(_hint), findsNothing);
    expect(store.value.packs.downloaded, isEmpty);
  });

  testWidgets('a cancelled picker from the row keeps the hint', (tester) async {
    final f = _fakes();
    when(() => f.app.openDocument(any())).thenAnswer((_) async => null);
    final store = SettingsStore.memory(const BooBoardSettings(packs: PacksSettings(downloaded: [_voiceId])));
    await pumpWithServices(tester, _services(f, store), _screen());

    await tester.tap(find.widgetWithText(FilledButton, 'Import'));
    await tester.pumpAndSettle();
    verifyNever(() => f.app.importPack(any()));
    expect(find.text(_hint), findsOneWidget);
    expect(store.value.packs.downloaded, [_voiceId]);
  });

  test('every pack kind has an icon, the writer kind sparkles', () {
    for (final kind in PackKind.values) {
      expect(packKindIcon(kind), isA<IconData>());
    }
    expect(packKindIcon(PackKind.writer), Icons.auto_awesome_outlined);
  });
}
