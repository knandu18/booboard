// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: the strip above the keys (prototype `.design/writer_panel_body.html`). One glass card in place of the
// suggestion strip, the normal keys stay under it. It shows one of six views (see [WriterView]): no pack, empty
// field, checking (with Stop), the fixed sentence (with Replace and the Finish chips), "Looks good", and an error
// (with Try again). Everything is painted with KeyboardThemeData, like the Images panel.
//
// The strip takes a little height from the key rows ([extraStripHeight]); the keyboard clamps it to 30% of the
// rows. The card adapts to the height it gets: with less room the sentence shows fewer lines and the small
// "Finish" label goes.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../../keyboard/panels/keyboard_panel.dart';
import '../../theme/keyboard_theme_data.dart';
import '../images/images_views.dart' show ImagesLook;
import 'word_diff.dart';
import 'writer_controller.dart';
import 'writer_flow.dart';

/// Extra height (dp) the strip asks for, on top of the 44 dp strip. The keyboard gives at most 30% of the key rows.
const double writerExtraStripHeight = 80;

/// The strip panel of one [WriterFlow].
class WriterPanel extends KeyboardPanel {
  WriterPanel(this.flow);

  final WriterFlow flow;

  @override
  String get id => 'writer';

  @override
  PanelPlacement get placement => PanelPlacement.strip;

  @override
  double get extraStripHeight => writerExtraStripHeight;

  @override
  Widget build(BuildContext context, PanelContext panel) => WriterStrip(
    controller: flow.controller,
    theme: panel.theme,
    size: panel.size,
    onClose: flow.close,
    onGetPack: flow.getPack,
  );

  @override
  void onClosed() => flow.panelClosed();
}

const double _headH = 30;
const double _chipH = 26;
const double _lineH = 17;

/// The card. Public so tests can build it without a keyboard.
class WriterStrip extends StatelessWidget {
  const WriterStrip({
    super.key,
    required this.controller,
    required this.theme,
    required this.size,
    required this.onClose,
    required this.onGetPack,
  });

  final WriterController controller;
  final KeyboardThemeData theme;
  final Size size;
  final VoidCallback onClose;
  final VoidCallback onGetPack;

  @override
  Widget build(BuildContext context) {
    final look = ImagesLook(theme);
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 2, 6, 4),
        child: DecoratedBox(
          decoration: look.glass(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) => LayoutBuilder(builder: (context, box) => _body(look, box.maxHeight)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(ImagesLook look, double height) {
    final c = controller;
    // Little room (a short keyboard): the small notes under the sentences go.
    final tight = height - _headH < 60;
    switch (c.view) {
      case WriterView.noPack:
        return _View(
          look: look,
          icon: Icons.auto_awesome,
          title: 'Fix + finish',
          action: _Pill(look: look, label: 'Get pack', icon: Icons.download_outlined, primary: true, onTap: onGetPack),
          onClose: onClose,
          child: _Message(
            look: look,
            icon: Icons.inventory_2_outlined,
            text: 'Writing help runs on your phone. It needs a one-time download (about 0.5-1.5 GB).',
            hint: 'Works offline',
            hintIcon: Icons.wifi_off,
            tight: tight,
          ),
        );
      case WriterView.empty:
        return _View(
          look: look,
          icon: Icons.auto_awesome,
          title: 'Fix + finish',
          onClose: onClose,
          child: _Centered(
            look: look,
            text: 'Type a sentence first, then tap the sparkles',
            hint: 'Works offline',
            hintIcon: Icons.wifi_off,
            tight: tight,
          ),
        );
      case WriterView.working:
        return _View(
          look: look,
          icon: Icons.auto_awesome,
          title: 'Checking your sentence...',
          action: _Pill(look: look, label: 'Stop', icon: Icons.stop_circle_outlined, onTap: onClose),
          onClose: onClose,
          child: _Working(look: look, text: c.original, tight: tight),
        );
      case WriterView.error:
        return _View(
          look: look,
          icon: Icons.auto_awesome,
          title: 'Fix + finish',
          action: c.canRetry
              ? _Pill(
                  look: look,
                  label: 'Try again',
                  icon: Icons.refresh,
                  primary: true,
                  onTap: () => unawaited(c.retry()),
                )
              : null,
          onClose: onClose,
          child: _Message(
            look: look,
            icon: Icons.warning_amber_rounded,
            iconColor: look.warn,
            text: writerErrorText(c.errorCode),
            hint: 'Your keyboard keeps working',
            hintIcon: Icons.keyboard_outlined,
            tight: tight,
          ),
        );
      case WriterView.result:
        return _View(
          look: look,
          icon: Icons.auto_awesome,
          title: 'Fixed',
          action: _Pill(
            look: look,
            label: 'Replace',
            icon: Icons.find_replace,
            primary: true,
            onTap: () => unawaited(c.replace()),
          ),
          onClose: onClose,
          child: _Result(look: look, controller: c, height: height, onPick: (idea) => unawaited(c.insertIdea(idea))),
        );
      case WriterView.looksGood:
        return _View(
          look: look,
          icon: Icons.check_circle_outline,
          iconColor: look.accent,
          title: 'Looks good',
          onClose: onClose,
          child: _Result(look: look, controller: c, height: height, onPick: (idea) => unawaited(c.insertIdea(idea))),
        );
    }
  }
}

// ---------------------------------------------------------------------------
// Frame: header row and body
// ---------------------------------------------------------------------------

class _View extends StatelessWidget {
  const _View({
    required this.look,
    required this.icon,
    required this.title,
    required this.onClose,
    required this.child,
    this.iconColor,
    this.action,
  });

  final ImagesLook look;
  final IconData icon;
  final Color? iconColor;
  final String title;
  final Widget? action;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        height: _headH,
        child: Row(
          children: [
            Icon(icon, size: 18, color: iconColor ?? look.muted),
            const SizedBox(width: 7),
            Expanded(
              child: Semantics(
                header: true,
                label: title,
                excludeSemantics: true,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: look.text(size: 15, weight: FontWeight.w600),
                ),
              ),
            ),
            if (action != null) ...[action!, const SizedBox(width: 6)],
            Semantics(
              container: true,
              button: true,
              label: 'Close writing help',
              excludeSemantics: true,
              onTap: onClose,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onClose,
                child: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: look.theme.suggestionDivider),
                  child: Icon(Icons.close, size: 18, color: look.muted),
                ),
              ),
            ),
          ],
        ),
      ),
      Expanded(child: child),
    ],
  );
}

