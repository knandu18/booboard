// SPDX-License-Identifier: GPL-3.0-or-later
//
// OWNER: Wave 3-D. Voice typing: hooks.onVoice opens the mic panel (the toolbar's mic button and a
// KeyType.voice key). Voice typing works in English only: hooks.voiceAvailable is true only while an English
// voice pack (Parakeet) is installed and the keyboard language is English, and the mic is hidden otherwise.
// The pack list is re-read at attach, each time the window is shown and on a pack event; a failed read keeps the
// last good answer and is retried once.
// Never opens in password fields or while incognito. keyboard_main.dart calls createVoiceFeature(); keep
// that signature.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/routes.dart';
import '../../bridge/messages.g.dart' show PackInfoMessage;
import '../../core/data_sections.dart';
import '../../core/log.dart';
import '../../keyboard/keyboard_app.dart';
import '../../keyboard/keyboard_session.dart';
import 'voice_controller.dart';
import 'voice_panel.dart';

KeyboardFeature createVoiceFeature() => _VoiceFeature();

class _VoiceFeature extends KeyboardFeature {
  /// How long to wait before reading the packs again after a failed read.
  static const _retryDelay = Duration(milliseconds: 1500);

  KeyboardSession? _session;
  StreamSubscription<List<String>>? _dataSub;
  Timer? _retryTimer;

  /// An English voice pack is installed. Read at attach, each time the keyboard window is shown and after a pack
  /// changed. A failed read keeps the last good value (false until there was one).
  bool _hasEnglishPack = false;

  /// Counts reads; only the newest read may store its result, so overlapping reads cannot race.
  int _readId = 0;
  bool _reading = false;
  final ValueNotifier<bool> _available = ValueNotifier(false);

  @override
  KeyboardHooks attach(KeyboardSession session) {
    _session = session;
    session.activeLanguage.addListener(_update);
    session.services.events.windowVisible.addListener(_onWindowVisible);
    _dataSub = session.services.events.settingsChanged.listen(_onDataChanged);
    unawaited(_refreshPacks());
    return KeyboardHooks(onVoice: () => _open(session), voiceAvailable: _available);
  }

  void _update() {
    final session = _session;
    _available.value = session != null && _hasEnglishPack && isVoiceLanguage(session.activeLanguage.value);
  }

  /// The pack store can change without an event reaching this engine (the engine started before the store was
  /// ready, a pack arrived while only the keyboard ran), so each show of the window re-reads it. A read that is
  /// already running covers the show.
  void _onWindowVisible() {
    if (_session?.services.events.windowVisible.value != true || _reading) return;
    unawaited(_refreshPacks());
  }

  void _onDataChanged(List<String> sections) {
    if (DataSections.affects(sections, DataSections.packs)) unawaited(_refreshPacks());
  }

  Future<void> _refreshPacks({bool retry = false}) async {
    final session = _session;
    if (session == null) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    final id = ++_readId;
    _reading = true;
    try {
      final packs = await session.services.platform.listPacks();
      if (id != _readId || _session == null) return;
      _hasEnglishPack = hasEnglishVoicePack(packs);
      if (!_hasEnglishPack) {
        BooBoardLog.d('Voice', 'no English voice pack among ${packs.length} packs (${_describe(packs)})');
      }
    } on Object catch (e) {
      if (id != _readId || _session == null) return;
      // Keep the last good answer: a failed read must not hide a mic that was already showing.
      BooBoardLog.w(
        'Voice',
        _hasEnglishPack ? 'pack read failed, keeping the mic' : 'pack read failed, mic hidden',
        e.runtimeType,
      );
      if (!retry) _retryTimer = Timer(_retryDelay, () => unawaited(_refreshPacks(retry: true)));
    } finally {
      if (id == _readId) _reading = false;
    }
    _update();
  }

  /// Kinds and languages only, for the log.
  static String _describe(List<PackInfoMessage> packs) =>
      packs.map((p) => '${p.kind.name}:${p.languages.join('+')}').join(', ');

  void _open(KeyboardSession session) {
    final input = session.input;
    // Voice is off in incognito: nothing is opened and nothing is recorded. Private fields allow it (2026-11-26).
    if (input.isIncognito) return;
    // English only: a voice key outside English does nothing.
    if (!isVoiceLanguage(session.activeLanguage.value)) return;

    final services = session.services;
    final settings = services.settings.value;
    final host = services.host;

    late final VoicePanel panel;
    final controller = VoiceController(
      host: host,
      events: services.events.voice,
      text: InputVoiceTextSink(
        editor: input.editor,
        finish: input.finishComposing,
        resync: input.resyncAfterExternalEdit,
      ),
      packId: settings.voice.modelId,
      enabled: settings.voice.enabled,
      language: session.activeLanguage.value,
    );
    controller.onFinished = () {
      if (identical(session.panel.value, panel)) session.closePanel();
    };
    panel = VoicePanel(
      controller: controller,
      openSettings: () => _openRoute(session, BooBoardRoutes.voice),
      openPacks: () => _openRoute(session, BooBoardRoutes.packs),
    );
    session.openPanel(panel);
    unawaited(controller.begin());
  }

  void _openRoute(KeyboardSession session, String route) {
    unawaited(
      session.services.host.openSettings(route).catchError((Object _) {
        // The settings app could not be opened: the panel keeps its message.
      }),
    );
  }

  @override
  void detach() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _readId++;
    _session?.activeLanguage.removeListener(_update);
    _session?.services.events.windowVisible.removeListener(_onWindowVisible);
    unawaited(_dataSub?.cancel());
    _dataSub = null;
    _session = null;
  }
}
