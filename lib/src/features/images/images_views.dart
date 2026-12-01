// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Images panel's looks (layout B, "big picture"; prototype `.design/images_panel_body.html`): the header, the
// prompt line over the keys, and the picture views (making, result, error, no pack). Everything is painted with
// KeyboardThemeData, so Dark Glass, Light Glass, Lime Glass and the legacy themes all match the keys. English
// text is written in place, like the translator and the other keyboard panels.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../../app/onboarding/booboard_mascot.dart';
import '../../keyboard/view/keyboard_metrics.dart';
import '../../theme/keyboard_theme_data.dart';
import 'images_controller.dart';
import 'images_flow.dart';

/// Height of the prompt line under the header while typing, taken from the key rows.
const double imagesPromptRowHeight = 56;

const double _headerHeight = KeyboardMetrics.stripHeight;
const Color _lime = Color(0xFFE3F794);
const Color _toastText = Color(0xFFF3F1EC);

/// Colours and text styles taken from the keyboard theme.
class ImagesLook {
  const ImagesLook(this.theme);

  final KeyboardThemeData theme;

  bool get dark => theme.brightness == Brightness.dark;
  Color get ink => theme.letterKey.label;
  Color get muted => ink.withValues(alpha: 0.68);
  Color get primaryFill => theme.actionKey.fill;
  Color get primaryLabel => theme.actionKey.label;

  /// The progress ring and the highlight: lime on dark themes, ink on light ones (lime has too little contrast).
  Color get accent => dark ? theme.actionKey.fill : theme.letterKey.label;

  Color get warn => dark ? const Color(0xFFF2A65A) : const Color(0xFFB3600A);

  TextStyle text({double size = 14, Color? color, FontWeight? weight}) => TextStyle(
    fontFamily: theme.fontFamily,
    fontSize: size,
    height: 1.25,
    color: color ?? ink,
    fontWeight: weight ?? FontWeight.w500,
    decoration: TextDecoration.none,
  );

  TextStyle serif(double size, {Color? color}) => TextStyle(
    fontFamily: 'Fraunces',
    fontSize: size,
    height: 1.05,
    letterSpacing: -size * 0.02,
    color: color ?? ink,
    fontVariations: const [FontVariation('wght', 400), FontVariation('SOFT', 100), FontVariation('opsz', 144)],
    decoration: TextDecoration.none,
  );

