// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Images panel's brain (2026-12-01, layout B "big picture"). One [ImagesFlow] per opening of Images:
// it owns the picture controller, the prompt (in memory only), the Insert / Save / Share / Report actions and
// the small notes ("toasts"). It shows one of five views: typing, making, result, error, or no pack.
//
// Two keyboard panels share the flow, because one panel cannot change where it sits (the keyboard reads
// `placement` once, when the panel opens):
//   * [ImagesPromptPanel], PanelPlacement.strip: the header and the prompt line replace the suggestion strip and
//     the normal keys stay under it, typing into the prompt (like the translator).
//   * [ImagesPicturePanel], PanelPlacement.full: strip and keys together, for making, the result, errors and
//     the no-pack view.
// When the view changes between "typing" and the rest, the flow opens the other panel (see [_syncPanel]); the
// panel being replaced is told so ([_switching]) and does not end the flow. Any other way the panel closes (back,
// another panel, a new field, the keyboard hiding) ends it and stops a picture still being made.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app/routes.dart';
import '../../bridge/messages.g.dart';
import '../../core/data_sections.dart';
import '../../core/log.dart';
import '../../keyboard/keyboard_session.dart';
import '../../keyboard/panels/keyboard_panel.dart';
import 'images_controller.dart';
import 'images_views.dart';

/// The longest prompt, in characters.
const int kImagesPromptMax = 300;

/// What the panel shows.
enum ImagesView { typing, making, result, error, noPack }

/// A small note over the picture.
enum ImagesToastKind { info, done, warn }

@immutable
class ImagesToast {
  const ImagesToast(this.kind, this.text);

  final ImagesToastKind kind;
  final String text;
}

/// Keeps the last prompt for the rest of the keyboard session, in memory only (never written anywhere). One per
/// keyboard session; it is not used in incognito.
class ImagesMemory {
  String prompt = '';
}

/// The plain sentence for an error [code] from the helper ([ImagesFailed.code]).
String imagesErrorText(String code) => switch (code) {
  'helper_died' => 'Not enough free memory to make a picture. Close some apps and try again.',
  'load_failed' => 'The Images pack could not be opened. Try again, or get the pack again in Packs.',
  'unsupported' => 'This phone cannot make pictures.',
  'busy' => 'Still finishing the last picture. Try again in a moment.',
  _ => 'Something went wrong while making the picture. Try again.',
};

class ImagesFlow extends ChangeNotifier {
  ImagesFlow._(this.session, this._memory) {
    final services = session.services;
    controller = ImagesController(host: services.host, events: services.events.images)..addListener(_onController);
    _keys = _ImagesKeys(this);
    _promptPanel = ImagesPromptPanel._(this);
    _picturePanel = ImagesPicturePanel._(this);
    _packSub = services.events.settingsChanged.listen((sections) {
      if (DataSections.affects(sections, DataSections.packs)) unawaited(_refreshPacks());
    });
  }

  /// Opens the Images panel in [session]: reads whether the pack is there, then shows the typing view or the
  /// no-pack view.
  static Future<void> open(KeyboardSession session, {ImagesMemory? memory}) async {
    final flow = ImagesFlow._(session, memory);
    await flow._start();
  }

  final KeyboardSession session;
  final ImagesMemory? _memory;
  late final ImagesController controller;
  late final _ImagesKeys _keys;
  late final ImagesPromptPanel _promptPanel;
  late final ImagesPicturePanel _picturePanel;
  StreamSubscription<List<String>>? _packSub;
  Timer? _toastTimer;

  String _prompt = '';
  bool? _packPresent;
  bool _switching = false;
  bool _disposed = false;
  bool _busy = false;
  bool _stopping = false;
  bool _saved = false;
  bool _highlightShare = false;
  ImagesToast? _toast;
  int? _sdkInt;

  // ---- What the views show -----------------------------------------------------------------------------------

  /// The words typed so far.
  String get prompt => _prompt;

  bool get canMake => _prompt.trim().isNotEmpty && !controller.isMaking;

  /// Stop was tapped and the helper has not confirmed yet.
  bool get stopping => _stopping;

  /// The picture was saved (Save shows a tick).
  bool get saved => _saved;

  /// Share is lit because the app takes no pictures.
  bool get highlightShare => _highlightShare;

  ImagesToast? get toast => _toast;

  ImagesState get state => controller.state;

  ImagesView get view => switch (controller.state) {
    ImagesMaking() => ImagesView.making,
    ImagesDone() => ImagesView.result,
    ImagesFailed(code: 'no_pack') => ImagesView.noPack,
    ImagesFailed() => ImagesView.error,
    ImagesIdle() => _packPresent == false ? ImagesView.noPack : ImagesView.typing,
  };

