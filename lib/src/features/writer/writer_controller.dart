// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: the state of one opening of the panel ("Fix + rewrite"). It reads the sentence around the cursor,
// asks the writer helper (writerGenerate) for a fix, checks every answer with the guards, and edits the field when
// the user taps a version. Right after the fix is shown, the
// other versions (professional, friendly, playful, clearer, shorter: as many as the pack can write) are made one
// after another, one request each, in that fixed order; the cards fill in as they arrive and never move. A version
// that reads like the fix still gets its card; only an answer that is empty or fails the guards leaves a card that
// says so, and a tap on it tries again.
//
// Privacy: the sentence and the answers live only in this object, in memory, while the panel is open. Nothing is
// logged, stored or sent anywhere; the model runs on the phone. The controller never reads a field the caller says
// is blocked (password fields).
//
// One request runs at a time: requests wait their turn (a retry tapped while a style is being made runs after it).
// Each start, stop or retry bumps [_run]; an answer that arrives for an older run is ignored. The styles one after
// another stop at once when the run ends (the panel closes, which also happens when the user keeps typing or moves
// the cursor; Stop; Try again), and when a card is tapped. [dispose] stops a
// running request and releases the model's memory.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../bridge/input_sink.dart';
import '../../bridge/messages.g.dart';
import 'word_diff.dart';
import 'writer_guard.dart';
import 'writer_prompts.dart';
import 'writer_sentence.dart';

/// What the strip shows.
enum WriterView { noPack, empty, working, result, looksGood, error }

/// Which version of the sentence a [WriterAlternative] is: the fix, or one of the styles ([WriterStyle]).
enum WriterAltKind {
  fix,
  professional,
  friendly,
  playful,
  clearer,
  shorter;

  /// The card of a [style].
  static WriterAltKind of(WriterStyle style) => switch (style) {
    WriterStyle.professional => professional,
    WriterStyle.friendly => friendly,
    WriterStyle.playful => playful,
    WriterStyle.clearer => clearer,
    WriterStyle.shorter => shorter,
  };
}

/// Where the card of a style is: waiting or being made (a "Writing..." card), its version is showing, or no good
/// version came back (a tap tries again with a little randomness).
enum WriterStyleState { idle, working, done, none }

/// One version of the sentence the user can tap to use: the grammar fix, or a rewrite.
@immutable
class WriterAlternative {
  const WriterAlternative({required this.kind, required this.text, this.diff = const []});

  final WriterAltKind kind;
  final String text;

  /// What changed against the typed sentence (only for the fix, which is shown with highlights).
  final List<DiffSegment> diff;
}

/// A fix that was typed into the field: what is there now and what to put back for Undo.
@immutable
class WriterReplacement {
  const WriterReplacement({required this.committed, required this.restored});

  /// The text that stands before the cursor now (the fixed sentence with its spaces).
  final String committed;

  /// The same stretch as it was before the fix.
  final String restored;
}

/// Tries for a fix: one greedy, then one with a little randomness when the answer was not a real correction.
const int kFixAttempts = 2;

/// The plain sentence for an error [code] ([WriterController.errorCode]).
String writerErrorText(String code) => switch (code) {
  'load_failed' => 'The writing pack could not be opened. Try again, or get the pack again in Packs.',
  'unsupported' => "This phone can't run writing help.",
  'busy' => 'Still finishing the last one. Try again in a moment.',
  'too_long' => 'That sentence is too long to check. Put a full stop in it and try again.',
  'changed' => 'The text changed. Try again.',
  _ => "Couldn't check this one. Try again.",
};

class WriterController extends ChangeNotifier {
  WriterController({
    required this.host,
    required this.editor,
    required this._info,
    this.fieldBlocked,
    this.prepareEdit,
    this.afterEdit,
    this.onReplaced,
    this.onClose,
    this.onPackReady,
    this.timeout = const Duration(seconds: 120),
  });

  final ImeHostApi host;
  final InputSink editor;

  /// True while the focused field must not be read (a password field).
  final bool Function()? fieldBlocked;

  /// Called before this object edits the field (the caller ends composing there).
  final VoidCallback? prepareEdit;

  /// Called after an edit (the caller re-reads the text around the cursor).
  final VoidCallback? afterEdit;

  /// A Replace went through.
  final void Function(WriterReplacement replacement)? onReplaced;

  /// The strip should close (after Replace or a tapped idea, or when the field is blocked).
  final VoidCallback? onClose;

  /// The host says the pack is installed (asked again after a pack change).
  final VoidCallback? onPackReady;

