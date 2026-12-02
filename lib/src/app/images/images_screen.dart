// SPDX-License-Identifier: GPL-3.0-or-later
//
// Images: making pictures from words with an offline image model, opened from the Images card on Home, in the
// lime look (lime paper in light and dark, like setup). Builds with the picture engine show a short how-to (get
// the pack, open Images in the keyboard, tap Make) and a button to Model packs; builds without it keep the short
// "coming soon" page.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/images/images_panel.dart' show kImagesEngineBuilt;
import '../l10n.dart';
import '../onboarding/booboard_mascot.dart';
import '../onboarding/onboarding_style.dart';
import '../routes.dart';

class ImagesScreen extends StatelessWidget {
  const ImagesScreen({super.key, this.engine});

  /// Whether this build makes pictures; for tests. Defaults to [kImagesEngineBuilt].
  final bool? engine;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ready = engine ?? kImagesEngineBuilt;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayOnLime(),
      child: Scaffold(
        backgroundColor: BooColors.lime,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: IconButton(
                    icon: const BackButtonIcon(),
                    color: BooColors.ink,
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                    onPressed: () => unawaited(Navigator.of(context).maybePop()),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Center(child: AnimatedBoo(size: 110)),
                      const SizedBox(height: 20),
                      if (ready) ...[
                        OnboardingTitle(l10n.imagesTitle),
                        const SizedBox(height: 12),
                        OnboardingLead(l10n.imagesBody),
                        const SizedBox(height: 20),
                        OnboardingNumberedRow(number: 1, title: l10n.imagesStep1Title, body: l10n.imagesStep1Body),
                        OnboardingNumberedRow(number: 2, title: l10n.imagesStep2Title, body: l10n.imagesStep2Body),
                        OnboardingNumberedRow(number: 3, title: l10n.imagesStep3Title, body: l10n.imagesStep3Body),
                        const SizedBox(height: 24),
                        OnboardingPillButton(
                          label: l10n.imagesOpenPacks,
                          onPressed: () => unawaited(Navigator.of(context).pushNamed(BooBoardRoutes.packs)),
                        ),
                      ] else ...[
                        OnboardingTitle(l10n.imagesSoonTitle),
                        const SizedBox(height: 12),
                        OnboardingLead(l10n.imagesSoonBody),
                        const SizedBox(height: 20),
                        OnboardingStatusPill(done: false, text: l10n.settingsComingLater),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
