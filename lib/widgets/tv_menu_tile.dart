import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'glass_menu.dart';
import 'package:flutter/material.dart';

import '../utils/tv_theme.dart';

class CompactMenus extends InheritedWidget {
  const CompactMenus({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CompactMenus>() != null;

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

  final Widget? leading;
  final String title;
  final String? subtitle;

  final Widget? badges;

  final Widget? trailing;
  final bool autofocus;

  final bool enabled;

  final FocusNode? focusNode;

  final int? titleMaxLines;
  final VoidCallback onTap;

  @override
  State<TvMenuTile> createState() => _TvMenuTileState();
}

class _TvMenuTileState extends State<TvMenuTile> {
  bool _focused = false;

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

    final quiet = FocusLook.of(context);
    final focusForeground = FocusLook.focusedText(context, scheme.primary);
    final iconFocus = FocusLook.focusedText(context, scheme.tertiary);
    final compact = CompactMenus.of(context);

    return RepaintBoundary(
        child: Material(
            type: MaterialType.transparency,
            child: Container(

              decoration: GlassMenuSurface.of(context)
                  ? GlassMenuSurface.rowDecoration(context,
                      focused: _focused,
                      radius: 8,
                      quiet: GlassMenuSurface.quietRows(context))
                  : quiet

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

              child: MinimalGlassFocus(
                active: !GlassMenuSurface.of(context) &&
                    RefinedFinish.of(context) &&
                    _focused,
                borderRadius: 8,
                child: ListTile(
                  focusNode: widget.focusNode,
                  autofocus: widget.autofocus,
                  enabled: widget.enabled,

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
