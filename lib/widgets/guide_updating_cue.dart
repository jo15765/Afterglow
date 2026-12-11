// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/epg_service.dart';

String noGuideDataLabel(bool loading, {bool short = false}) => loading
    ? tr('Loading guide…')
    : short
        ? tr('No program data')
        : tr('No program data available');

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

class GuideUpdatingCue extends StatelessWidget {
  const GuideUpdatingCue({super.key, required this.progress});

  final ValueListenable<GuideUpdateProgress?> progress;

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
