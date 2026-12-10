// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../services/epg_service.dart';
import '../services/programme_search.dart';
import '../utils/time_format.dart';
import 'guide_updating_cue.dart';
import 'hold_to_activate.dart';
import 'ink_layer.dart';

/// Global Search's list view (owner, 2026-12-02: "A single row isn't great.
/// Maybe add the options to view each categories as List and for channel
/// show the EPG similar to the Live view guide"): a result per line, the
/// channel's programme now (with its progress) and next, like the Live
/// view's rows. OK opens, hold OK = the card's hold action (favourite /
/// title menu), Left = the category's Row / List switch.
class SearchListTile extends StatefulWidget {
  const SearchListTile({
    super.key,
    required this.focusNode,
    required this.height,
    required this.leading,
    required this.title,
    this.subtitle,
    this.detail,
    this.progress,
    this.trailing,
    this.starred = false,
    required this.onTap,
    this.onHold,
    required this.onFocusGained,
    this.onLeft,
  });

  /// Row heights at scale 1 (the screen's card scale multiplies them).
  static const double channelHeight = 72;
  static const double titleHeight = 72;

  final FocusNode focusNode;
  final double height;
  final Widget leading;
  final String title;

  /// Second line (a channel's programme now, a title's year · sources).
  final String? subtitle;

  /// Third line (a channel's next programme).
  final String? detail;

  /// The programme on now, 0-1 (null = no bar).
  final double? progress;

  /// The playlist / source name at the end of the first line.
  final String? trailing;
  final bool starred;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final VoidCallback onFocusGained;

  /// Left: the category's switch ([SearchViewSwitch]).
  final VoidCallback? onLeft;

  @override
  State<SearchListTile> createState() => _SearchListTileState();
}

class _SearchListTileState extends State<SearchListTile> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (event is KeyDownEvent) widget.onLeft?.call();
      return KeyEventResult.handled;
    }
    // Nothing to the right: Flutter's own search would jump to another
    // category's card.
    if (key == LogicalKeyboardKey.arrowRight) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final scale = widget.height / SearchListTile.channelHeight;
    final tile = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: InkLayer(
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onKey,
          child: InkWell(
            focusNode: widget.focusNode,
            borderRadius: BorderRadius.circular(10),
            focusColor: Colors.transparent,
            onTap: widget.onTap,
            onFocusChange: (f) {
              setState(() => _focused = f);
              if (f) widget.onFocusGained();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: widget.height,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: _focused
                    ? scheme.primary.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.03),
                border: Border.all(
                    color: _focused ? scheme.primary : Colors.transparent,
                    width: 1.5),
              ),
              child: Row(children: [
                widget.leading,
                SizedBox(width: 12 * scale),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Text(widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 15 * scale,
                                  fontWeight: FontWeight.w700,
                                  color: _focused
                                      ? scheme.primary
                                      : Colors.white)),
                        ),
                        if (widget.starred)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Icon(Icons.star,
                                size: 14 * scale, color: Colors.amber),
                          ),
                        if (widget.trailing != null)
                          Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Text(widget.trailing!,
                                maxLines: 1,
                                style: TextStyle(
                                    fontSize: 11 * scale,
                                    color: Colors.white54)),
                          ),
                      ]),
                      if (widget.subtitle != null) ...[
                        SizedBox(height: 2 * scale),
                        Text(widget.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 12.5 * scale,
                                color: Colors.white.withValues(alpha: 0.8))),
                      ],
                      if (widget.progress != null)
                        Padding(
                          padding: EdgeInsets.only(top: 4 * scale, right: 40),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                                value: widget.progress,
                                minHeight: 3,
                                color: scheme.primary,
                                backgroundColor: Colors.white12),
                          ),
                        ),
                      if (widget.detail != null) ...[
                        SizedBox(height: 3 * scale),
                        Text(widget.detail!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11.5 * scale, color: Colors.white54)),
                      ],
                    ],
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
    final hold = widget.onHold;
    return hold == null
        ? tile
        : HoldToActivate(onTap: widget.onTap, onHold: hold, child: tile);
  }
}

/// A live channel's list line: logo, name, the programme now with its
/// progress, and next (the Live view's guide line).
class SearchChannelTile extends StatelessWidget {
  const SearchChannelTile({
    super.key,
    required this.channel,
    required this.focusNode,
    required this.scale,
    this.source,
    this.starred = false,
    required this.onTap,
    this.onHold,
    required this.onFocusGained,
    this.onLeft,
  });

