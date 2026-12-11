import 'baked_backdrop.dart';
import 'glass_menu.dart';
import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/constants.dart';
import '../models/sports.dart';
import 'hold_to_activate.dart';
import 'tv_menu_tile.dart';
import '../l10n/l10n.dart';
import '../utils/desktop_platform.dart';

Future<bool> showSportsFollowDialog(BuildContext context,
    {required SportsTeam team, required bool followed}) async {
  final confirmed = await showGlassMenu<bool>(
    context: context,
    builder: (context) => SwallowHeldActivate(
      child: GlassMenuDialog(
        title: Row(
          children: [
            SportsLogo(
                url: team.logoUrl,
                size: 40,
                fallback: team.abbreviation,
                color: team.color),
            const SizedBox(width: 12),
            Flexible(child: Text(team.name)),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvMenuTile(
                autofocus: true,
                icon: followed ? Icons.star_border : Icons.star,
                title: followed ? tr('Unfollow') : tr('Follow'),
                subtitle: followed
                    ? tr('Remove from My Teams')
                    : tr('Add to My Teams — their games show first in {tab}',
                        {'tab': AppConstants.sportsTabName}),
                onTap: () => Navigator.of(context).pop(true),
              ),
              TvMenuTile(
                icon: Icons.close,
                title: tr('Cancel'),
                onTap: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return confirmed ?? false;
}

enum SportsTeamAction { schedule, follow, preferredChannel }

Future<SportsTeamAction?> showSportsTeamMenu(BuildContext context,
    {required SportsTeam team,
    required bool followed,
    bool canFollow = true,
    bool canPickChannel = false,
    String? preferredChannelName}) {
  return showGlassMenu<SportsTeamAction>(
    context: context,
    builder: (context) => SwallowHeldActivate(
      child: GlassMenuDialog(
        title: Row(
          children: [
            SportsLogo(
                url: team.logoUrl,
                size: 40,
                fallback: team.abbreviation,
                color: team.color),
            const SizedBox(width: 12),
            Flexible(child: Text(team.name)),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvMenuTile(
                autofocus: true,
                icon: Icons.calendar_month,
                title: tr('Schedule'),
                subtitle: tr('Every game of the season, cups included'),
                onTap: () =>
                    Navigator.of(context).pop(SportsTeamAction.schedule),
              ),
              if (canFollow)
                TvMenuTile(
                  icon: followed ? Icons.star_border : Icons.star,
                  title: followed ? tr('Unfollow') : tr('Follow'),
                  subtitle: followed
                      ? tr('Remove from My Teams')
                      : tr('Add to My Teams — their games show first in {tab}',
                          {'tab': AppConstants.sportsTabName}),
                  onTap: () =>
                      Navigator.of(context).pop(SportsTeamAction.follow),
                ),
              if (canPickChannel)
                TvMenuTile(
                  icon: Icons.live_tv,
                  title: tr('Set preferred channel'),
                  subtitle: preferredChannelName ?? tr('Automatic channel'),
                  onTap: () => Navigator.of(context)
                      .pop(SportsTeamAction.preferredChannel),
                ),
              TvMenuTile(
                icon: Icons.close,
                title: tr('Cancel'),
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          )),
        ),
      ),
    ),
  );
}

Color? sportsTeamColor(String? hex) {
  if (hex == null || hex.length != 6) return null;
  final v = int.tryParse(hex, radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

class SportsLogo extends StatelessWidget {
  const SportsLogo(
      {super.key,
      required this.url,
      required this.size,
      this.fallback,
      this.color});
  final String? url;
  final double size;
  final String? fallback;
  final String? color;

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final px = (size * dpr).round();
    final fetchPx = px < 64 ? 64 : (px > 200 ? 200 : px);
    final src = sportsLogoUrl(url, size: fetchPx);
    final darkSrc = sportsLogoUrl(sportsDarkLogoUrl(url), size: fetchPx);
    final initials = Center(
      child: Text(
        (fallback ?? '').length > 3
            ? fallback!.substring(0, 3)
            : (fallback ?? ''),
        style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: size * 0.32),
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: sportsTeamColor(color)
                ?.withValues(alpha: src == null ? 0.9 : 0.0) ??
            const Color(0xFF2A2A30),
        gradient: src == null
            ? null
            : const RadialGradient(
                colors: [Color(0xFF46464F), Color(0xFF2B2B32)]),
      ),
      padding: EdgeInsets.all(size * 0.14),
      child: src == null
          ? initials
          : CachedNetworkImage(

              imageUrl: darkSrc ?? src,
              fit: BoxFit.contain,
              memCacheWidth: px,
              fadeInDuration: const Duration(milliseconds: 200),
              errorWidget: (_, __, ___) => darkSrc == null
                  ? initials
                  : CachedNetworkImage(
                      imageUrl: src,
                      fit: BoxFit.contain,
                      memCacheWidth: px,
                      errorWidget: (_, __, ___) => initials,
                    ),
            ),
    );
  }
}

LinearGradient sportsFocusSheen(ColorScheme scheme) => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Colors.black,
        Color.lerp(Colors.black, scheme.primaryContainer, 0.4)!,
        Colors.black,
      ],
      stops: const [0.0, 0.5, 1.0],
    );

class SportsChip extends StatefulWidget {
  const SportsChip({
    super.key,
    required this.focusNode,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.onFocus,
    this.logoUrl,
    this.icon,
    this.compact = false,
    this.dropdown = false,
    this.moving = false,
    this.enabled = true,
  });

  final FocusNode focusNode;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onFocus;
  final String? logoUrl;
  final IconData? icon;
  final bool compact;

  final bool dropdown;

  final bool moving;

  final bool enabled;

  @override
  State<SportsChip> createState() => _SportsChipState();
}

class _SportsChipState extends State<SportsChip> {

  late bool _focused = widget.focusNode.hasFocus;

  @override
  void didUpdateWidget(SportsChip old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      _focused = widget.focusNode.hasFocus;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = (_focused || widget.selected) ? scheme.primary : Colors.white;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: AnimatedOpacity(
        opacity: widget.enabled ? 1 : 0.35,
        duration: const Duration(milliseconds: 120),
        child: InkWell(
          focusNode: widget.focusNode,
          canRequestFocus: widget.enabled,
          borderRadius: BorderRadius.circular(22),
          onTap: widget.enabled ? widget.onTap : null,
          onFocusChange: (f) {
            setState(() => _focused = f);
            if (f) widget.onFocus();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 14 : 12, vertical: 4),
            decoration: RefinedFinish.decorate(
                context,
                BoxDecoration(
                  color: _focused
                      ? null
                      : (widget.selected
                          ? Colors.transparent
                          : Colors.white.withValues(alpha: 0.07)),
                  gradient: _focused ? sportsFocusSheen(scheme) : null,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: _focused
                        ? scheme.primary
                        : (widget.selected
                            ? scheme.primary.withValues(alpha: 0.4)
                            : Colors.transparent),
                    width: _focused ? 2.5 : 1,
                  ),
                  boxShadow: GlassBlur.shadows(_focused
                      ? [
                          BoxShadow(
                              color: scheme.primary.withValues(alpha: 0.35),
                              blurRadius: 10)
                        ]
                      : const []),
                ),
                focused: _focused),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.moving)
                  Icon(Icons.chevron_left, size: 20, color: fg),
                if (widget.logoUrl != null) ...[
                  SportsLogo(url: widget.logoUrl, size: 24),
                  const SizedBox(width: 6),
                ] else if (widget.icon != null) ...[
                  Icon(widget.icon, size: 18, color: fg),
                  const SizedBox(width: 6),
                ],
                Text(widget.label,
                    style: TextStyle(
                        color: fg,
                        fontSize: 14,
                        fontWeight: widget.selected
                            ? FontWeight.w700
                            : FontWeight.w500)),
                if (widget.dropdown)
                  Icon(Icons.expand_more, size: 18, color: fg),
                if (widget.moving)
                  Icon(Icons.chevron_right, size: 20, color: fg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RedZonePill extends StatefulWidget {
  const RedZonePill({
    super.key,
    required this.focusNode,
    required this.onTap,
    required this.onFocus,
    this.onHold,
  });

  final FocusNode focusNode;
  final VoidCallback onTap;
  final VoidCallback onFocus;

  final VoidCallback? onHold;

  @override
  State<RedZonePill> createState() => _RedZonePillState();
}

class _RedZonePillState extends State<RedZonePill>
    with SingleTickerProviderStateMixin {
  static const _red = Color(0xFFD50A0A);

  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 2400));
  late bool _focused = widget.focusNode.hasFocus;
  bool _greeted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (FocusLook.of(context)) {
      _pulse
        ..stop()
        ..value = 0;
    } else if (!_greeted) {
      _greeted = true;
      _pulse.repeat(reverse: true, count: 6);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 8),
      child: RepaintBoundary(
        child: HoldToActivate(
          onTap: widget.onTap,
          onHold: widget.onHold,
          child: InkWell(
            focusNode: widget.focusNode,
            borderRadius: BorderRadius.circular(22),
            onTap: widget.onTap,
            onLongPress: widget.onHold,
            onFocusChange: (f) {
              setState(() => _focused = f);
              if (f) {
                if (!FocusLook.of(context)) _pulse.repeat(reverse: true);
                widget.onFocus();
              } else {
                _pulse.reverse();
              }
            },
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (context, child) {
                final t = Curves.easeInOut.transform(_pulse.value);
                return Transform.translate(
                  offset: Offset(0, -2.5 * t),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    decoration: RefinedFinish.decorate(
                        context,
                        BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFE8231B), Color(0xFF8E0606)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: _focused
                                ? scheme.primary
                                : Colors.white
                                    .withValues(alpha: 0.35 + 0.3 * t),
                            width: _focused ? 2.5 : 1,
                          ),
                          boxShadow: GlassBlur.shadows([
                            BoxShadow(
                              color: (_focused ? scheme.primary : _red)
                                  .withValues(alpha: 0.35 + 0.35 * t),
                              blurRadius: 8 + 10 * t,
                              spreadRadius: 1 * t,
                              offset: Offset(0, 2 + 2 * t),
                            ),
                          ]),
                        ),
                        focused: _focused),
                    child: child,
                  ),
                );
              },
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sports_football, size: 18, color: Colors.white),
                  SizedBox(width: 6),
                  Text('NFL RedZone',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SportsScreenFrame extends StatelessWidget {
  const SportsScreenFrame({super.key, required this.child});

  final Widget child;

  static const double _designWidth = 1440;

  @override
  Widget build(BuildContext context) {
    final inherited = MediaQuery.of(context);
    final content = LayoutBuilder(builder: (context, constraints) {
      final bounds = Size(
          constraints.hasBoundedWidth
              ? constraints.maxWidth
              : inherited.size.width,
          constraints.hasBoundedHeight
              ? constraints.maxHeight
              : inherited.size.height);
      final mq = inherited.copyWith(size: bounds);
      final scale = (mq.size.width / _designWidth).clamp(1.0, 3.0);
      Widget content = MediaQuery(data: mq, child: child);
      if (scale > 1.0) {
        final size = mq.size / scale;
        content = FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(
            size: size,
            child: MediaQuery(
              data: mq.copyWith(
                size: size,
                devicePixelRatio: mq.devicePixelRatio * scale,
                padding: mq.padding / scale,
                viewPadding: mq.viewPadding / scale,
                viewInsets: mq.viewInsets / scale,
              ),
              child: child,
            ),
          ),
        );
      }
      return SizedBox.fromSize(size: bounds, child: content);
    });
    if (!isDesktop) return content;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: content,
    );
  }
}

class SportsBackButton extends StatelessWidget {
  const SportsBackButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!needsBackArrow) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ExcludeFocus(
        child: IconButton(
          tooltip: tr('Back'),
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }
}

class SportsRowArrows extends StatefulWidget {
  const SportsRowArrows({
    super.key,
    required this.controller,
    required this.arrowAreaHeight,
    required this.child,
  });

  final ScrollController controller;

  final double arrowAreaHeight;
  final Widget child;

  @override
  State<SportsRowArrows> createState() => _SportsRowArrowsState();
}

class _SportsRowArrowsState extends State<SportsRowArrows> {
  bool _canLeft = false;
  bool _canRight = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void didUpdateWidget(SportsRowArrows old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_update);
      widget.controller.addListener(_update);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_update);
    super.dispose();
  }

  void _update() {
    if (!mounted || !widget.controller.hasClients) return;
    final p = widget.controller.position;
    final left = p.pixels > p.minScrollExtent + 1;
    final right = p.pixels < p.maxScrollExtent - 1;
    if (left != _canLeft || right != _canRight) {
      setState(() {
        _canLeft = left;
        _canRight = right;
      });
    }
  }

  void _page(int direction) {
    final c = widget.controller;
    if (!c.hasClients) return;
    final p = c.position;
    c.jumpTo((p.pixels + direction * p.viewportDimension * 0.8)
        .clamp(p.minScrollExtent, p.maxScrollExtent));
  }

  Widget _arrow(IconData icon, int direction) => ExcludeFocus(
        child: Material(
          color: Colors.black.withValues(alpha: 0.65),
          shape: const CircleBorder(
              side: BorderSide(color: Colors.white24, width: 1)),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _page(direction),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(icon, color: Colors.white, size: 28),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!isDesktop) return widget.child;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _update());
        return false;
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (_canLeft)
            Positioned(
              left: 0,
              top: 0,
              height: widget.arrowAreaHeight,
              child: Center(child: _arrow(Icons.chevron_left, -1)),
            ),
          if (_canRight)
            Positioned(
              right: 0,
              top: 0,
              height: widget.arrowAreaHeight,
              child: Center(child: _arrow(Icons.chevron_right, 1)),
            ),
        ],
      ),
    );
  }
}

