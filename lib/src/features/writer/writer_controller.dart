// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: the state of one opening of the strip ("Fix + finish"). It reads the sentence around the cursor,
// asks the writer helper (writerGenerate) for a fix and then for up to three ways to finish, checks every answer
// with the guards, and edits the field when the user taps Replace or a Finish chip.
//
// Privacy: the sentence and the answers live only in this object, in memory, while the strip is open. Nothing is
// logged, stored or sent anywhere; the model runs on the phone. The controller never reads a field the caller says
// is blocked (password fields).
//
// One request runs at a time. Each start, stop or retry bumps [_run]; an answer that arrives for an older run is
// ignored. [dispose] stops a running request and releases the model's memory.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../bridge/input_sink.dart';
import '../../bridge/messages.g.dart';
import 'word_diff.dart';
import 'writer_finish.dart';
import 'writer_guard.dart';
import 'writer_prompts.dart';
import 'writer_sentence.dart';

/// What the strip shows.
enum WriterView { noPack, empty, working, result, looksGood, error }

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

  /// How long one request may take before it counts as failed.
  final Duration timeout;

  WriterInfoMessage _info;
  WriterView _view = WriterView.working;
  String _errorCode = 'failed';
  WriterSentence? _sentence;
  String _before = '';
  String _fixed = '';
  List<DiffSegment> _diff = const [];
  List<String> _ideas = const [];
  bool _ideasLoading = false;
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

  /// The ways to finish the sentence found so far.
  List<String> get ideas => _ideas;

  /// More ideas are still being made.
  bool get ideasLoading => _ideasLoading;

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
    _before = before;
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
              _set(WriterView.result);
              return _finish(run);
            case FixUnchanged():
              _set(WriterView.looksGood);
              return _finish(run);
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

  // ---- The ways to finish ---------------------------------------------------------------------------------------

  Future<void> _finish(int run) async {
    final paragraph = WriterSentence.paragraphBefore(_before);
    if (paragraph.trim().isEmpty) return;
    final prompt = WriterPrompts.finish(template: _info.template, bos: _info.bos, textBefore: paragraph);
    if (prompt == null) return;
    _ideas = const [];
    _ideasLoading = true;
    notifyListeners();
    final seen = <String>{};
    for (final attempt in kFinishAttempts) {
      final result = await _generate(
        run,
        WriterRequestMessage(
          cachePrefix: prompt.cachePrefix,
          prompt: prompt.prompt,
          maxTokens: kFinishMaxTokens,
          temperature: attempt.temperature,
          seed: attempt.seed,
          stopAtNewline: true,
        ),
      );
      if (result == null) return;
      if (result.status != 'ok') break;
      final idea = cleanFinish(result.text, paragraph);
      if (idea != null && seen.add(writerWords(idea).join(' '))) {
        _ideas = [..._ideas, idea];
        notifyListeners();
      }
    }
    if (_stale(run)) return;
    _ideasLoading = false;
    notifyListeners();
  }

  // ---- Requests -------------------------------------------------------------------------------------------------

  /// One request. Null when the run is over (stopped, closed or replaced by a newer one): the caller returns.
  Future<WriterResultMessage?> _generate(int run, WriterRequestMessage request) async {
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

  /// Stops the request that is running (Stop, or the strip closing). The answer, if it still comes, is ignored.
  void stop() {
    if (_disposed) return;
    _run++;
    _ideasLoading = false;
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

  /// Puts the fixed sentence in place of the typed one (Replace). Checks first that the sentence is still there.
  Future<void> replace() async {
    if (_view != WriterView.result || _editing || _disposed) return;
    final sentence = _sentence;
    if (sentence == null) return;
    _editing = true;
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
      final committed = now.committed(_fixed);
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

  /// Types [idea] at the cursor (a Finish chip), with a space first when the text before it needs one.
  Future<void> insertIdea(String idea) async {
    if (_editing || _disposed || idea.isEmpty) return;
    _editing = true;
    try {
      if (fieldBlocked?.call() ?? false) return onClose?.call();
      prepareEdit?.call();
      final char = await editor.getTextBeforeCursor(1);
      if (_disposed) return;
      await editor.commitText(finishInsertion(idea, char));
      afterEdit?.call();
      onClose?.call();
    } on Object {
      // The field went away: nothing to do.
    } finally {
      _editing = false;
    }
  }

  // ---- State ----------------------------------------------------------------------------------------------------

  void _clearResult() {
    _sentence = null;
    _before = '';
    _fixed = '';
    _diff = const [];
    _ideas = const [];
    _ideasLoading = false;
  }

  void _fail(String code) {
    _errorCode = code;
    _ideasLoading = false;
    _set(WriterView.error);
  }

  void _set(WriterView next) {
    if (_disposed) return;
    _view = next;
    notifyListeners();
  }

  /// Stops a running request and frees the model's memory. Call when the strip closes.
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