  KeyboardPanel get _wanted => view == ImagesView.typing ? _promptPanel : _picturePanel;

  // ---- Start and stop ----------------------------------------------------------------------------------------

  Future<void> _start() async {
    // Whatever was being typed stays as typed; the prompt goes into its own box.
    session.input.finishComposing();
    if (!session.input.isIncognito) _prompt = _memory?.prompt ?? '';
    _packPresent = await _readPacks();
    if (_disposed) return;
    // The panel is only opened when no other panel got in the way while the pack list was read.
    _show(_wanted);
    if (!identical(session.panel.value, _wanted)) _end();
  }

  Future<bool?> _readPacks() async {
    try {
      final packs = await session.services.platform.listPacks().timeout(const Duration(milliseconds: 600));
      return packs.any((p) => p.kind == PackKind.image);
    } on Object {
      // Unknown: show the typing view; a missing pack is found out when making starts.
      return null;
    }
  }

  Future<void> _refreshPacks() async {
    final present = await _readPacks();
    if (_disposed) return;
    _packPresent = present;
    final s = controller.state;
    if (present == true && s is ImagesFailed && s.code == 'no_pack') controller.reset();
    _changed();
  }

  /// The panel that was showing closed. Replacing it with the other panel is not an end.
  void _panelClosed() {
    if (_switching) return;
    _end();
  }

  void _end() {
    if (_disposed) return;
    dispose();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _toastTimer?.cancel();
    unawaited(_packSub?.cancel());
    controller
      ..removeListener(_onController)
      ..dispose();
    super.dispose();
  }

  // ---- Panels ------------------------------------------------------------------------------------------------

  void _show(KeyboardPanel next) {
    if (identical(session.panel.value, next)) return;
    _switching = true;
    try {
      session.openPanel(next);
    } finally {
      _switching = false;
    }
  }

  /// Opens the strip panel for typing or the full panel for the rest, when the view needs the other one.
  void _syncPanel() {
    final current = session.panel.value;
    if (!identical(current, _promptPanel) && !identical(current, _picturePanel)) return;
    _show(_wanted);
  }

  void _onController() {
    if (!controller.isMaking) _stopping = false;
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    _syncPanel();
    notifyListeners();
  }

  // ---- Typing ------------------------------------------------------------------------------------------------

  void _setPrompt(String value) {
    _prompt = value;
    if (!session.input.isIncognito) _memory?.prompt = value;
    notifyListeners();
  }

  void append(String text) {
    if (view != ImagesView.typing || text.isEmpty) return;
    var next = _prompt + text;
    if (_prompt.isEmpty) next = next.trimLeft();
    final chars = next.characters;
    if (chars.length > kImagesPromptMax) next = chars.take(kImagesPromptMax).string;
    if (next != _prompt) _setPrompt(next);
  }

  void backspace() {
    if (view != ImagesView.typing || _prompt.isEmpty) return;
    _setPrompt(_prompt.characters.skipLast(1).string);
  }

  /// Back to typing with the words kept (tap the slim line in the result or error view).
  void edit() {
    if (controller.isMaking) return;
    _clearNotes();
    controller.reset();
  }

  // ---- Making ------------------------------------------------------------------------------------------------

  /// Makes a picture from the words (Make, Make again, Try again, the Enter key). The words are trimmed first.
  void make() {
    final text = _prompt.trim();
    if (text.isEmpty || controller.isMaking) return;
    _clearNotes();
    _stopping = false;
    unawaited(controller.make(text));
  }

  void stop() {
    if (!controller.isMaking || _stopping) return;
    _stopping = true;
    notifyListeners();
    controller.stop();
  }

  // ---- Result actions ----------------------------------------------------------------------------------------

  String? get _path => switch (controller.state) {
    ImagesDone(:final path) => path,
    _ => null,
  };

  Future<void> insert() async {
    final path = _path;
    if (path == null || _busy) return;
    _busy = true;
    try {
      final status = await session.services.host.insertImage(path);
      if (_disposed) return;
      switch (status) {
        case ImageInsertStatus.inserted:
          // The picture is in the chat: back to the keys.
          session.closePanel();
        case ImageInsertStatus.notAccepted:
          _note(const ImagesToast(ImagesToastKind.info, "This app doesn't accept pictures. Share it instead?"));
          _highlightShare = true;
          notifyListeners();
        case ImageInsertStatus.failed:
          _note(const ImagesToast(ImagesToastKind.warn, _gone));
      }
    } on Object catch (e) {
      BooBoardLog.w('Images', 'insert failed', e.runtimeType);
      if (!_disposed) _note(const ImagesToast(ImagesToastKind.warn, _gone));
    } finally {
      _busy = false;
    }
  }

