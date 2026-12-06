// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: one opening of the panel. [WriterFlow] ties the controller (what to show and do) to the keyboard
// session: it opens the full panel (keys hidden), ends composing before the field is read or edited, closes the
// panel when the user types or moves the cursor, and, when the panel closes for any reason, stops a running request
// and releases the model. Closing never changes the text. The panel never opens in a password field.
import 'dart:async';

import '../../bridge/messages.g.dart';
import '../../core/data_sections.dart';
import '../../core/log.dart';
import '../../keyboard/keyboard_session.dart';
import '../shared/pack_getter.dart';
import 'writer_controller.dart';
import 'writer_panel.dart';
import 'writer_prompts.dart';
import 'writer_undo.dart';

/// Whether writing help can run now, from [info]: this build has the engine, and (with a pack) the pack's prompt
/// format is one this version knows.
bool writerUsable(WriterInfoMessage info) => switch (info.availability) {
  WriterAvailability.notBuilt => false,
  WriterAvailability.noPack => true,
  WriterAvailability.ready => WriterPrompts.supports(info.template),
};

class WriterFlow {
  WriterFlow._(this.session, WriterInfoMessage info, this._undo, this._now) {
    controller = WriterController(
      host: session.services.host,
      editor: session.input.editor,
      info: info,
      fieldBlocked: () => session.input.currentField.isPassword,
      prepareEdit: _prepare,
      afterEdit: _afterEdit,
      onReplaced: _undo?.arm,
      onPackReady: _packReady,
      onClose: close,
    );
    packs = PackGetter(host: session.services.host, settings: session.services.settings);
    if (info.availability == WriterAvailability.ready) _packReady();
    panel = WriterPanel(this);
    final events = session.services.events;
    _subs
      ..add(events.selection.listen(_onSelection))
      ..add(
        events.settingsChanged.listen((sections) {
          if (DataSections.affects(sections, DataSections.packs)) unawaited(controller.refreshInfo());
        }),
      );
  }

  /// The id of the writing help pack in the catalog (its file is what Download and Import work with).
  static const String packId = 'writer-qwen3-0-6b-v2';

  /// How long after an edit of its own the panel ignores cursor and text changes (they are echoes of the edit).
  static const int quietMs = 900;

  /// Opens the panel in [session] and starts checking. Does nothing in a password field, or when this build
  /// cannot run writing help. [info] is for tests; it defaults to a [ImeHostApi.writerInfo] call.
  static Future<WriterFlow?> open(
    KeyboardSession session, {
    WriterUndo? undo,
    WriterInfoMessage? info,
    int Function()? clock,
  }) async {
    if (session.input.currentField.isPassword) return null;
    WriterInfoMessage found;
    try {
      found = info ?? await session.services.host.writerInfo();
    } on Object catch (e) {
      BooBoardLog.w('Writer', 'info failed', e.runtimeType);
      return null;
    }
    if (!writerUsable(found) || session.input.currentField.isPassword) return null;
    undo?.clear();
    final flow = WriterFlow._(session, found, undo, clock ?? _wall);
    flow._quiet();
    session.openPanel(flow.panel);
    // Another panel may have got in the way; then this panel never showed.
    if (!identical(session.panel.value, flow.panel)) {
      flow._end();
      return null;
    }
    unawaited(flow.controller.start());
    return flow;
  }

  static final Stopwatch _watch = Stopwatch()..start();
  static int _wall() => _watch.elapsedMilliseconds;

  final KeyboardSession session;
  final WriterUndo? _undo;
  final int Function() _now;
  late final WriterController controller;
  late final WriterPanel panel;

  /// Download and Import for the pack (when it is missing).
  late final PackGetter packs;
  final List<StreamSubscription<Object?>> _subs = [];
  int _quietUntil = 0;
  bool _ended = false;

  // ---- Edits and echoes -----------------------------------------------------------------------------------------

  void _quiet() => _quietUntil = _now() + quietMs;

  /// Before the field is read or edited: a word being typed becomes plain text.
  void _prepare() {
    _quiet();
    session.input.finishComposing();
  }

  void _afterEdit() {
    _quiet();
    session.input.resyncAfterExternalEdit();
  }

  /// A key was typed or the cursor moved (and it was not our own edit): the panel has done its job.
  void _onSelection(SelectionMessage _) {
    if (_ended || _now() < _quietUntil) return;
    close();
  }

  // ---- Panel ----------------------------------------------------------------------------------------------------

  /// Stop, the back arrow, and every end of an edit.
  void close() {
    if (identical(session.panel.value, panel)) {
      session.closePanel();
    } else {
      _end();
    }
  }

  /// The pack is installed (the host said so after a pack change): it is not "downloaded, not installed" any more.
  void _packReady() => unawaited(packs.forget(const [packId]));

  /// The panel left the screen, whatever the reason.
  void panelClosed() => _end();

  void _end() {
    if (_ended) return;
    _ended = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    packs.dispose();
    controller.dispose();
  }
}
