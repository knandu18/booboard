// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:meta/meta.dart';

import '../json_util.dart';

/// Model packs bookkeeping that only the settings app uses (the keyboard never reads it).
@immutable
class PacksSettings {
  const PacksSettings({this.downloaded = const []});

  factory PacksSettings.fromJson(Json j) {
    // Ids only, de-duplicated and bounded, so a damaged or hostile file cannot grow the list.
    final ids = <String>[];
    for (final id in jStrings(j, 'downloaded', const [])) {
      if (id.isNotEmpty && id.length <= 100 && !ids.contains(id)) ids.add(id);
      if (ids.length >= maxPending) break;
    }
    return PacksSettings(downloaded: ids);
  }

  /// More than the catalog will ever hold.
  static const int maxPending = 50;

  /// Ids of packs whose Download button was tapped and that are not installed yet. The browser saves the
  /// file, but only "Import" installs it, so the Model packs screen keeps reminding the user. Cleared per
  /// pack when it is installed (any way) or when the user hides the hint.
  final List<String> downloaded;

  bool isPending(String packId) => downloaded.contains(packId);

  /// This pack was handed to the browser.
  PacksSettings withDownloaded(String packId) =>
      isPending(packId) ? this : PacksSettings(downloaded: [...downloaded, packId]);

  /// Forgets the given packs (installed, or hidden by the user). Other packs stay pending.
  PacksSettings without(Iterable<String> packIds) {
    final drop = packIds.toSet();
    if (!downloaded.any(drop.contains)) return this;
    return PacksSettings(
      downloaded: [
        for (final id in downloaded)
          if (!drop.contains(id)) id,
      ],
    );
  }

  Json toJson() => {'downloaded': downloaded};

  PacksSettings copyWith({List<String>? downloaded}) => PacksSettings(downloaded: downloaded ?? this.downloaded);
}
