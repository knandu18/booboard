// SPDX-License-Identifier: GPL-3.0-or-later
//
// Writing help: the panel that takes the whole keyboard area (the strip and the keys are hidden while it shows). One
// glass card with a back arrow, a title and, in the result view, the versions of the sentence as cards: the fix
// first, then one card per style in a fixed order (Professional, Friendly, Playful, Clearer, Shorter: the ones the
// pack can write), which the controller makes one after another. A card that is not ready yet is a muted
// "Writing..." card in its place, so the cards never move when they fill in; one with no good version says so and
// a tap on it tries again. Tap any other card to use it. It shows one of six
// views (see [WriterView]): no pack, empty field, checking (with Stop), the versions, "Looks good" (the sentence as
// typed, still with the style versions), and an error (with Try again). Everything is painted with
// KeyboardThemeData.
//
// The cards scroll when the keyboard is short (landscape, a small height setting); the header stays in place.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons;

import '../../keyboard/panels/keyboard_panel.dart';
import '../../packs/pack_catalog.dart';
import '../../theme/keyboard_theme_data.dart';
import '../shared/pack_getter.dart';
import 'writer_controller.dart';
import 'writer_flow.dart';
import 'writer_look.dart';
import 'writer_prompts.dart';

/// The full panel of one [WriterFlow].
class WriterPanel extends KeyboardPanel {
  WriterPanel(this.flow);

  final WriterFlow flow;

  @override
  String get id => 'writer';

  @override
  PanelPlacement get placement => PanelPlacement.full;

  @override
  Widget build(BuildContext context, PanelContext panel) => WriterFullView(
    controller: flow.controller,
    theme: panel.theme,
    size: panel.size,
    onClose: flow.close,
    packs: flow.packs,
  );

  @override
  void onClosed() => flow.panelClosed();
}

const double _headH = 30;

/// The Download and Import buttons are taller than the header's pills (a bigger tap target).
const double _packButtonH = 40;

/// The name of a style, in the words read out for its card (in capitals on the card).
String writerStyleName(WriterStyle style) => switch (style) {
  WriterStyle.professional => 'Professional',
  WriterStyle.friendly => 'Friendly',
  WriterStyle.playful => 'Playful',
  WriterStyle.clearer => 'Clearer',
  WriterStyle.shorter => 'Shorter',
};

String _cardLabel(WriterAltKind kind) => switch (kind) {
  WriterAltKind.fix => 'FIXED',
  WriterAltKind.professional => 'PROFESSIONAL',
  WriterAltKind.friendly => 'FRIENDLY',
  WriterAltKind.playful => 'PLAYFUL',
  WriterAltKind.clearer => 'CLEARER',
  WriterAltKind.shorter => 'SHORTER',
};

String _cardSemantics(WriterAlternative alt) => switch (alt.kind) {
  WriterAltKind.fix => 'Fixed sentence: ${alt.text}',
  WriterAltKind.professional => 'Professional version: ${alt.text}',
  WriterAltKind.friendly => 'Friendly version: ${alt.text}',
  WriterAltKind.playful => 'Playful version: ${alt.text}',
  WriterAltKind.clearer => 'Clearer version: ${alt.text}',
  WriterAltKind.shorter => 'Shorter version: ${alt.text}',
};

/// The card. Public so tests can build it without a keyboard.
class WriterFullView extends StatelessWidget {
  const WriterFullView({
    super.key,
    required this.controller,
    required this.theme,
    required this.size,
    required this.onClose,
    required this.packs,
  });

  final WriterController controller;
  final KeyboardThemeData theme;
  final Size size;
  final VoidCallback onClose;

  /// Download, Import and the Packs screen for the writing help pack (shown when it is missing).
  final PackGetter packs;