class SportsBackdrop extends StatelessWidget {
  const SportsBackdrop({super.key, this.logoUrl, this.color, this.league});

  final String? logoUrl;

  final String? color;

  final SportsLeague? league;

  static IconData sportIcon(SportsLeague? league) {

    if (league?.isDarts ?? false) return Icons.track_changes;
    switch (league?.kind) {
      case SportsKind.golf:
        return Icons.sports_golf;
      case SportsKind.racing:
        return Icons.sports_motorsports;
      case SportsKind.fight:
        return Icons.sports_mma;
      case SportsKind.tennis:
        return Icons.sports_tennis;
      case SportsKind.team:
      case null:
        break;
    }
    final sport = (league?.espnPath ?? '').split('/').first;
    return switch (sport) {
      'hockey' => Icons.sports_hockey,
      'basketball' => Icons.sports_basketball,
      'football' => Icons.sports_football,
      'baseball' => Icons.sports_baseball,
      'soccer' => Icons.sports_soccer,
      'rugby' || 'rugby-league' => Icons.sports_rugby,
      'cricket' => Icons.sports_cricket,
      _ => Icons.sports,
    };
  }

  static String? _src(String? url, int px) {
    if (url == null || url.isEmpty) return null;
    return url.startsWith('https://a.espncdn.com/')
        ? sportsLogoUrl(url, size: px)
        : url;
  }