class _Pill extends StatefulWidget {
  const _Pill({required this.look, required this.label, required this.onTap, this.icon, this.primary = false});

  final ImagesLook look;
  final String label;
  final IconData? icon;
  final bool primary;
  final VoidCallback onTap;

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final color = widget.primary ? look.primaryLabel : look.ink;
    return Semantics(
      container: true,
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: Opacity(
          opacity: _down ? 0.75 : 1,
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: widget.primary
                ? BoxDecoration(
                    color: look.primaryFill,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: look.theme.actionKey.border ?? look.primaryFill),
                  )
                : look.glass(15),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.icon != null) ...[Icon(widget.icon, size: 16, color: color), const SizedBox(width: 5)],
                Text(
                  widget.label,
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: look.text(size: 14, color: color, weight: widget.primary ? FontWeight.w600 : FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bodies
// ---------------------------------------------------------------------------

/// An icon and a sentence, with a small note under them.
class _Message extends StatelessWidget {
  const _Message({
    required this.look,
    required this.icon,
    required this.text,
    required this.hint,
    required this.hintIcon,
    required this.tight,
    this.iconColor,
  });

  final ImagesLook look;
  final IconData icon;
  final Color? iconColor;
  final String text;
  final String hint;
  final IconData hintIcon;
  final bool tight;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(iconColor == null ? 11 : 17),
              color: iconColor == null ? look.theme.suggestionDivider : iconColor!.withValues(alpha: 0.18),
            ),
            child: Icon(icon, size: 20, color: iconColor ?? look.ink),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textScaler: TextScaler.noScaling,
              style: look.text(size: 13.5, weight: FontWeight.w400).copyWith(height: 1.25),
            ),
          ),
        ],
      ),
      if (!tight) ...[
        const SizedBox(height: 4),
        Row(
          children: [
            Icon(hintIcon, size: 13, color: look.muted),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: look.text(size: 12, color: look.muted, weight: FontWeight.w400),
              ),
            ),
          ],
        ),
      ],
    ],
  );
}

class _Centered extends StatelessWidget {
  const _Centered({
    required this.look,
    required this.text,
    required this.hint,
    required this.hintIcon,
    required this.tight,
  });

  final ImagesLook look;
  final String text;
  final String hint;
  final IconData hintIcon;
  final bool tight;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
        style: look.text(size: 15, weight: FontWeight.w400).copyWith(height: 1.25),
      ),
      if (!tight) ...[
        const SizedBox(height: 5),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(hintIcon, size: 13, color: look.muted),
            const SizedBox(width: 5),
            Text(
              hint,
              textScaler: TextScaler.noScaling,
              style: look.text(size: 12, color: look.muted, weight: FontWeight.w400),
            ),
          ],
        ),
      ],
    ],
  );
}

/// The checking view: a moving bar, the sentence being checked, and a note that nothing leaves the phone.
class _Working extends StatelessWidget {
  const _Working({required this.look, required this.text, required this.tight});

  final ImagesLook look;
  final String text;
  final bool tight;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _Bar(look: look),
      const SizedBox(height: 7),
      Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
        style: look.text(size: 14.5, color: look.muted, weight: FontWeight.w400),
      ),
      if (!tight) ...[
        const SizedBox(height: 5),
        Row(
          children: [
            Icon(Icons.lock_outline, size: 13, color: look.muted),
            const SizedBox(width: 5),
            Text(
              'Stays on this phone',
              textScaler: TextScaler.noScaling,
              style: look.text(size: 12, color: look.muted, weight: FontWeight.w400),
            ),
          ],
        ),
      ],
    ],
  );
}