  /// How long one request may take before it counts as failed.
  final Duration timeout;

  WriterInfoMessage _info;
  WriterView _view = WriterView.working;
  String _errorCode = 'failed';
  WriterSentence? _sentence;
  String _fixed = '';
  List<DiffSegment> _diff = const [];
  WriterAlternative? _fixAlt;
  final Map<WriterStyle, String> _styleTexts = {};
  Map<WriterStyle, WriterStyleState> _styleStates = const {};
  bool _stylesQueued = false;
  final Map<WriterStyle, int> _styleTries = {};
  Future<void> _turn = Future<void>.value();
  bool _disposed = false;
  bool _used = false;
  bool _editing = false;
  int _run = 0;
  int _tries = 0;

  WriterView get view => _view;

  /// The sentence as typed (only while a result, "looks good" or the working view shows it).
  String get original => _sentence?.text ?? '';

  /// The fixed sentence ([WriterView.result]) or the sentence itself ([WriterView.looksGood]).
  String get fixed => _view == WriterView.looksGood ? original : _fixed;

  /// What changed, for the highlights ([WriterView.result]).
  List<DiffSegment> get diff => _diff;

  /// The versions of the sentence found so far, to show as cards: the fix first (when there is one), then the
  /// styles that came back, always in the order of [styles]. A version that reads like the fix is still a card.
  List<WriterAlternative> get alternatives => [
    ?_fixAlt,
    for (final style in styles)
      if (_styleTexts[style] case final text?) WriterAlternative(kind: WriterAltKind.of(style), text: text),
  ];

  /// The styles the pack can write, in the order of the cards: Professional, Friendly, Playful, Clearer, Shorter.
  List<WriterStyle> get styles => WriterPrompts.styles(_info.template);

  /// Where the card of [style] is. Idle means it waits its turn (see [stylesQueued]).
  WriterStyleState styleState(WriterStyle style) => _styleStates[style] ?? WriterStyleState.idle;

  /// The version in [style], once it came back (also when it reads like the fix).
  String? styleText(WriterStyle style) => _styleTexts[style];

  /// The styles are being made one after another. False once they were stopped (a card was tapped, Stop): a style
  /// that is still idle then has no card.
  bool get stylesQueued => _stylesQueued;

  /// The styles can be made (the fix is done: a result or "looks good" shows).
  bool get stylesReady => _view == WriterView.result || _view == WriterView.looksGood;

  /// Why the view is [WriterView.error]: 'failed', 'load_failed', 'unsupported', 'busy', 'too_long', 'changed'.
  String get errorCode => _errorCode;

  /// Try again helps (not on a phone that cannot run it).
  bool get canRetry => _errorCode != 'unsupported';

  bool get disposed => _disposed;

  // ---- Start ----------------------------------------------------------------------------------------------------

  /// Reads the sentence and asks for the fix. Also the body of Try again. Does nothing once disposed.
  Future<void> start() async {
    if (_disposed) return;
    final run = ++_run;
    _clearResult();
    if (fieldBlocked?.call() ?? false) {
      onClose?.call();
      return;
    }
    switch (_info.availability) {
      case WriterAvailability.notBuilt:
        return _fail('unsupported');
      case WriterAvailability.noPack:
        return _set(WriterView.noPack);
      case WriterAvailability.ready:
        if (!WriterPrompts.supports(_info.template)) return _fail('unsupported');
    }

    _set(WriterView.working);
    String before;
    String after;
    try {
      prepareEdit?.call();
      before = await editor.getTextBeforeCursor(kWriterWindow) ?? '';
      after = await editor.getTextAfterCursor(kWriterWindow) ?? '';
    } on Object {
      if (_stale(run)) return;
      return _fail('failed');
    }
    if (_stale(run)) return;
    final sentence = WriterSentence.find(before, after);
    if (sentence == null) return _set(WriterView.empty);
    if (sentence.tooLong) return _fail('too_long');
    _sentence = sentence;
    notifyListeners();
    await _check(run, sentence.text);
  }

  /// Try again: reads the text again and asks with a little randomness, so the answer can differ.
  Future<void> retry() {
    _tries++;
    return start();
  }

  /// Packs changed (the user got the pack): asks the host again and starts when the pack is there now.
  Future<void> refreshInfo() async {
    if (_disposed) return;
    try {
      final next = await host.writerInfo();
      if (_disposed) return;
      _info = next;
      if (next.availability == WriterAvailability.ready) onPackReady?.call();
      if (_view == WriterView.noPack && next.availability == WriterAvailability.ready) await start();
    } on Object {
      // Keep what is showing.
    }
  }