  @override
  Widget build(BuildContext context) {
    final look = WriterLook(theme);
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
        child: DecoratedBox(
          decoration: look.glass(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
            child: ListenableBuilder(
              listenable: Listenable.merge([controller, packs]),
              builder: (context, _) => LayoutBuilder(builder: (context, box) => _body(look, box.maxHeight)),
            ),
          ),
        ),
      ),
    );
  }

  /// No pack: how to get it. Where the store delivers it, one "Get pack" button opens the app's Packs screen;
  /// elsewhere Download (the browser) and Import (the file in Downloads) are two steps, and after Download the
  /// main button is Import.
  Widget _noPack(WriterLook look, bool tight) {
    final pack = kPackCatalog.firstWhere((p) => p.id == WriterFlow.packId);
    final size = formatPackSize(pack.sizeBytes);
    const title = 'Fix + rewrite';
    final storeDelivers = packs.storeDelivers(pack.id);
    if (storeDelivers ?? true) {
      // The store delivers it (the old way), or the host has not answered yet (no buttons until it does).
      return _View(
        look: look,
        icon: Icons.auto_awesome,
        title: title,
        action: storeDelivers == true
            ? _Pill(
                look: look,
                label: 'Get pack',
                semantics: 'Get the writing help pack',
                icon: Icons.download_outlined,
                primary: true,
                onTap: () => unawaited(packs.openPacksScreen()),
              )
            : null,
        onClose: onClose,
        child: _Message(
          look: look,
          icon: Icons.inventory_2_outlined,
          text: 'Writing help runs on your phone. It needs a one-time download of $size.',
          hint: 'Works offline',
          hintIcon: Icons.wifi_off,
          tight: tight,
        ),
      );
    }
    final pending = packs.isPending(pack.id);
    final download = _Pill(
      look: look,
      label: pending ? 'Download again' : 'Download',
      semantics: pending ? 'Download the writing help pack again' : 'Download the writing help pack, $size',
      icon: pending ? null : Icons.download_outlined,
      primary: !pending,
      height: _packButtonH,
      onTap: () => unawaited(packs.download(pack)),
    );
    final import = _Pill(
      look: look,
      label: 'Import',
      semantics: 'Import the writing help pack from Downloads',
      icon: pending ? Icons.folder_open : null,
      primary: pending,
      height: _packButtonH,
      onTap: () => unawaited(packs.importPack(pack)),
    );
    return _View(
      look: look,
      icon: Icons.auto_awesome,
      title: title,
      onClose: onClose,
      child: _Scrolling(
        child: _Message(
          look: look,
          icon: Icons.inventory_2_outlined,
          text: pending
              ? 'Downloaded? Tap Import and pick ${pack.fileName} in Downloads.'
              : 'Writing help runs on your phone. It needs a one-time download of $size.',
          maxLines: 3,
          // No browser: a short note takes the hint's place, even on a short keyboard.
          // After Download the browser note has done its job: the hint goes back to "Works offline".
          hint: packs.noBrowser
              ? 'No browser found to download with'
              : pending
              ? 'Works offline'
              : 'Download opens your browser. The file usually starts by itself. Then come back and tap Import.',
          hintIcon: packs.noBrowser
              ? Icons.warning_amber_rounded
              : pending
              ? Icons.wifi_off
              : Icons.open_in_browser,
          hintColor: packs.noBrowser ? look.warn : null,
          hintLines: 3,
          forceHint: packs.noBrowser,
          tight: tight,
          actions: Wrap(spacing: 8, runSpacing: 6, children: pending ? [import, download] : [download, import]),
        ),
      ),
    );
  }

  Widget _body(WriterLook look, double height) {
    final c = controller;
    // Little room (a short keyboard): the small notes under the sentences go.
    final tight = height - _headH < 70;
    switch (c.view) {
      case WriterView.noPack:
        return _noPack(look, tight);
      case WriterView.empty:
        return _View(
          look: look,
          icon: Icons.auto_awesome,
          title: 'Fix + rewrite',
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
          title: 'Fix + rewrite',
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
          title: 'Pick a version',
          onClose: onClose,
          child: _Result(
            look: look,
            controller: c,
            onUse: (alt) => unawaited(c.pick(alt)),
            onAsk: (style) => unawaited(c.askStyle(style)),
          ),
        );
      case WriterView.looksGood:
        return _View(
          look: look,
          icon: Icons.check_circle_outline,
          iconColor: look.accent,
          title: 'Looks good',
          onClose: onClose,
          child: _Result(
            look: look,
            controller: c,
            onUse: (alt) => unawaited(c.pick(alt)),
            onAsk: (style) => unawaited(c.askStyle(style)),
          ),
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

  final WriterLook look;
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
            Semantics(
              container: true,
              button: true,
              label: 'Back to the keys',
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
                  child: Icon(Icons.arrow_back, size: 18, color: look.muted),
                ),
              ),
            ),
            const SizedBox(width: 9),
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
            if (action != null) ...[const SizedBox(width: 6), action!],
          ],
        ),
      ),
      Expanded(child: child),
    ],
  );
}

class _Pill extends StatefulWidget {
  const _Pill({
    required this.look,
    required this.label,
    required this.onTap,
    this.semantics,
    this.icon,
    this.primary = false,
    this.height = 30,
  });

  final WriterLook look;
  final String label;

  /// What a screen reader says when it is not the visible label.
  final String? semantics;