  BoxDecoration glass(double radius, {Border? border}) => BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [theme.letterKey.fillTop ?? theme.letterKey.fill, theme.letterKey.fill],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: border ?? Border.all(color: theme.letterKey.border ?? theme.suggestionDivider),
  );
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _Header extends StatelessWidget {
  const _Header({required this.look, required this.onBack});

  final ImagesLook look;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _headerHeight,
    child: Row(
      children: [
        Semantics(
          container: true,
          button: true,
          label: 'Back to the keys',
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onBack,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(Icons.arrow_back, size: 22, color: look.theme.toolbarIcon),
            ),
          ),
        ),
        Semantics(
          header: true,
          label: 'Images',
          excludeSemantics: true,
          child: Text('Images', textScaler: TextScaler.noScaling, style: look.serif(22)),
        ),
        const Spacer(),
        Semantics(
          label: 'Works offline',
          excludeSemantics: true,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            margin: const EdgeInsets.only(right: 4),
            decoration: BoxDecoration(
              color: look.theme.suggestionDivider,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: look.theme.letterKey.border ?? look.theme.suggestionDivider),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.wifi_off, size: 14, color: look.muted),
                const SizedBox(width: 5),
                Text(
                  'Offline',
                  textScaler: TextScaler.noScaling,
                  style: look.text(size: 12, color: look.muted),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Typing: header and prompt line over the keys
// ---------------------------------------------------------------------------

class ImagesPromptBar extends StatelessWidget {
  const ImagesPromptBar({super.key, required this.flow, required this.theme, required this.size});

  final ImagesFlow flow;
  final KeyboardThemeData theme;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final look = ImagesLook(theme);
    final text = flow.prompt;
    final enabled = flow.canMake;
    final rowHeight = math.max(0.0, size.height - _headerHeight);
    final boxHeight = math.max(30.0, rowHeight - 8);
    final button = math.min(40.0, boxHeight - 6);
    return _ImagesTheme(
      theme: theme,
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _Header(look: look, onBack: flow.close),
            ),
            SizedBox(
              height: rowHeight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                child: Container(
                  height: boxHeight,
                  decoration: look.glass(
                    boxHeight / 2,
                    border: Border.all(color: look.accent.withValues(alpha: 0.8), width: 1.5),
                  ),
                  padding: EdgeInsets.fromLTRB(16, 0, (boxHeight - button) / 2 - 1, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          container: true,
                          textField: true,
                          label: text.isEmpty ? 'Describe a picture' : 'Your words: $text',
                          excludeSemantics: true,
                          child: ClipRect(
                            child: _TailText(text: text, hint: 'Describe a picture', look: look),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _Btn(
                        label: 'Make',
                        semantics: 'Make the picture',
                        icon: Icons.auto_awesome,
                        height: button,
                        primary: true,
                        onTap: enabled ? flow.make : null,
                        padding: 16,
                        fontSize: 16,
                        center: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One line of typed text: short text sits at the left, long text shows its end (with the caret), like a phone's
/// single-line field.
class _TailText extends StatelessWidget {
  const _TailText({required this.text, required this.hint, required this.look});

  final String text;
  final String hint;
  final ImagesLook look;

  @override
  Widget build(BuildContext context) {
    final style = look.text(size: 16, weight: FontWeight.w400);
    if (text.isEmpty) {
      return Row(
        children: [
          _caret(look),
          const SizedBox(width: 2),
          Flexible(
            child: Text(
              hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: TextScaler.noScaling,
              style: style.copyWith(color: look.muted),
            ),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: TextScaler.noScaling,
          maxLines: 1,
        )..layout();
        final fits = painter.width + 6 <= box.maxWidth;
        painter.dispose();
        final line = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, maxLines: 1, softWrap: false, textScaler: TextScaler.noScaling, style: style),
            _caret(look),
          ],
        );
        if (fits) return Align(alignment: Alignment.centerLeft, child: line);
        return OverflowBox(alignment: Alignment.centerRight, minWidth: 0, maxWidth: double.infinity, child: line);
      },
    );
  }

  static Widget _caret(ImagesLook look) =>
      Container(width: 2, height: 20, margin: const EdgeInsets.only(left: 1), color: look.theme.trailStart);
}

// ---------------------------------------------------------------------------
// Buttons
// ---------------------------------------------------------------------------

class _Btn extends StatefulWidget {
  const _Btn({
    required this.label,
    required this.semantics,
    required this.onTap,
    this.icon,
    this.height = 40,
    this.primary = false,
    this.highlighted = false,
    this.quiet = false,
    this.center = false,
    this.padding = 14,
    this.fontSize = 15,
  });

  final String label;
  final String semantics;
  final IconData? icon;
  final VoidCallback? onTap;
  final double height;
  final bool primary;
  final bool highlighted;
  final bool quiet;
  final bool center;
  final double padding;
  final double fontSize;

  @override
  State<_Btn> createState() => _BtnState();
}

class _BtnState extends State<_Btn> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final look = ImagesLook(_themeOf(context));
    final w = widget;
    final enabled = w.onTap != null;
    final Color labelColor = w.primary
        ? look.primaryLabel
        : w.quiet
        ? look.muted
        : look.ink;
    final content = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: w.center ? Alignment.center : Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (w.icon != null) ...[
            Icon(w.icon, size: w.quiet ? 16 : 20, color: labelColor),
            SizedBox(width: w.quiet ? 6 : 8),
          ],
          Text(
            w.label,
            maxLines: 1,
            textScaler: TextScaler.noScaling,
            style: look.text(
              size: w.fontSize,
              color: labelColor,
              weight: w.primary ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
    BoxDecoration? decoration;
    if (w.quiet) {
      decoration = null;
    } else if (w.primary) {
      decoration = BoxDecoration(
        color: look.primaryFill,
        borderRadius: BorderRadius.circular(w.height / 2),
        border: Border.all(color: look.theme.actionKey.border ?? look.primaryFill),
      );
    } else if (w.highlighted) {
      decoration = BoxDecoration(
        color: look.theme.actionKey.fill.withValues(alpha: look.dark ? 0.16 : 0.55),
        borderRadius: BorderRadius.circular(w.height / 2),
        border: Border.all(color: look.accent, width: 2),
        boxShadow: [BoxShadow(color: look.theme.actionKey.fill.withValues(alpha: 0.4), blurRadius: 14)],
      );
    } else {
      decoration = look.glass(w.height / 2);
    }
    final inset = w.highlighted ? w.padding - 1 : w.padding;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: w.semantics,
      excludeSemantics: true,
      onTap: w.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: enabled ? () => setState(() => _down = false) : null,
        onTap: w.onTap,
        child: Opacity(
          opacity: enabled ? (_down ? 0.75 : 1) : 0.45,
          child: Container(
            height: w.height,
            padding: EdgeInsets.symmetric(horizontal: inset),
            alignment: w.center ? Alignment.center : Alignment.centerLeft,
            decoration: decoration,
            child: content,
          ),
        ),
      ),
    );
  }
}

/// The theme travels down in an inherited widget so the buttons do not each need it.
class _ImagesTheme extends InheritedWidget {
  const _ImagesTheme({required this.theme, required super.child});

  final KeyboardThemeData theme;

  @override
  bool updateShouldNotify(_ImagesTheme old) => old.theme != theme;
}

KeyboardThemeData _themeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ImagesTheme>()!.theme;

// ---------------------------------------------------------------------------
// Picture views
// ---------------------------------------------------------------------------

/// The full-area panel: making, result, error or no pack, chosen by [ImagesFlow.view].
///
/// [flagged] is the seam for the picture checker (Phase 3): when true the picture is blurred. There is no
/// "Show anyway" yet and nothing sets it.
class ImagesPictureView extends StatelessWidget {
  const ImagesPictureView({
    super.key,
    required this.flow,
    required this.theme,
    required this.size,
    this.flagged = false,
  });

  final ImagesFlow flow;
  final KeyboardThemeData theme;
  final Size size;
  final bool flagged;

  @override
  Widget build(BuildContext context) {
    final look = ImagesLook(theme);
    final view = flow.view;
    final withPrompt = view == ImagesView.making || view == ImagesView.result || view == ImagesView.error;
    return _ImagesTheme(
      theme: theme,
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Column(
            children: [
              _Header(look: look, onBack: flow.close),
              if (withPrompt)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 6),
                  child: _SlimPrompt(
                    look: look,
                    text: flow.prompt,
                    editable: view != ImagesView.making,
                    onTap: flow.edit,
                  ),
                ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => switch (view) {
                    ImagesView.making => _MakingBody(flow: flow, look: look, box: box),
                    ImagesView.result => _ResultBody(flow: flow, look: look, box: box, flagged: flagged),
                    ImagesView.error => _ErrorBody(flow: flow, look: look, box: box),
                    _ => _NoPackBody(flow: flow, look: look, box: box),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The prompt as one slim line above the picture. Tap it (result and error views) to go back to typing.
class _SlimPrompt extends StatelessWidget {
  const _SlimPrompt({required this.look, required this.text, required this.editable, required this.onTap});

  final ImagesLook look;
  final String text;
  final bool editable;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final line = Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: look.glass(17),
      child: Row(
        children: [
          Icon(editable ? Icons.edit_outlined : Icons.auto_awesome, size: 16, color: look.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textScaler: TextScaler.noScaling,
              style: look.text(size: 14, weight: FontWeight.w400),
            ),
          ),
        ],
      ),
    );
    if (!editable) {
      return Semantics(
        label: 'Your words: $text',
        excludeSemantics: true,
        child: Opacity(opacity: 0.7, child: line),
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: 'Edit your words: $text',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: line),
    );
  }
}

/// How wide the square picture is: as tall as the area, but leaving room for the buttons beside it.
double _pictureSide(BoxConstraints box) => math.max(60.0, math.min(box.maxHeight, (box.maxWidth - 12) * 0.56));

// ---- Making ----------------------------------------------------------------------------------------------------

class _MakingBody extends StatelessWidget {
  const _MakingBody({required this.flow, required this.look, required this.box});

  final ImagesFlow flow;
  final ImagesLook look;
  final BoxConstraints box;

  @override
  Widget build(BuildContext context) {
    final s = flow.state;
    var step = 1;
    var steps = 4;
    var fraction = 0.04;
    if (s is ImagesMaking) {
      if (s.steps > 0) steps = s.steps;
      switch (s.phase) {
        case ImagesPhase.loading:
          break;
        case ImagesPhase.sampling:
          step = s.step.clamp(1, steps);
          fraction = step / steps * 0.92;
        case ImagesPhase.decoding:
          step = steps;
          fraction = 0.96;
      }
    }
    final side = _pictureSide(box);
    final ring = math.min(132.0, side * 0.62);
    return Row(
      children: [
        Semantics(
          container: true,
          liveRegion: true,
          label: 'Making picture, step $step of $steps',
          excludeSemantics: true,
          child: _Breathing(
            look: look,
            child: Container(
              width: side,
              height: side,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: look.theme.letterKey.border ?? look.theme.suggestionDivider),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [look.theme.letterKey.fillTop ?? look.theme.letterKey.fill, look.theme.letterKey.fill],
                ),
              ),
              child: _Ring(look: look, size: ring, fraction: fraction),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                // Scales down instead of overflowing when the text is wide or the keyboard is short.
                child: LayoutBuilder(
                  builder: (context, area) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: area.maxWidth,
                      child: ExcludeSemantics(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 2),
                            Text(
                              'Step $step of $steps',
                              textScaler: TextScaler.noScaling,
                              style: look.text(size: 18, weight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text('Making your picture', textScaler: TextScaler.noScaling, style: look.text(size: 13)),
                            const SizedBox(height: 6),
                            Text(
                              'A minute or two · stays on this phone',
                              textScaler: TextScaler.noScaling,
                              style: look.text(size: 12.5, color: look.muted, weight: FontWeight.w400),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _stopButton(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stopButton() => _Btn(
    label: flow.stopping ? 'Stopping' : 'Stop',
    semantics: 'Stop making the picture',
    icon: Icons.stop_rounded,
    onTap: flow.stopping ? null : flow.stop,
  );
}

class _Ring extends StatelessWidget {
  const _Ring({required this.look, required this.size, required this.fraction});

  final ImagesLook look;
  final double size;
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: fraction),
      duration: still ? Duration.zero : const Duration(milliseconds: 500),
      builder: (context, value, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(value, look.accent, look.ink.withValues(alpha: 0.12), size * 0.068),
          child: Center(
            child: Text('${(value * 100).round()}%', textScaler: TextScaler.noScaling, style: look.serif(size * 0.23)),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction, this.color, this.track, this.stroke);

  final double fraction;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset(stroke / 2, stroke / 2) & Size(size.width - stroke, size.height - stroke);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = track);
    if (fraction > 0) {
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * fraction.clamp(0, 1), false, paint..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track || old.stroke != stroke;
}

/// A soft glow that slowly breathes around the picture while it is being made (still when animations are off).
class _Breathing extends StatefulWidget {
  const _Breathing({required this.look, required this.child});

  final ImagesLook look;
  final Widget child;

  @override
  State<_Breathing> createState() => _BreathingState();
}

class _BreathingState extends State<_Breathing> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1700));
  bool _running = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still && _running) {
      _c.stop();
      _running = false;
    } else if (!still && !_running) {
      unawaited(_c.repeat(reverse: true));
      _running = true;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (context, child) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: widget.look.theme.actionKey.fill.withValues(alpha: (widget.look.dark ? 0.28 : 0.6) * _c.value),
            blurRadius: 30,
          ),
        ],
      ),
      child: child,
    ),
  );
}

// ---- Result ----------------------------------------------------------------------------------------------------

class _ResultBody extends StatelessWidget {
  const _ResultBody({required this.flow, required this.look, required this.box, required this.flagged});

  final ImagesFlow flow;
  final ImagesLook look;
  final BoxConstraints box;
  final bool flagged;

  @override
  Widget build(BuildContext context) {
    final side = _pictureSide(box);
    final s = flow.state;
    final path = s is ImagesDone ? s.path : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: side,
          height: side,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: look.theme.letterKey.border ?? look.theme.suggestionDivider),
                  boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 18, offset: Offset(0, 6))],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: Semantics(
                    image: true,
                    label: 'Your picture',
                    child: _Picture(path: path, look: look, blurred: flagged),
                  ),
                ),
              ),
              if (flow.toast != null)
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: _Toast(look: look, toast: flow.toast!),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _Buttons(flow: flow, look: look, height: box.maxHeight),
        ),
      ],
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.path, required this.look, required this.blurred});

  final String? path;
  final ImagesLook look;
  final bool blurred;

  @override
  Widget build(BuildContext context) {
    final p = path;
    Widget image = p == null
        ? ColoredBox(color: look.theme.suggestionDivider)
        : Image.file(
            File(p),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stack) => ColoredBox(
              color: look.theme.suggestionDivider,
              child: Center(child: Icon(Icons.broken_image_outlined, size: 32, color: look.muted)),
            ),
          );
    if (blurred) image = ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: image);
    return image;
  }
}

