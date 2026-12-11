import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'package:flutter/material.dart';

import '../utils/tv_theme.dart';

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

                children: [
                  if (widget.icon != null) ...[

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