  /// 30 in the header; 40 for the buttons that carry a step (Download, Import).
  final double height;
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
      label: widget.semantics ?? widget.label,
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
            height: widget.height,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: widget.primary
                ? BoxDecoration(
                    color: look.primaryFill,
                    borderRadius: BorderRadius.circular(widget.height / 2),
                    border: Border.all(color: look.theme.actionKey.border ?? look.primaryFill),
                  )
                : look.glass(widget.height / 2),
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

/// Centres [child] in the room there is, and scrolls when there is less (a short keyboard, a big font).
class _Scrolling extends StatelessWidget {
  const _Scrolling({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight),
        child: Align(alignment: Alignment.centerLeft, child: child),
      ),
    ),
  );
}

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
    this.maxLines = 2,
    this.hintColor,
    this.hintLines = 1,
    this.forceHint = false,
    this.actions,
  });

  final WriterLook look;
  final IconData icon;
  final Color? iconColor;
  final String text;
  final String hint;
  final IconData hintIcon;
  final bool tight;
  final int maxLines;
  final Color? hintColor;
  final int hintLines;

  /// The hint shows even when the keyboard is short (it is a warning, not a nicety).
  final bool forceHint;

  /// Buttons under the message (and its hint).
  final Widget? actions;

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
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              textScaler: TextScaler.noScaling,
              style: look.text(size: 13.5, weight: FontWeight.w400).copyWith(height: 1.25),
            ),
          ),
        ],
      ),
      if (!tight || forceHint) ...[
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(hintIcon, size: 13, color: hintColor ?? look.muted),
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                hint,
                maxLines: hintLines,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: look.text(size: 12, color: hintColor ?? look.muted, weight: FontWeight.w400),
              ),
            ),
          ],
        ),
      ],
      if (actions != null) ...[const SizedBox(height: 8), actions!],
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

  final WriterLook look;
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

  final WriterLook look;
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

  final WriterLook look;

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

/// The versions of the sentence as cards (the fix, then the styles in their fixed order).
class _Result extends StatelessWidget {
  const _Result({required this.look, required this.controller, required this.onUse, required this.onAsk});

  final WriterLook look;
  final WriterController controller;
  final ValueChanged<WriterAlternative> onUse;
  final ValueChanged<WriterStyle> onAsk;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final good = c.view == WriterView.looksGood;
    final base = look.text(size: 14, weight: FontWeight.w400).copyWith(height: 1.25);
    Widget card(WriterAlternative alt) => _Card(
      look: look,
      label: _cardLabel(alt.kind),
      semantics: _cardSemantics(alt),
      onTap: () => onUse(alt),
      // Every version, the fix too, reads as one clean sentence (no crossed-out words).
      child: Text(alt.text, textScaler: TextScaler.noScaling, style: base),
    );
    Widget styleCard(WriterStyle style) {
      final name = writerStyleName(style);
      final label = _cardLabel(WriterAltKind.of(style));
      final text = c.styleText(style);
      if (text != null) return card(WriterAlternative(kind: WriterAltKind.of(style), text: text));
      final muted = base.copyWith(color: look.muted);
      switch (c.styleState(style)) {
        case WriterStyleState.none:
          return _Card(
            look: look,
            label: label,
            semantics: 'No good ${name.toLowerCase()} version. Tap to try again',
            onTap: () => onAsk(style),
            child: Text('No good version \u00b7 tap to try again', textScaler: TextScaler.noScaling, style: muted),
          );
        case WriterStyleState.working:
        case WriterStyleState.idle when c.stylesQueued:
          return _Card(
            look: look,
            label: label,
            semantics: '$name version, writing',
            child: Text('Writing...', textScaler: TextScaler.noScaling, style: muted),
          );
        // Stopped before its turn: nothing to show.
        case WriterStyleState.idle:
        case WriterStyleState.done:
          return const SizedBox.shrink();
      }
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (good)
            _Card(
              look: look,
              label: 'AS TYPED',
              semantics: 'Looks good: ${c.original}',
              child: Text(
                c.original,
                textScaler: TextScaler.noScaling,
                style: base.copyWith(color: look.muted),
              ),
            ),
          // The fix, then one card per style in the fixed order: the version, a "Writing..." card while it is
          // not ready, or a card to try again.
          for (final alt in c.alternatives.where((a) => a.kind == WriterAltKind.fix)) card(alt),
          for (final style in c.styles) styleCard(style),
        ],
      ),
    );
  }
}

/// One version of the sentence: a small label above the words. The whole card is the button.
class _Card extends StatelessWidget {
  const _Card({required this.look, required this.label, required this.semantics, required this.child, this.onTap});

  final WriterLook look;
  final String label;
  final String semantics;
  final Widget child;

  /// Null for the sentence as typed and for a card that is still being made (they are only shown).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Semantics(
      container: true,
      button: onTap != null,
      label: semantics,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 5, 10, 5),
          decoration: onTap == null
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: look.theme.suggestionDivider),
                )
              : look.glass(13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The small label sits on its own line above the words, so they get the full width of the card.
              Text(
                label,
                maxLines: 1,
                textScaler: TextScaler.noScaling,
                style: look
                    .text(size: 10, color: look.muted, weight: FontWeight.w600)
                    .copyWith(letterSpacing: 0.5, height: 1),
              ),
              const SizedBox(height: 3),
              child,
            ],
          ),
        ),
      ),
    ),
  );
}