  final Channel channel;
  final FocusNode focusNode;
  final double scale;
  final String? source;
  final bool starred;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final VoidCallback onFocusGained;
  final VoidCallback? onLeft;

  @override
  Widget build(BuildContext context) {
    EpgService? epg;
    try {
      epg = context.read<EpgService>();
    } catch (_) {
      epg = null;
    }
    final now = epg?.getCurrentProgram(channel.epgId);
    final next = epg?.getNextProgram(channel.epgId);
    double? progress;
    if (now != null) {
      final total = now.stop.difference(now.start).inSeconds;
      if (total > 0) {
        progress = (DateTime.now().difference(now.start).inSeconds / total)
            .clamp(0.0, 1.0);
      }
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final logo = channel.logoUrl;
    final logoW = 64 * scale, logoH = 40 * scale;
    const fallback = Icon(Icons.tv, color: Colors.white54);
    Widget line(bool loadingGuide) => SearchListTile(
          focusNode: focusNode,
          height: SearchListTile.channelHeight * scale,
          leading: SizedBox(
            width: logoW,
            height: logoH,
            child: logo == null || logo.isEmpty
                ? fallback
                : CachedNetworkImage(
                    imageUrl: logo,
                    fit: BoxFit.contain,
                    memCacheWidth: (logoW * dpr).round(),
                    errorWidget: (_, __, ___) => fallback,
                  ),
          ),
          title: channel.name,
          trailing: source,
          starred: starred,
          subtitle: now == null
              ? noGuideDataLabel(loadingGuide, short: true)
              : '${TimeFormat.hm.format(now.start.toLocal())}  ${now.title}',
          progress: progress,
          detail: next == null
              ? null
              : '${tr('Next')}  ${TimeFormat.hm.format(next.start.toLocal())}  '
                  '${next.title}',
          onTap: onTap,
          onHold: onHold,
          onFocusGained: onFocusGained,
          onLeft: onLeft,
        );
    // No programme: "Loading guide…" while a full guide update runs. Only
    // this line follows it (Search never rebuilds for it).
    final loading = epg?.loadingGuide;
    if (now != null || loading == null) return line(false);
    return ValueListenableBuilder<bool>(
        valueListenable: loading, builder: (_, on, __) => line(on));
  }
}

/// When a programme found by Search airs: "On now · 21:00–22:00", else its
/// day and time ("Sun, Dec 6 21:00").
String programmeWhen(EpgProgram p, {DateTime? now}) {
  final start = p.start.toLocal();
  if (programmeOnNow(p, now ?? DateTime.now())) {
    return '${tr('On now')} · ${TimeFormat.hm.format(start)}–'
        '${TimeFormat.hm.format(p.stop.toLocal())}';
  }
  return TimeFormat.dayTime(start);
}

/// A programme found by Search (Discord "Program search", like TiviMate's):
/// its channel's logo, its title, when it airs (with its progress while it
/// is on) and the channel.
class SearchProgrammeTile extends StatelessWidget {
  const SearchProgrammeTile({
    super.key,
    required this.programme,
    required this.channel,
    required this.focusNode,
    required this.scale,
    this.source,
    required this.onTap,
    this.onHold,
    required this.onFocusGained,
    this.onLeft,
  });

  final EpgProgram programme;
  final Channel channel;
  final FocusNode focusNode;
  final double scale;
  final String? source;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final VoidCallback onFocusGained;
  final VoidCallback? onLeft;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    double? progress;
    if (programmeOnNow(programme, now)) {
      final total = programme.stop.difference(programme.start).inSeconds;
      if (total > 0) {
        progress =
            (now.difference(programme.start).inSeconds / total).clamp(0.0, 1.0);
      }
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final logo = channel.logoUrl;
    final logoW = 64 * scale, logoH = 40 * scale;
    const fallback = Icon(Icons.tv, color: Colors.white54);
    return SearchListTile(
      focusNode: focusNode,
      height: SearchListTile.channelHeight * scale,
      leading: SizedBox(
        width: logoW,
        height: logoH,
        child: logo == null || logo.isEmpty
            ? fallback
            : CachedNetworkImage(
                imageUrl: logo,
                fit: BoxFit.contain,
                memCacheWidth: (logoW * dpr).round(),
                errorWidget: (_, __, ___) => fallback,
              ),
      ),
      title: programme.title,
      trailing: source,
      subtitle: programmeWhen(programme, now: now),
      progress: progress,
      detail: channel.name,
      onTap: onTap,
      onHold: onHold,
      onFocusGained: onFocusGained,
      onLeft: onLeft,
    );
  }
}

/// A movie / show list line: its poster, title, and year · rating ·
/// sources.
class SearchTitleTile extends StatelessWidget {
  const SearchTitleTile({
    super.key,
    required this.title,
    required this.focusNode,
    required this.scale,
    this.imageUrl,
    this.details,
    this.source,
    this.starred = false,
    required this.onTap,
    this.onHold,
    required this.onFocusGained,
    this.onLeft,
  });