  // ---- The fix --------------------------------------------------------------------------------------------------

  Future<void> _check(int run, String text) async {
    final prompt = WriterPrompts.fix(template: _info.template, bos: _info.bos, text: text);
    if (prompt == null) return _fail('unsupported');
    // The fixed sentence is about as long as the typed one; other scripts need more tokens per character.
    final maxTokens = math.min(text.length + 32, 400).clamp(48, 400);
    var rejected = false;
    for (var attempt = 0; attempt < kFixAttempts; attempt++) {
      final random = attempt > 0 || _tries > 0;
      final result = await _generate(
        run,
        WriterRequestMessage(
          cachePrefix: prompt.cachePrefix,
          prompt: prompt.prompt,
          maxTokens: maxTokens,
          temperature: random ? 0.5 : 0,
          seed: _tries * 17 + attempt,
          stopAtNewline: true,
        ),
      );
      if (result == null) return;
      switch (result.status) {
        case 'ok':
          switch (judgeFix(text, result.text)) {
            case FixAccepted(text: final fixedText):
              _fixed = fixedText;
              _diff = wordDiff(text, fixedText);
              _fixAlt = WriterAlternative(kind: WriterAltKind.fix, text: fixedText, diff: _diff);
              _set(WriterView.result);
              return _more(run);
            case FixUnchanged():
              _set(WriterView.looksGood);
              return _more(run);
            case FixRejected():
              rejected = true;
          }
        case 'stopped':
          return;
        case 'no_pack':
          _info = WriterInfoMessage(availability: WriterAvailability.noPack, template: '', bos: '', modelName: '');
          return _set(WriterView.noPack);
        case 'unsupported' || 'load_failed' || 'busy':
          return _fail(result.status);
        default:
          return _fail('failed');
      }
    }
    if (rejected) _fail('failed');
  }

  // ---- The other versions ---------------------------------------------------------------------------------------

  /// After the fix is shown: the style versions one after another.
  Future<void> _more(int run) async {
    _stylesQueued = styles.isNotEmpty;
    notifyListeners();
    for (final style in styles) {
      if (_stale(run) || !_stylesQueued) break;
      await askStyle(style);
    }
  }

  /// Stops making the styles that have not started (the next request is not asked). A request that is running
  /// finishes; the cards that were not made show nothing.
  void _stopQueue() {
    if (!_stylesQueued) return;
    _stylesQueued = false;
    notifyListeners();
  }

  /// Makes the version of the sentence in [style]: one request, checked by the loose guards. A version that reads
  /// like the fix still counts; only an empty or rejected answer, or a failed request, leaves the card as none (a
  /// tap on it calls this again, now with a little randomness). Does nothing while the card is being made or
  /// shows, or before the fix is done.
  Future<void> askStyle(WriterStyle style) async {
    if (_disposed || !stylesReady || !styles.contains(style)) return;
    final state = styleState(style);
    if (state == WriterStyleState.working || state == WriterStyleState.done) return;
    final text = _sentence?.text ?? '';
    final prompt = WriterPrompts.rewrite(template: _info.template, bos: _info.bos, text: text, style: style);
    if (text.isEmpty || prompt == null) return;
    final run = _run;
    // The first try is greedy (after Try again: a little random); a second tap on a card that found nothing is too.
    final tries = (_styleTries[style] ?? 0) + _tries;
    _styleTries[style] = (_styleTries[style] ?? 0) + 1;
    _setStyle(style, WriterStyleState.working);
    final result = await _generate(
      run,
      WriterRequestMessage(
        cachePrefix: prompt.cachePrefix,
        prompt: prompt.prompt,
        maxTokens: math.min(text.length + 48, 400).clamp(48, 400),
        temperature: tries > 0 ? 0.5 : 0,
        seed: tries * 17 + 5 + style.index,
        stopAtNewline: true,
      ),
    );
    if (result == null) return;
    final verdict = result.status == 'ok' ? judgeFix(text, result.text, loose: true) : null;
    // The model gave the typed sentence back (it needs no change in that style): that is a version too.
    final version = switch (verdict) {
      FixAccepted(text: final accepted) => accepted,
      FixUnchanged() => text.trim(),
      _ => null,
    };
    if (version != null && version.isNotEmpty) {
      _styleTexts[style] = version;
      _setStyle(style, WriterStyleState.done);
    } else {
      _setStyle(style, WriterStyleState.none);
    }
  }

