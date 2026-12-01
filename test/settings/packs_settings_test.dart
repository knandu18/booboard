// SPDX-License-Identifier: GPL-3.0-or-later
//
// The saved "downloaded but not installed" reminders of the Model packs screen.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:booboard/src/settings/booboard_settings.dart';
import 'package:booboard/src/settings/settings_store.dart';

void main() {
  test('nothing is pending by default and the section round-trips through the settings JSON', () {
    expect(const BooBoardSettings().packs.downloaded, isEmpty);
    final s = const BooBoardSettings().copyWith(packs: const PacksSettings(downloaded: ['a', 'b']));
    expect(BooBoardSettings.fromJson(s.toJson()).packs.downloaded, ['a', 'b']);
    expect(s.toJson()[SettingsSection.packs], {
      'downloaded': ['a', 'b'],
    });
  });

  test('adding is idempotent and removing keeps the other packs', () {
    var p = const PacksSettings().withDownloaded('a').withDownloaded('b').withDownloaded('a');
    expect(p.downloaded, ['a', 'b']);
    expect(p.isPending('a'), isTrue);
    p = p.without(['a', 'zzz']);
    expect(p.downloaded, ['b']);
    expect(p.isPending('a'), isFalse);
    expect(p.without(['nothing']), same(p));
  });

  test('damaged or hostile input is cleaned: wrong types, duplicates, empty and oversized ids, too many', () {
    expect(PacksSettings.fromJson({'downloaded': 'nope'}).downloaded, isEmpty);
    expect(
      PacksSettings.fromJson({
        'downloaded': ['a', 'a', '', 'b' * 101, 'c'],
      }).downloaded,
      ['a', 'c'],
    );
    final many = [for (var i = 0; i < 200; i++) 'pack-$i'];
    expect(PacksSettings.fromJson({'downloaded': many}).downloaded.length, PacksSettings.maxPending);
    expect(BooBoardSettings.fromJson(const {}).packs.downloaded, isEmpty);
  });

  test('the section is announced with the others', () {
    expect(SettingsSection.all, contains(SettingsSection.packs));
  });

  test('the reminder is saved to settings.json and read back by a new store (an app restart)', () async {
    final dir = await Directory.systemTemp.createTemp('booboard_packs_settings');
    addTearDown(() => dir.delete(recursive: true));
    final first = await SettingsStore.open(directory: dir.path);
    await first.update(
      (s) => s.copyWith(packs: s.packs.withDownloaded('voice-parakeet-en')),
      sections: const ['packs'],
    );

    final second = await SettingsStore.open(directory: dir.path);
    expect(second.value.packs.downloaded, ['voice-parakeet-en']);
    await second.update((s) => s.copyWith(packs: s.packs.without(['voice-parakeet-en'])), sections: const ['packs']);
    expect((await SettingsStore.open(directory: dir.path)).value.packs.downloaded, isEmpty);
  });
}
