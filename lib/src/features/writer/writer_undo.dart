// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: "Undo fix". After Replace, a chip sits at the left of the suggestion bar. It puts the sentence back
// as it was. It goes away on the next key press or cursor move, when the field changes, and when the keyboard hides.
// Only the text that was replaced is kept here, in memory, and only until then.
import 'dart:async';

import 'package:material_ui/material_ui.dart' show Icons;

import '../../core/log.dart';
import '../../keyboard/keyboard_session.dart';
import '../../keyboard/panels/keyboard_panel.dart';
import 'writer_controller.dart';

class WriterUndo {
  WriterUndo(this.session, {int Function()? clock, this.quietMs = 900}) : _now = clock ?? _wall {
    final events = session.services.events;
    _subs
      ..add(events.selection.listen(_onSelection))
      ..add(events.startInput.listen((_) => clear()))
      ..add(events.finishInput.listen((_) => clear()));
    events.windowVisible.addListener(_onWindow);
  }

  static const String chipId = 'writer.undo';

  static final Stopwatch _watch = Stopwatch()..start();
  static int _wall() => _watch.elapsedMilliseconds;

  final KeyboardSession session;
  final int quietMs;
  final int Function() _now;
  final List<StreamSubscription<Object?>> _subs = [];
  WriterReplacement? _pending;
  int _armedAt = 0;
  bool _busy = false;

  /// Whether the Undo chip is waiting.
  bool get armed => _pending != null;

  /// Shows the chip for [replacement] (a Replace just went through).
  void arm(WriterReplacement replacement) {
    _pending = replacement;
    _armedAt = _now();
    session.showChip(
      StripChip(
        id: chipId,
        label: 'Undo fix',
        semanticLabel: 'Undo fix',
        icon: Icons.undo,
        priority: 50,
        leading: true,
        onTap: () => unawaited(undo()),
      ),
    );
  }

  /// Takes the chip away without undoing.
  void clear() {
    _pending = null;
    session.removeChip(chipId);
  }

  /// Puts the sentence back, when the fixed text is still right before the cursor.
  Future<void> undo() async {
    final r = _pending;
    if (r == null || _busy) return;
    _busy = true;
    clear();
    try {
      final input = session.input;
      if (input.currentField.isPassword) return;
      input.finishComposing();
      final editor = input.editor;
      final before = await editor.getTextBeforeCursor(r.committed.length);
      if (before != r.committed) return;
      await editor.beginBatchEdit();
      await editor.deleteSurroundingText(r.committed.length, 0);
      await editor.commitText(r.restored);
      await editor.endBatchEdit();
      input.resyncAfterExternalEdit();
    } on Object catch (e) {
      BooBoardLog.w('Writer', 'undo failed', e.runtimeType);
    } finally {
      _busy = false;
    }
  }

  /// A key was typed or the cursor moved, later than the echo of the Replace itself.
  void _onSelection(Object _) {
    if (_pending == null || _busy || _now() - _armedAt < quietMs) return;
    clear();
  }

  void _onWindow() {
    if (!session.services.events.windowVisible.value) clear();
  }

  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    session.services.events.windowVisible.removeListener(_onWindow);
    clear();
  }
}