  void _setStyle(WriterStyle style, WriterStyleState state) {
    _styleStates = {..._styleStates, style: state};
    notifyListeners();
  }

  // ---- Requests -------------------------------------------------------------------------------------------------

  /// One request, after the ones asked for before it are done (the helper runs one at a time). Null when the run is
  /// over (stopped, closed or replaced by a newer one): the caller returns.
  Future<WriterResultMessage?> _generate(int run, WriterRequestMessage request) {
    final mine = _turn.then((_) => _generateNow(run, request));
    _turn = mine.then<void>((_) {}, onError: (Object _) {});
    return mine;
  }

  Future<WriterResultMessage?> _generateNow(int run, WriterRequestMessage request) async {
    if (_stale(run)) return null;
    _used = true;
    WriterResultMessage result;
    try {
      result = await host.writerGenerate(request).timeout(timeout);
    } on TimeoutException {
      unawaited(_stopQuietly());
      result = WriterResultMessage(status: 'failed', text: '', millis: 0);
    } on Object {
      result = WriterResultMessage(status: 'failed', text: '', millis: 0);
    }
    return _stale(run) ? null : result;
  }

  bool _stale(int run) => _disposed || run != _run;

  /// Stops the request that is running (Stop, or the panel closing). The answer, if it still comes, is ignored.
  void stop() {
    if (_disposed) return;
    _run++;
    _stylesQueued = false;
    _stopStyles();
    if (_used) unawaited(_stopQuietly());
  }

  Future<void> _stopQuietly() async {
    try {
      await host.writerStop();
    } on Object {
      // The helper may already be gone.
    }
  }

  // ---- Editing --------------------------------------------------------------------------------------------------

  /// Puts the fixed sentence in place of the typed one (Replace).
  Future<void> replace() => _view == WriterView.result ? use(_fixed) : Future<void>.value();

  /// Puts the version [alt] in place of the typed sentence (a tapped card).
  Future<void> pick(WriterAlternative alt) => use(alt.text);

  /// Puts [replacement] in place of the typed sentence. Checks first that the sentence is still there.
  Future<void> use(String replacement) async {
    if ((_view != WriterView.result && _view != WriterView.looksGood) || _editing || _disposed) return;
    final sentence = _sentence;
    if (sentence == null || replacement.isEmpty) return;
    _editing = true;
    // The panel closes after this edit: no more styles are asked for meanwhile.
    _stopQueue();
    try {
      if (fieldBlocked?.call() ?? false) return onClose?.call();
      prepareEdit?.call();
      final before = await editor.getTextBeforeCursor(kWriterWindow) ?? '';
      final after = await editor.getTextAfterCursor(kWriterWindow) ?? '';
      if (_disposed) return;
      final now = WriterSentence.find(before, after);
      if (now == null || now.text != sentence.text) {
        _run++;
        return _fail('changed');
      }
      final committed = now.committed(replacement);
      await editor.beginBatchEdit();
      await editor.deleteSurroundingText(now.deleteBefore, now.deleteAfter);
      await editor.commitText(committed);
      await editor.endBatchEdit();
      afterEdit?.call();
      onReplaced?.call(WriterReplacement(committed: committed, restored: now.committed(now.text)));
      onClose?.call();
    } on Object {
      if (!_disposed) {
        _run++;
        _fail('failed');
      }
    } finally {
      _editing = false;
    }
  }

  // ---- State ----------------------------------------------------------------------------------------------------

  void _clearResult() {
    _sentence = null;
    _fixed = '';
    _diff = const [];
    _fixAlt = null;
    _styleTexts.clear();
    _styleStates = const {};
    _stylesQueued = false;
    _styleTries.clear();
  }

  /// Cards that were being made go back to idle (their answer will be ignored).
  void _stopStyles() {
    _styleStates = {
      for (final e in _styleStates.entries)
        if (e.value != WriterStyleState.working) e.key: e.value,
    };
  }

  void _fail(String code) {
    _errorCode = code;
    _stylesQueued = false;
    _stopStyles();
    _set(WriterView.error);
  }

  void _set(WriterView next) {
    if (_disposed) return;
    _view = next;
    notifyListeners();
  }

  /// Stops a running request and frees the model's memory. Call when the panel closes.
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _run++;
    if (_used) unawaited(_releaseQuietly());
    super.dispose();
  }

  Future<void> _releaseQuietly() async {
    try {
      await host.writerStop();
      await host.writerRelease();
    } on Object {
      // Nothing is left to free.
    }
  }
}
