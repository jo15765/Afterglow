import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'glass_menu.dart';
import 'package:flutter/material.dart';

import '../utils/tv_theme.dart';

/// Smaller menu rows below this widget: every Settings page on a TV box or
/// a computer (SettingsScaffold). Owner, 2026-11-09: the Settings rows were
/// so big that a category's six entries filled the TV; more fit at once
/// now, long pages still scroll. Comes with a compact [ListTileTheme] for
/// the plain switches and rows on those pages. Pickers and dialogs opened
/// from Settings are their own routes and keep the normal size.
class CompactMenus extends InheritedWidget {
  const CompactMenus({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CompactMenus>() != null;

  /// The compact list rows: tighter height and padding, 15 / 12.5 text.
  static Widget listTheme(BuildContext context, {required Widget child}) {
    final theme = Theme.of(context);
    return ListTileTheme.merge(
      visualDensity: const VisualDensity(horizontal: -2, vertical: -3),
      minVerticalPadding: 4,
      horizontalTitleGap: 12,
      minLeadingWidth: 32,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      titleTextStyle: theme.textTheme.bodyLarge
          ?.copyWith(fontSize: 15, color: theme.colorScheme.onSurface),
      subtitleTextStyle: theme.textTheme.bodyMedium
          ?.copyWith(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant),
      child: child,
    );
  }

  @override
  bool updateShouldNotify(CompactMenus oldWidget) => false;
}

/// A focus-obvious `ListTile` for a menu-style destination row (an icon, a
/// title, an optional subtitle, a chevron) — originally private to
/// `SettingsMenuScreen`, pulled out here once a second screen
/// (`PlaylistManagerScreen`'s "Add Playlist"/"Playlist Priority" rows)
/// needed the identical look rather than a plain `ListTile` relying on
/// Flutter's own weak default focus overlay (see `_tvButtonStyle`'s doc
/// comment for why that overlay isn't enough on a TV). [leading]/
/// [trailing] let a row that needs something other than the default
/// icon-circle/chevron (`PlaylistManagerScreen`'s enabled/paused status
/// icon, `ProfilesScreen`'s initial-letter avatar
/// and "currently active" check) reuse this same contour treatment
/// instead of falling back to a bare `ListTile` — confirmed directly as
/// still showing the old translucent pastel wash on real hardware.
class TvMenuTile extends StatefulWidget {
  const TvMenuTile({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.badges,
    this.trailing,
    this.autofocus = false,
    this.enabled = true,
    this.focusNode,
    this.titleMaxLines,
    required this.onTap,
  }) : assert(icon != null || leading != null,
            'TvMenuTile needs either icon or leading');

  final IconData? icon;

  /// Overrides the default icon-in-a-circle built from [icon].
  final Widget? leading;
  final String title;
  final String? subtitle;

  /// A row shown above [subtitle] (Media Hub stream badges).
  final Widget? badges;

  /// Overrides the default chevron. Pass `SizedBox.shrink()` for no
  /// trailing content at all, rather than leaving this unset.
  final Widget? trailing;
  final bool autofocus;

  /// Same meaning as `ListTile.enabled` — dimmed, unfocusable, and
  /// [onTap] never fires (e.g. "this is already the active profile").
  final bool enabled;

  /// Lets a caller drive focus onto this specific row from outside —
  /// `autofocus` only fires once, on this Element's first build, so a
  /// caller that needs to re-focus a *specific* row later (e.g. the
  /// multiview channel picker re-focusing the first result after a group
  /// filter changes) needs a node it can call `.requestFocus()` on
  /// directly, same as `ModeButton`/`_SwitchToLinkedChannelButton`
  /// elsewhere in this app. Null (every existing caller) falls back to an
  /// owned, internal node, unchanged from before.
  final FocusNode? focusNode;

  /// Clamp for long titles (e.g. provider event-channel names); null = no
  /// limit, as before.
  final int? titleMaxLines;
  final VoidCallback onTap;

  @override
  State<TvMenuTile> createState() => _TvMenuTileState();
}

class _TvMenuTileState extends State<TvMenuTile> {
  bool _focused = false;

  /// Scrolls the least needed to show this tile once it has focus. D-pad
  /// moves already do this, but `autofocus` doesn't: a sheet opened on its
  /// selected entry (audio track 9 of 12) left the focus off screen.
  void _revealSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focused) return;
      Scrollable.ensureVisible(context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(context,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Every palette now gets the same contour + gradient-sheen treatment
    // — see `TvHomeScreen._SelectableRow`'s doc comment for the full
    // story. `ListTile`'s own focus overlay is a translucent tint
    // blended under the label — stays subtle at any alpha. An explicit
    // border + gradient fill on focus (same treatment as `_SelectableRow`
    // elsewhere) is what actually reads as "obvious" from a couch.
    // Minimalist's previous translucent-glass alternative is retired in
    // favor of this — its `scheme.primary` already resolves to white
    // (see `buildPaletteColorScheme`), so no palette-specific branching
    // is needed here at all.
    // Focus style Quiet: white, not the accent (FocusLook).
    final quiet = FocusLook.of(context);
    final focusForeground = FocusLook.focusedText(context, scheme.primary);
    final iconFocus = FocusLook.focusedText(context, scheme.tertiary);
    final compact = CompactMenus.of(context);
    // Its own layer and its own Material: ListTile's focus ink is painted by
    // the nearest Material (a whole menu or page), so each step redrew every
    // row of it (Multiview's channel picker, Homatics 2026-11-13).
    return RepaintBoundary(
        child: Material(
            type: MaterialType.transparency,
            child: Container(
              // Always present (even with an empty shadow list) rather than
              // conditionally wrapped — MinimalGlassFocus's own doc comment just
              // below has the full story on why changing a focus widget's
              // ancestor shape between builds corrupts its FocusNode on real
              // hardware.
              decoration: GlassMenuSurface.of(context)
                  ? GlassMenuSurface.rowDecoration(context,
                      focused: _focused,
                      radius: 8,
                      quiet: GlassMenuSurface.quietRows(context))
                  : quiet
                      // The tint is ListTile's own focusColor (it paints on
                      // the Material above; a coloured box would hide it).
                      ? (_focused
                          ? BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: FocusLook.outline,
                                  width: FocusLook.outlineWidth))
                          : BoxDecoration(borderRadius: BorderRadius.circular(8)))
                      : RefinedFinish.decorate(
                      context,
                      BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: _focused
                            ? Border.all(color: scheme.primary, width: 2)
                            : null,
                        // A flat `black87` fill here photographed as more "filled" than
                        // the real diagonal sheen `_SelectableRow`/`_GroupRow` use for the
                        // exact same focus state — see their doc comment. `ListTile.
                        // tileColor` can't paint a gradient, so this Container paints it
                        // instead and `tileColor` below stays transparent to let it show
                        // through.
                        gradient: _focused
                            ? LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Colors.black,
                                  Color.lerp(Colors.black,
                                      scheme.primaryContainer, 0.4)!,
                                  Colors.black,
                                ],
                                stops: const [0.0, 0.5, 1.0],
                              )
                            : null,
                        boxShadow: GlassBlur.shadows(_focused
                            ? [
                                BoxShadow(
                                    color:
                                        scheme.primary.withValues(alpha: 0.4),
                                    blurRadius: 12)
                              ]
                            : const []),
                      ),
                      focused: _focused),
              // The stable wrapper adds focus blur only for the opt-in glass finish.
              // Its interactive child keeps the same slot when the finish changes.
              child: MinimalGlassFocus(
                active: !GlassMenuSurface.of(context) &&
                    RefinedFinish.of(context) &&
                    _focused,
                borderRadius: 8,
                child: ListTile(
                  focusNode: widget.focusNode,
                  autofocus: widget.autofocus,
                  enabled: widget.enabled,
                  // On glass the row's outline shows focus: no theme wash under it.
                  focusColor: GlassMenuSurface.of(context)
                      ? Colors.transparent
                      : quiet
                          ? FocusLook.tint
                          : null,
                  onFocusChange: (f) {
                    setState(() => _focused = f);
                    if (f) _revealSoon();
                  },
                  leading: widget.leading ??
                      CircleAvatar(
                        backgroundColor: _focused
                            ? focusForeground.withValues(alpha: 0.2)
                            : scheme.primary.withValues(alpha: 0.16),
                        // `scheme.tertiary` — a dedicated icon/symbol-glyph
                        // accent, separate from the text/border/contour accent
                        // (`focusForeground`) — see `buildPaletteColorScheme`'s
                        // own doc comment for why (Habs: white contour/text,
                        // blue icons).
                        foregroundColor: scheme.tertiary,
                        radius: compact ? 15 : null,
                        child: Icon(widget.icon, size: compact ? 18 : null),
                      ),
                  title: Text(widget.title,
                      maxLines: widget.titleMaxLines,
                      overflow: widget.titleMaxLines == null
                          ? null
                          : TextOverflow.ellipsis,
                      style:
                          TextStyle(color: _focused ? focusForeground : null)),
                  subtitle: _subtitle(focusForeground),
                  trailing: widget.trailing ??
                      Icon(Icons.chevron_right,
                          size: compact ? 20 : null,
                          color: _focused ? iconFocus : null),
                  onTap: widget.enabled ? widget.onTap : null,
                ),
              ),
            )));
  }

  Widget? _subtitle(Color focusForeground) {
    final text = widget.subtitle == null
        ? null
        : Text(
            widget.subtitle!,
            style: TextStyle(
                color:
                    _focused ? focusForeground.withValues(alpha: 0.85) : null),
          );
    final badges = widget.badges;
    if (badges == null) return text;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 3), child: badges),
          if (text != null) text,
        ]);
  }
}
