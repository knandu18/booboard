// SPDX-License-Identifier: GPL-3.0-or-later
//
// Getting a model pack from inside the keyboard (writing help and translate). BooBoard has no internet permission,
// so there are two plain steps, both started from the panel: "Download" hands the published file to the user's
// browser (ImeHostApi.openPackDownload), and "Import" opens a small native screen over the app being typed in, where
// the user picks the file in Downloads once and it installs (ImeHostApi.openPackImport). Tapping Download remembers
// the pack in PacksSettings.downloaded ("downloaded, not installed"), which the app's Packs screen reads too, so the
// panel can make Import the main button afterwards.
//
// A build whose store delivers the pack (ImeHostApi.storePackIds, the Play build) keeps the old way: the app's Packs
// screen. Failures never crash a panel: no browser shows a short note; anything else is logged (type only).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../../app/routes.dart';
import '../../bridge/messages.g.dart';
import '../../core/log.dart';
import '../../packs/pack_catalog.dart';
import '../../settings/booboard_settings.dart';
import '../../settings/settings_store.dart';

/// The Download and Import actions of one panel. A [ChangeNotifier]: the panel rebuilds when the pack becomes
/// "downloaded" (or stops being), when the answer about the store arrives, and when the browser note changes.
class PackGetter extends ChangeNotifier {
  PackGetter({required this.host, required this.settings}) {
    settings.addListener(notifyListeners);
    unawaited(_loadStoreIds());
  }

  final ImeHostApi host;
  final SettingsStore settings;

  Set<String>? _storeIds;
  bool _noBrowser = false;
  bool _disposed = false;

  /// Whether the store delivers [packId] in this build; null until the host has answered (the panel shows no
  /// buttons yet). A host that cannot answer counts as "no": Download and Import work everywhere.
  bool? storeDelivers(String packId) => _storeIds?.contains(packId);

  /// The pack was sent to the browser and is not installed yet.
  bool isPending(String packId) => settings.value.packs.isPending(packId);

  /// The last Download found no app to open the link: the panel shows a short note.
  bool get noBrowser => _noBrowser;

  Future<void> _loadStoreIds() async {
    Set<String> ids;
    try {
      ids = (await host.storePackIds()).toSet();
    } on Object catch (e) {
      BooBoardLog.w('Packs', 'store pack ids failed', e.runtimeType);
      ids = const {};
    }
    if (_disposed) return;
    _storeIds = ids;
    notifyListeners();
  }

  /// Remembers [pack] as downloaded, then opens the browser on its file.
  Future<void> download(CatalogPack pack) async {
    _noBrowser = false;
    final was = isPending(pack.id);
    // Remembered before the browser opens: the keyboard is often hidden (or killed) while the user is away.
    await _setPending(pack.id, true);
    try {
      await host.openPackDownload(pack.fileName);
    } on PlatformException catch (e) {
      if (!was) await _setPending(pack.id, false);
      if (e.code == 'no_browser') {
        _noBrowser = true;
      } else {
        BooBoardLog.w('Packs', 'download failed', e.code);
      }
    } on Object catch (e) {
      if (!was) await _setPending(pack.id, false);
      BooBoardLog.w('Packs', 'download failed', e.runtimeType);
    }
    if (!_disposed) notifyListeners();
  }

  /// Opens the import screen: the user picks the file in Downloads.
  Future<void> importPack(CatalogPack pack) async {
    _noBrowser = false;
    try {
      await host.openPackImport(pack.fileName);
    } on Object catch (e) {
      BooBoardLog.w('Packs', 'import screen failed', e is PlatformException ? e.code : e.runtimeType);
    }
    if (!_disposed) notifyListeners();
  }

  /// The app's Packs screen (a build whose store delivers the pack).
  Future<void> openPacksScreen() async {
    try {
      await host.openSettings(BooBoardRoutes.packs);
    } on Object catch (e) {
      BooBoardLog.w('Packs', 'packs screen failed', e.runtimeType);
    }
  }

  /// The packs with these ids are installed: they are not "downloaded" any more.
  Future<void> forget(Iterable<String> packIds) async {
    final ids = packIds.where(isPending).toList();
    if (ids.isEmpty) return;
    try {
      await settings.update((s) => s.copyWith(packs: s.packs.without(ids)), sections: const [SettingsSection.packs]);
    } on Object catch (e) {
      BooBoardLog.w('Packs', 'could not forget downloaded packs', e.runtimeType);
    }
  }

  Future<void> _setPending(String packId, bool pending) async {
    try {
      await settings.update(
        (s) => s.copyWith(packs: pending ? s.packs.withDownloaded(packId) : s.packs.without([packId])),
        sections: const [SettingsSection.packs],
      );
    } on Object catch (e) {
      BooBoardLog.w('Packs', 'could not save the downloaded pack', e.runtimeType);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    settings.removeListener(notifyListeners);
    super.dispose();
  }
}