  @override
  Widget build(BuildContext context) {
    if (logoUrl == null && color == null && league == null) {
      return const SizedBox.shrink();
    }
    final glow = sportsTeamColor(color);
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 400),
        child: LayoutBuilder(
          key: ValueKey('$logoUrl|$color|${league?.id}'),
          builder: (context, box) {
            final side = (box.maxHeight * 0.75)
                .clamp(0.0, box.maxWidth * 0.5)
                .toDouble();
            final px = (side * MediaQuery.of(context).devicePixelRatio)
                .round()
                .clamp(64, 512);
            final src = _src(logoUrl, px);
            final dark = _src(sportsDarkLogoUrl(logoUrl), px);

            final alpha = src == null ? 0.05 : 0.08;
            final fade = Colors.white.withValues(alpha: alpha);
            final icon = Icon(sportIcon(league), size: side * 0.8, color: fade);
            return Stack(
              children: [
                if (glow != null)
                  Positioned.fill(

                    child: BakedBackdrop(layers: [
                      BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0.75, -0.3),
                          radius: 1.1,
                          colors: [
                            glow.withValues(alpha: 0.22),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ]),
                  ),
                Align(
                  alignment: const Alignment(0.9, -0.2),
                  child: SizedBox.square(
                    dimension: side,
                    child: src == null
                        ? icon
                        : CachedNetworkImage(
                            imageUrl: dark ?? src,
                            fit: BoxFit.contain,
                            memCacheWidth: px,
                            fadeInDuration: Duration.zero,
                            color: fade,
                            colorBlendMode: BlendMode.modulate,
                            errorWidget: (_, __, ___) => dark == null
                                ? icon
                                : CachedNetworkImage(
                                    imageUrl: src,
                                    fit: BoxFit.contain,
                                    memCacheWidth: px,
                                    color: fade,
                                    colorBlendMode: BlendMode.modulate,
                                    errorWidget: (_, __, ___) => icon,
                                  ),
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