class _Buttons extends StatelessWidget {
  const _Buttons({required this.flow, required this.look, required this.height});

  final ImagesFlow flow;
  final ImagesLook look;
  final double height;

  @override
  Widget build(BuildContext context) {
    // Stacked like the prototype when there is room; two to a row when the keyboard is short.
    final stacked = height >= 216;
    final need = stacked ? 216.0 : 158.0;
    final k = (height / need).clamp(0.62, 1.0);
    final saved = flow.saved;
    final insert = _Btn(
      label: 'Insert',
      semantics: 'Insert picture into the app',
      icon: Icons.add_photo_alternate_outlined,
      primary: true,
      height: (stacked ? 46 : 44) * k,
      fontSize: 16,
      onTap: flow.insert,
    );
    final again = _Btn(
      label: 'Make again',
      semantics: 'Make the picture again',
      icon: Icons.refresh,
      height: 40 * k,
      onTap: flow.make,
    );
    final save = _Btn(
      label: saved ? 'Saved' : 'Save',
      semantics: saved ? 'Picture saved' : 'Save picture',
      icon: saved ? Icons.check : Icons.download_outlined,
      height: 40 * k,
      center: !stacked,
      padding: stacked ? 14 : 6,
      onTap: flow.save,
    );
    final share = _Btn(
      label: 'Share',
      semantics: 'Share picture',
      icon: Icons.share_outlined,
      highlighted: flow.highlightShare,
      height: 40 * k,
      center: !stacked,
      padding: stacked ? 14 : 6,
      onTap: flow.share,
    );
    final report = _Btn(
      label: 'Report',
      semantics: 'Report this picture',
      icon: Icons.flag_outlined,
      quiet: true,
      center: true,
      height: (stacked ? 30 : 26) * k,
      fontSize: 13,
      onTap: flow.report,
    );
    final gap = SizedBox(height: (stacked ? 6 : 4) * k);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        insert,
        gap,
        again,
        gap,
        if (stacked) ...[
          save,
          gap,
          share,
        ] else
          Row(
            children: [
              Expanded(child: save),
              const SizedBox(width: 4),
              Expanded(child: share),
            ],
          ),
        const Spacer(),
        report,
      ],
    );
  }
}

