import 'package:flutter/material.dart';

import '../utils/focus_look.dart';
import 'hold_to_activate.dart';
import 'glass_menu.dart';
import 'ink_layer.dart';

/// A [SimpleDialogOption] with a visible D-pad selector. The plain one
/// draws no focus highlight on the TV theme, so a hold-OK menu showed no
/// sign of which row OK would pick (owner, 2026-10-21, using the TV's own
/// remote). Same API: [onPressed] + [child].
///
/// Each row sits in a [SwallowHeldActivate]: these menus open on a held OK,
/// and with a row focused at once the hold's key repeats pressed it
/// ("Remove from Favourites" the moment the channel menu opened).
class TvDialogOption extends StatefulWidget {
  const TvDialogOption({
    super.key,
    this.onPressed,
    this.child,
    this.autofocus = false,
    this.padding,
  });

  final VoidCallback? onPressed;
  final Widget? child;
  final bool autofocus;
  final EdgeInsetsGeometry? padding;

  @override
  State<TvDialogOption> createState() => _TvDialogOptionState();
}

class _TvDialogOptionState extends State<TvDialogOption> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Focus style Quiet: tint + outline, white text (FocusLook).
    final quiet = FocusLook.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      // Own layer + Material: the InkWell's focus fade painted on the menu
      // panel's Material, so each D-pad step repainted the whole panel
      // (NOTES.md §10 rule 10).
      child: SwallowHeldActivate(
          child: InkLayer(
              child: InkWell(
        autofocus: widget.autofocus,
        onTap: widget.onPressed,
        borderRadius: BorderRadius.circular(10),
        focusColor: quiet ? Colors.transparent : null,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _focused) {
                Scrollable.ensureVisible(context, alignment: 0.5);
              }
            });
          }
        },
        child: AnimatedContainer(
          duration: FocusLook.duration(
              context, const Duration(milliseconds: 120)),
          padding: widget.padding ??
              const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
          decoration: GlassMenuSurface.of(context)
              ? GlassMenuSurface.rowDecoration(context, focused: _focused)
              : quiet
                  ? (_focused
                      ? FocusLook.row(BorderRadius.circular(10), width: 2)
                      : BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border:
                              Border.all(color: Colors.transparent, width: 2)))
                  : BoxDecoration(
                  color:
                      _focused ? scheme.primary.withValues(alpha: 0.18) : null,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _focused ? scheme.primary : Colors.transparent,
                    width: 2,
                  ),
                ),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              fontWeight: _focused ? FontWeight.w700 : null,
              color: _focused && quiet ? FocusLook.text : null,
            ),
            child: widget.child ?? const SizedBox.shrink(),
          ),
        ),
      ))),
    );
  }
}
