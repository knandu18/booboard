// SPDX-License-Identifier: GPL-3.0-or-later
//
// The Writing help panel's colours and text styles, taken from the keyboard theme so Dark Glass, Light Glass, Lime
// Glass and the legacy themes all match the keys.
import 'package:flutter/widgets.dart';

import '../../theme/keyboard_theme_data.dart';

/// Colours and text styles taken from the keyboard theme.
class WriterLook {
  const WriterLook(this.theme);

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