class _Toast extends StatelessWidget {
  const _Toast({required this.look, required this.toast});

  final ImagesLook look;
  final ImagesToast toast;

  @override
  Widget build(BuildContext context) {
    final icon = switch (toast.kind) {
      ImagesToastKind.info => Icons.info_outline,
      ImagesToastKind.done => Icons.check_circle_outline,
      ImagesToastKind.warn => Icons.error_outline,
    };
    return Semantics(
      liveRegion: true,
      container: true,
      label: toast.text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
        decoration: BoxDecoration(
          color: look.dark ? const Color(0xF53C353A) : const Color(0xF0161015),
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 16, offset: Offset(0, 6))],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 17, color: _lime),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                toast.text,
                textScaler: TextScaler.noScaling,
                style: look.text(size: 12, color: _toastText, weight: FontWeight.w400),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Error -----------------------------------------------------------------------------------------------------

class _ErrorBody extends StatelessWidget {
  const _ErrorBody({required this.flow, required this.look, required this.box});

  final ImagesFlow flow;
  final ImagesLook look;
  final BoxConstraints box;

  @override
  Widget build(BuildContext context) {
    final s = flow.state;
    final code = s is ImagesFailed ? s.code : 'failed';
    final message = imagesErrorText(code);
    final roomy = box.maxHeight >= 190;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.min(box.maxWidth, 320)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                liveRegion: true,
                container: true,
                label: 'That one did not work. $message',
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (roomy) ...[
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFFE8913A).withValues(alpha: 0.18),
                        ),
                        child: Icon(Icons.warning_amber_rounded, size: 26, color: look.warn),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      'That one didn’t work',
                      textAlign: TextAlign.center,
                      textScaler: TextScaler.noScaling,
                      style: look.serif(21),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      textScaler: TextScaler.noScaling,
                      style: look.text(size: 14, color: look.muted, weight: FontWeight.w400).copyWith(height: 1.35),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (code != 'unsupported')
                _Btn(
                  label: 'Try again',
                  semantics: 'Try again',
                  icon: Icons.refresh,
                  primary: true,
                  height: 44,
                  fontSize: 16,
                  padding: 22,
                  center: true,
                  onTap: flow.make,
                ),
              const SizedBox(height: 8),
              ExcludeSemantics(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.keyboard_outlined, size: 14, color: look.muted),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Your keyboard keeps working',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textScaler: TextScaler.noScaling,
                        style: look.text(size: 12, color: look.muted, weight: FontWeight.w400),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- No pack ---------------------------------------------------------------------------------------------------

class _NoPackBody extends StatelessWidget {
  const _NoPackBody({required this.flow, required this.look, required this.box});