  final String title;
  final FocusNode focusNode;
  final double scale;
  final String? imageUrl;

  /// "2025 · 7.4 · 4K" (null = none).
  final String? details;
  final String? source;
  final bool starred;
  final VoidCallback onTap;
  final VoidCallback? onHold;
  final VoidCallback onFocusGained;
  final VoidCallback? onLeft;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final w = 38 * scale, h = 56 * scale;
    final url = imageUrl;
    final fallback = Container(
        color: Colors.white10,
        alignment: Alignment.center,
        child: const Icon(Icons.movie_creation_outlined,
            color: Colors.white38, size: 20));
    return SearchListTile(
      focusNode: focusNode,
      height: SearchListTile.titleHeight * scale,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: w,
          height: h,
          child: url == null || url.isEmpty
              ? fallback
              : CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.cover,
                  memCacheWidth: (w * dpr).round(),
                  errorWidget: (_, __, ___) => fallback,
                ),
        ),
      ),
      title: title,
      subtitle: details,
      trailing: source,
      starred: starred,
      onTap: onTap,
      onHold: onHold,
      onFocusGained: onFocusGained,
      onLeft: onLeft,
    );
  }
}

/// A category heading's Row / List switch (Row / Grid for movies and shows,
/// [grid]). OK (or a tap) flips it; Down =
/// the category's first result, Up = the category above
/// ([onUp] / [onDown]); the remote reaches it with Left from a result.
class SearchViewSwitch extends StatefulWidget {
  const SearchViewSwitch({
    super.key,
    required this.focusNode,
    required this.list,
    required this.onChanged,
    required this.scale,
    this.onFocusGained,
    this.grid = false,
    this.onRight,
  });

  final FocusNode focusNode;

  /// Right: the heading's next control (Search's Sort chip), if any.
  final VoidCallback? onRight;

  /// The second view: a list (false) or a poster grid (true) when [list].
  final bool list;
  final bool grid;
  final ValueChanged<bool> onChanged;
  final double scale;
  final VoidCallback? onFocusGained;

  @override
  State<SearchViewSwitch> createState() => _SearchViewSwitchState();
}

class _SearchViewSwitchState extends State<SearchViewSwitch> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final ok = key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA;
    if (ok) {
      if (event is KeyDownEvent) widget.onChanged(!widget.list);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight &&
        widget.onRight != null &&
        event is KeyDownEvent) {
      widget.onRight!();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _half(BuildContext context, IconData icon, String label, bool on) {
    final scheme = Theme.of(context).colorScheme;
    final s = widget.scale;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10 * s, vertical: 4 * s),
      decoration: BoxDecoration(
        color: on ? scheme.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(14 * s),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14 * s, color: on ? scheme.onPrimary : Colors.white70),
        SizedBox(width: 4 * s),
        Text(label,
            style: TextStyle(
                fontSize: 12 * s,
                fontWeight: FontWeight.w600,
                color: on ? scheme.onPrimary : Colors.white70)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      toggled: widget.list,
      label: widget.list ? (widget.grid ? tr('Grid') : tr('List')) : tr('Row'),
      child: Focus(
        focusNode: widget.focusNode,
        onKeyEvent: _onKey,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f) widget.onFocusGained?.call();
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onChanged(!widget.list),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(16 * widget.scale),
              border: Border.all(
                  color: _focused ? scheme.primary : Colors.white24,
                  width: _focused ? 2 : 1),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _half(context, Icons.view_carousel_outlined, tr('Row'),
                  !widget.list),
              widget.grid
                  ? _half(context, Icons.grid_view, tr('Grid'), widget.list)
                  : _half(context, Icons.view_list, tr('List'), widget.list),
            ]),
          ),
        ),
      ),
    );
  }
}
