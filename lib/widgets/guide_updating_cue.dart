// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/epg_service.dart';

/// What a guide row / card without programmes says: "Loading guide…" while
/// [EpgService.guideLoading] (so a first load doesn't look broken), else
/// "No program data available".
String noGuideDataLabel(bool loading, {bool short = false}) => loading
    ? tr('Loading guide…')
    : short
        ? tr('No program data')
        : tr('No program data available');

/// [noGuideDataLabel] as a Text that follows [EpgService.loadingGuide] by
/// itself: the player's Channel schedule, info card and info bar, the
/// player's guide line. Only this text rebuilds when a full guide update
/// starts or ends, never the screen around it. [loading]: the service's
/// notifier, else looked up (no EpgService above = never loading).
class NoGuideDataText extends StatelessWidget {
  const NoGuideDataText({
    super.key,
    this.loading,
    this.short = false,
    this.style,
    this.maxLines,
    this.overflow,
  });

  final ValueListenable<bool>? loading;

  /// "No program data" instead of "No program data available".
  final bool short;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    var listenable = loading;
    if (listenable == null) {
      try {
        listenable =
            Provider.of<EpgService>(context, listen: false).loadingGuide;
      } on ProviderNotFoundException {
        listenable = null;
      }
    }
    Widget text(bool on) => Text(noGuideDataLabel(on, short: short),
        style: style, maxLines: maxLines, overflow: overflow);
    if (listenable == null) return text(false);
    return ValueListenableBuilder<bool>(
        valueListenable: listenable, builder: (_, on, __) => text(on));
  }
}

/// "Updating TV guide…" (with "2 of 5" when an update reads several guides)
/// while a full guide update runs: automatic, Update EPG Now, a playlist's
/// new guides, the first load (not the retry of guides that failed). The guide already on screen stays as it is
/// (users asked for a cue; TiviMate blanks its guide while it updates, the
/// owner didn't want to lose the current one, 2026-12-03).
///
/// Light on weak boxes: it listens to [EpgService.updating] alone (the guide
/// rows never rebuild for it), sits on its own layer, and has no spinner: an
/// indeterminate spinner draws a frame every vsync for the whole update
/// (minutes on the Homatics). It repaints only when the update moves to the
/// next guide.
class GuideUpdatingCue extends StatelessWidget {
  const GuideUpdatingCue({super.key, required this.progress});

  final ValueListenable<GuideUpdateProgress?> progress;

  /// The cue's text for [p].
  static String label(GuideUpdateProgress p) => p.guides > 1 && p.guide > 0
      ? tr('Updating TV guide… {n} of {total}',
          {'n': p.guide, 'total': p.guides})
      : tr('Updating TV guide…');

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ValueListenableBuilder<GuideUpdateProgress?>(
          valueListenable: progress,
          builder: (context, p, _) {
            if (p == null) return const SizedBox.shrink();
            final accent = Theme.of(context).colorScheme.primary;
            return IgnorePointer(
              // Bounded, so the text can shorten inside a Stack's
              // unbounded Positioned.
              child: Container(
                constraints: const BoxConstraints(maxWidth: 360),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: accent.withValues(alpha: 0.55)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sync, size: 14, color: accent),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label(p),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12, height: 1.2),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
}
