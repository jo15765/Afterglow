import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'package:flutter/material.dart';

import '../utils/tv_theme.dart';

/// A single-focus-target replacement for one `SegmentedButton` segment.
/// `SegmentedButton` wraps its segments in their own internal
/// focus-traversal handling that doesn't reliably follow a screen's plain
/// top-to-bottom document order — reported directly as making D-pad
/// navigation into a form erratic ("click multiple times down up down
/// up... got lucky"). A row of these behaves exactly like every other
/// row on a settings screen: one focusable stop per option, in the order
/// they're laid out. Same visual language as `TvHomeScreen`'s
/// `_SelectableRow`: a solid fill on focus, distinct from the outline
/// used for "this is the currently selected option."
class ModeButton extends StatefulWidget {
  const ModeButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.focusNode,
    this.autofocus = false,
  });

  final IconData? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<ModeButton> createState() => _ModeButtonState();
}

class _ModeButtonState extends State<ModeButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Every palette now gets the same contour + gradient-sheen treatment
    // — see `TvHomeScreen._SelectableRow`'s doc comment for the full
    // story. Originally Dark/Gold-only: confirmed directly on real
    // hardware that a solid opaque fill reads "creamy"/pastel across a
    // wide button; `LiveResumeHint`'s pill look (near-black fill, a crisp
    // bright border, accent-colored text) reused here instead of a flood
    // fill. Selection and live focus both become border-only; a soft
    // glow (the outer Container below) is the one thing that still tells
    // "the D-pad cursor is here" apart from merely "this is the selected
    // option" without falling back to a fill. Minimalist's previous
    // translucent-glass alternative is retired in favor of this — its
    // `scheme.primary` already resolves to white (see
    // `buildPaletteColorScheme`), so no palette-specific branching is
    // needed here at all.
    // Focus style Quiet (FocusLook): tint + off-white outline + white text
    // on focus, a side bar for the selected choice, no glow.
    final quiet = FocusLook.of(context);
    final focusForeground = FocusLook.focusedText(context, scheme.primary);
    final borderSide = _focused
        ? (quiet
            ? const BorderSide(
                color: FocusLook.outline, width: FocusLook.outlineWidth)
            : BorderSide(color: scheme.primary, width: 2))
        : BorderSide(
            color: widget.selected && !quiet ? scheme.primary : scheme.outline,
            width: widget.selected && !quiet ? 1.5 : 1);
    return Container(
      // Always present (even with an empty shadow list) rather than
      // conditionally wrapped — MinimalGlassFocus's own doc comment has
      // the full story on why changing a focus widget's ancestor shape
      // between builds corrupts its FocusNode on real hardware; the same
      // rule applies here, one level up.
      decoration: quiet
          ? (_focused
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: FocusLook.tint)
              : widget.selected
                  ? FocusLook.selectedBar(scheme.primary,
                      base: BoxDecoration(
                          borderRadius: BorderRadius.circular(8)))
                  : BoxDecoration(borderRadius: BorderRadius.circular(8)))
          : RefinedFinish.decorate(
          context,
          BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            // A flat `black87` fill here photographed as more "filled" than
            // the real diagonal sheen `_SelectableRow`/`_GroupRow` use for the
            // exact same focus state — see their doc comment. `Material.color`
            // stays transparent below to let this show through.
            gradient: _focused
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.black,
                      Color.lerp(Colors.black, scheme.primaryContainer, 0.4)!,
                      Colors.black,
                    ],
                    stops: const [0.0, 0.5, 1.0],
                  )
                : null,
            boxShadow: GlassBlur.shadows(_focused
                ? [
                    BoxShadow(
                        color: scheme.primary.withValues(alpha: 0.45),
                        blurRadius: 14)
                  ]
                : const []),
          ),
          focused: _focused),
      // The stable wrapper adds focus blur only for the opt-in glass finish.
      // Its interactive child keeps the same slot when the finish changes.
      child: MinimalGlassFocus(
        active: RefinedFinish.of(context) && _focused,
        borderRadius: 8,
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: borderSide,
          ),
          child: InkWell(
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            borderRadius: BorderRadius.circular(8),
            focusColor: quiet ? Colors.transparent : null,
            onTap: widget.onTap,
            onFocusChange: (f) => setState(() => _focused = f),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                // The label wraps (Flexible) instead of overflowing with a
                // phone's largest font.
                children: [
                  if (widget.icon != null) ...[
                    // `scheme.tertiary` — a dedicated icon/symbol-glyph
                    // accent, separate from the text/border/gradient
                    // accent (`focusForeground`) — see
                    // `buildPaletteColorScheme`'s own doc comment for why
                    // (Habs: white contour/text, blue icons).
                    Icon(widget.icon,
                        size: 18,
                        color: _focused
                            ? FocusLook.focusedText(context, scheme.tertiary)
                            : null),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(widget.label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: _focused ? focusForeground : null)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