  final ImagesFlow flow;
  final ImagesLook look;
  final BoxConstraints box;

  @override
  Widget build(BuildContext context) {
    final italic = look
        .serif(24, color: look.dark ? _lime : look.ink)
        .copyWith(
          fontStyle: FontStyle.italic,
          fontVariations: const [
            FontVariation('wght', 400),
            FontVariation('SOFT', 100),
            FontVariation('opsz', 144),
            FontVariation('WONK', 1),
          ],
        );
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: math.min(box.maxWidth, 340)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BooBoardMascot(size: 74, backdrop: false, label: 'Boo'),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          header: true,
                          label: 'Get the Images pack',
                          excludeSemantics: true,
                          child: Text.rich(
                            TextSpan(
                              text: 'Get the ',
                              style: look.serif(24),
                              children: [
                                TextSpan(text: 'Images', style: italic),
                                const TextSpan(text: ' pack'),
                              ],
                            ),
                            textScaler: TextScaler.noScaling,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'About 1.7 GB. Downloaded once, then it works offline.',
                          textScaler: TextScaler.noScaling,
                          style: look
                              .text(size: 13.5, color: look.muted, weight: FontWeight.w400)
                              .copyWith(height: 1.35),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _Btn(
                label: 'Get pack',
                semantics: 'Get the Images pack',
                icon: Icons.download_outlined,
                primary: true,
                height: 46,
                fontSize: 16,
                padding: 22,
                center: true,
                onTap: flow.getPack,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.open_in_new, size: 14, color: look.muted),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Opens the Packs screen in BooBoard',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: look.text(size: 12, color: look.muted, weight: FontWeight.w400),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
