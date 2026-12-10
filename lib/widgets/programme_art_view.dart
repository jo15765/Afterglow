// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';
import '../services/programme_art.dart';
import '../utils/refined_finish.dart' show GlassBlur;

/// Builds with [title]'s TMDB picture ([ProgrammeArt]) once it is known, or
/// with null: the place's own look (the channel logo). Null at once and for
/// good without the switch (Settings > Appearance > Live TV > Programme
/// pictures from TMDB) or without the viewer's TMDB key: exactly the look
/// from before. [logo]: the title's logo is asked too (a second request,
/// once per title).
class ProgrammeArtBuilder extends StatelessWidget {
  const ProgrammeArtBuilder(
      {super.key,
      required this.title,
      required this.builder,
      this.logo = false});

  final String? title;
  final bool logo;
  final Widget Function(BuildContext context, ProgrammeArtImage? art) builder;

  @override
  Widget build(BuildContext context) {
    // Its own select: the switch redraws this place, nothing around it.
    final on = context
        .select<AppPreferences?, bool>((p) => p != null && p.programmeArt);
    final t = title;
    final storage = on ? context.read<AppPreferences?>()?.storage : null;
    final key = (storage?.getTmdbApiKey() ?? '').trim();
    if (!on || storage == null || key.isEmpty || t == null) {
      return builder(context, null);
    }
    final art = ProgrammeArt.instance;
    art.use(storage);
    art.want(t, apiKey: key, logo: logo);
    return ListenableBuilder(
      listenable: art,
      builder: (context, _) => builder(context, art.peek(t)),
    );
  }
}

/// The preview box's picture: the backdrop filling the box, the title's
/// logo over it (else its name), a shade under them inside the box only.
/// [fallback] shows while the backdrop loads and if it fails.
class ProgrammeArtPreview extends StatelessWidget {
  const ProgrammeArtPreview(
      {super.key,
      required this.art,
      required this.title,
      required this.fallback});

  final ProgrammeArtImage art;
  final String title;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth.isFinite ? box.maxWidth : 480.0;
      final px = (w * dpr).round();
      final logoUrl = art.logoUrl((w * 0.55 * dpr).round());
      return Stack(fit: StackFit.expand, children: [
        CachedNetworkImage(
          key: ValueKey(art.backdropPath),
          imageUrl: art.backdropUrl(px),
          fit: BoxFit.cover,
          // Decoded at the box's size (NOTES.md §10 (6)).
          memCacheWidth: px,
          fadeInDuration: const Duration(milliseconds: 200),
          placeholder: (_, __) => fallback,
          errorWidget: (_, __, ___) => fallback,
        ),
        // A shade the size of this box only (no full-screen gradient).
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.center,
              colors: [Color(0xB3000000), Color(0x00000000)],
            ),
          ),
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 10,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: logoUrl != null
                ? ConstrainedBox(
                    constraints: BoxConstraints(
                        maxWidth: w * 0.55, maxHeight: box.maxHeight * 0.35),
                    child: CachedNetworkImage(
                      imageUrl: logoUrl,
                      fit: BoxFit.contain,
                      alignment: Alignment.bottomLeft,
                      memCacheWidth: (w * 0.55 * dpr).round(),
                      placeholder: (_, __) => const SizedBox.shrink(),
                      errorWidget: (_, __, ___) => _name(),
                    ),
                  )
                : _name(),
          ),
        ),
      ]);
    });
  }

  Widget _name() => Text(title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          shadows: GlassBlur.shadows(
              const [Shadow(blurRadius: 6, color: Colors.black)])));
}