/// A bar with a lime stretch sliding along it (still when animations are off).
class _Bar extends StatefulWidget {
  const _Bar({required this.look});

  final ImagesLook look;

  @override
  State<_Bar> createState() => _BarState();
}

class _BarState extends State<_Bar> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));
  bool _running = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still && _running) {
      _c.stop();
      _running = false;
    } else if (!still && !_running) {
      unawaited(_c.repeat());
      _running = true;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 5,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: DecoratedBox(
        decoration: BoxDecoration(color: widget.look.ink.withValues(alpha: 0.12)),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => FractionallySizedBox(
            alignment: Alignment(-1.4 + 2.8 * _c.value, 0),
            widthFactor: 0.38,
            child: DecoratedBox(
              decoration: BoxDecoration(color: widget.look.accent, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The fixed sentence (or the sentence that looks good) and the Finish chips.
class _Result extends StatelessWidget {
  const _Result({required this.look, required this.controller, required this.height, required this.onPick});

  final ImagesLook look;
  final WriterController controller;

  /// The card's inner height, to decide how many lines and whether the "Finish" label fits.
  final double height;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final body = height - _headH;
    // Very little room (a short keyboard): smaller chips, so a line of the sentence still fits.
    final chipH = body < 49 ? 22.0 : _chipH;
    final label = body >= _lineH * 2 + chipH + 22 + 11;
    final used = chipH + 3 + (label ? 14 : 0) + 3;
    final lines = math.max(1, math.min(3, ((body - used) / _lineH).floor()));
    final good = c.view == WriterView.looksGood;
    final base = look
        .text(size: 14, weight: FontWeight.w400, color: good ? look.muted : look.ink)
        .copyWith(height: 1.2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: lines * _lineH + 1,
          child: Semantics(
            label: good ? 'Looks good: ${c.fixed}' : 'Fixed sentence: ${c.fixed}',
            excludeSemantics: true,
            child: SingleChildScrollView(
              child: good
                  ? Text(c.fixed, textScaler: TextScaler.noScaling, style: base)
                  : Text.rich(_diffSpans(look, base, c.diff), textScaler: TextScaler.noScaling),
            ),
          ),
        ),
        const SizedBox(height: 3),
        if (label)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(
              'FINISH',
              textScaler: TextScaler.noScaling,
              style: look
                  .text(size: 11, color: look.muted, weight: FontWeight.w600)
                  .copyWith(letterSpacing: 0.6, height: 1),
            ),
          ),
        const Spacer(),
        _Ideas(look: look, ideas: c.ideas, loading: c.ideasLoading, height: chipH, onPick: onPick),
      ],
    );
  }
}

/// Kept words plain, added words tinted and underlined, removed words struck through and faded.
TextSpan _diffSpans(ImagesLook look, TextStyle base, List<DiffSegment> diff) {
  final spans = <InlineSpan>[];
  for (var i = 0; i < diff.length; i++) {
    final s = diff[i];
    if (i > 0) spans.add(const TextSpan(text: ' '));
    spans.add(
      TextSpan(
        text: s.text,
        style: switch (s.kind) {
          DiffKind.kept => null,
          DiffKind.added => TextStyle(
            fontWeight: FontWeight.w600,
            backgroundColor: look.theme.actionKey.fill.withValues(alpha: look.dark ? 0.22 : 0.7),
            decoration: TextDecoration.underline,
            decorationColor: look.accent,
            decorationThickness: 2,
          ),
          DiffKind.removed => TextStyle(
            color: look.ink.withValues(alpha: 0.5),
            decoration: TextDecoration.lineThrough,
            decorationColor: look.ink.withValues(alpha: 0.5),
          ),
        },
      ),
    );
  }
  return TextSpan(style: base, children: spans);
}

class _Ideas extends StatelessWidget {
  const _Ideas({
    required this.look,
    required this.ideas,
    required this.loading,
    required this.height,
    required this.onPick,
  });

  final ImagesLook look;
  final List<String> ideas;
  final bool loading;
  final double height;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    if (!loading && ideas.isEmpty) {
      return SizedBox(
        height: height,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'No ideas to finish this one',
            textScaler: TextScaler.noScaling,
            style: look.text(size: 12, color: look.muted, weight: FontWeight.w400),
          ),
        ),
      );
    }
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (final idea in ideas)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(right: 5),
                child: _Chip(look: look, text: idea, height: height, onTap: () => onPick(idea)),
              ),
            ),
          if (loading)
            for (var i = ideas.length; i < 3; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: Semantics(
                    label: 'Looking for ideas',
                    excludeSemantics: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: look.ink.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.look, required this.text, required this.height, required this.onTap});

  final ImagesLook look;
  final String text;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: 'Finish with: $text',
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: look.glass(height / 2),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.noScaling,
          style: look.text(size: 12.5, weight: FontWeight.w400),
        ),
      ),
    ),
  );
}
