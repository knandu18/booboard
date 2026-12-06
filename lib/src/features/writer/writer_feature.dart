// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help (the sparkles button, "Fix + rewrite"): what the keyboard session needs once. It keeps track of
// whether this build and phone can run writing help (the tool row button is hidden when not), opens the strip, and
// owns the "Undo fix" chip. The strip itself is [WriterFlow].
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/data_sections.dart';
import '../../core/log.dart';
import '../../keyboard/keyboard_session.dart';
import 'writer_flow.dart';
import 'writer_undo.dart';

class WriterTools {
  WriterTools(this.session) {
    undo = WriterUndo(session);
    final events = session.services.events;
    _packSub = events.settingsChanged.listen((sections) {
      if (DataSections.affects(sections, DataSections.packs)) unawaited(refresh());
    });
    events.windowVisible.addListener(_onWindow);
    unawaited(refresh());
  }

  final KeyboardSession session;
  late final WriterUndo undo;
  StreamSubscription<List<String>>? _packSub;
  bool _disposed = false;

  /// Whether the tool row shows the button: this build has the writing engine and the pack (if any) is one this
  /// version understands. False until the host has answered, and when it cannot.
  final ValueNotifier<bool> available = ValueNotifier(false);

  /// Asks the host again (the app was built with the engine; a pack was added or removed).
  Future<void> refresh() async {
    var usable = false;
    try {
      usable = writerUsable(await session.services.host.writerInfo());
    } on Object catch (e) {
      BooBoardLog.w('Writer', 'info failed', e.runtimeType);
    }
    if (!_disposed) available.value = usable;
  }

  void _onWindow() {
    if (session.services.events.windowVisible.value) unawaited(refresh());
  }

  /// The tool row button.
  void open() => unawaited(WriterFlow.open(session, undo: undo));

  void dispose() {
    _disposed = true;
    unawaited(_packSub?.cancel());
    session.services.events.windowVisible.removeListener(_onWindow);
    undo.dispose();
    available.dispose();
  }
}