  static const String _gone = 'That picture is no longer available. Make it again.';

  Future<void> save() async {
    final path = _path;
    if (path == null || _busy) return;
    if (_saved) {
      _note(const ImagesToast(ImagesToastKind.done, 'Saved to Pictures/BooBoard'));
      return;
    }
    _busy = true;
    try {
      final ok = await session.services.host.saveImage(path);
      if (_disposed) return;
      if (ok) {
        _saved = true;
        _note(const ImagesToast(ImagesToastKind.done, 'Saved to Pictures/BooBoard'));
      } else {
        // Android 8 and 9 cannot save into Pictures without a storage permission BooBoard does not have.
        final old = (await _sdk()) <= 28;
        if (_disposed) return;
        _note(
          ImagesToast(
            ImagesToastKind.warn,
            old
                ? "Can't save on this Android version. Use Share instead."
                : "Couldn't save that picture. Use Share instead.",
          ),
        );
      }
    } on Object catch (e) {
      BooBoardLog.w('Images', 'save failed', e.runtimeType);
      if (!_disposed) _note(const ImagesToast(ImagesToastKind.warn, "Couldn't save that picture. Use Share instead."));
    } finally {
      _busy = false;
    }
  }

  Future<int> _sdk() async {
    final known = _sdkInt;
    if (known != null) return known;
    try {
      return _sdkInt = (await session.services.platform.getAppInfo()).sdkInt;
    } on Object {
      return 99;
    }
  }

  Future<void> share() async {
    final path = _path;
    if (path == null || _busy) return;
    _busy = true;
    try {
      // The keyboard hides itself when the share sheet opens.
      await session.services.host.shareImage(path);
    } on Object catch (e) {
      BooBoardLog.w('Images', 'share failed', e.runtimeType);
      if (!_disposed) _note(const ImagesToast(ImagesToastKind.warn, _gone));
    } finally {
      _busy = false;
    }
  }

  Future<void> report() async {
    try {
      await session.services.host.openImageReportPage();
    } on Object catch (e) {
      BooBoardLog.w('Images', 'report page failed', e.runtimeType);
      if (!_disposed) _note(const ImagesToast(ImagesToastKind.warn, "Couldn't open the report page."));
    }
  }

  /// "Get pack": the app's Packs screen.
  void getPack() => unawaited(
    session.services.host.openSettings(BooBoardRoutes.packs).catchError((Object e) {
      BooBoardLog.w('Images', 'packs screen failed', e.runtimeType);
    }),
  );

  void close() => session.closePanel();

  // ---- Notes -------------------------------------------------------------------------------------------------

  void _note(ImagesToast toast) {
    _toast = toast;
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 2800), () {
      if (_disposed) return;
      _toast = null;
      _highlightShare = false;
      notifyListeners();
    });
    notifyListeners();
  }

  void _clearNotes() {
    _toastTimer?.cancel();
    _toast = null;
    _highlightShare = false;
    _saved = false;
  }
}

/// The keys while the typing view is open: text goes into the prompt, Enter starts Make. Nothing typed here
/// reaches the app or the learning (the key redirect sits in front of both).
class _ImagesKeys implements KeyRedirect {
  _ImagesKeys(this.flow);

  final ImagesFlow flow;

  @override
  void onText(String text) => flow.append(text);

  @override
  void onSpace() => flow.append(' ');

  @override
  void onBackspace() => flow.backspace();

  @override
  void onEnter() => flow.make();
}

/// Header and prompt line over the normal keys.
class ImagesPromptPanel extends KeyboardPanel {
  ImagesPromptPanel._(this.flow);

  final ImagesFlow flow;

  @override
  String get id => 'images';

  @override
  PanelPlacement get placement => PanelPlacement.strip;

  @override
  double get extraStripHeight => imagesPromptRowHeight;

  @override
  KeyRedirect? get keyRedirect => flow._keys;

  @override
  Widget build(BuildContext context, PanelContext panel) => ListenableBuilder(
    listenable: flow,
    builder: (context, _) => ImagesPromptBar(flow: flow, theme: panel.theme, size: panel.size),
  );

  @override
  void onClosed() => flow._panelClosed();
}

/// The whole keyboard area: making, the picture, errors and the no-pack view.
class ImagesPicturePanel extends KeyboardPanel {
  ImagesPicturePanel._(this.flow);

  final ImagesFlow flow;

  @override
  String get id => 'images';

  @override
  PanelPlacement get placement => PanelPlacement.full;

  @override
  Widget build(BuildContext context, PanelContext panel) => ListenableBuilder(
    listenable: flow,
    builder: (context, _) => ImagesPictureView(flow: flow, theme: panel.theme, size: panel.size),
  );

  @override
  void onClosed() => flow._panelClosed();
}
