import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'package:flutter/material.dart';

import '../utils/tv_theme.dart';

class TvAppBarButton extends StatefulWidget {
  const TvAppBarButton.icon({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.focusNode,
  }) : label = null;

  const TvAppBarButton.label({
    super.key,
    required String this.label,
    required this.onTap,
    this.tooltip,
    this.focusNode,
  }) : icon = null;

  final IconData? icon;
  final String? label;
  final String? tooltip;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  State<TvAppBarButton> createState() => _TvAppBarButtonState();
}

class _TvAppBarButtonState extends State<TvAppBarButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final quiet = FocusLook.of(context);
    final focusForeground = FocusLook.focusedText(context, scheme.primary);
    final isIcon = widget.icon != null;
    final shape = isIcon ? const CircleBorder() : const StadiumBorder();
    final ring = quiet
        ? const BorderSide(
            color: FocusLook.outline, width: FocusLook.outlineWidth)
        : BorderSide(color: scheme.primary, width: 2);
    final focusedShape =
        isIcon ? CircleBorder(side: ring) : StadiumBorder(side: ring);

    Widget content = isIcon
        ? Icon(widget.icon,
            color: _focused
                ? FocusLook.focusedText(context, scheme.tertiary)
                : Colors.white)
        : Text(widget.label!,
            style: TextStyle(
                color: _focused ? focusForeground : Colors.white,
                fontWeight: FontWeight.w600));

    Widget button = Container(

      decoration: quiet
          ? BoxDecoration(
              shape: isIcon ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: isIcon ? null : BorderRadius.circular(20),
              color: _focused ? FocusLook.tint : null)
          : RefinedFinish.decorate(
              context,
              BoxDecoration(
                shape: isIcon ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: isIcon ? null : BorderRadius.circular(20),

                gradient: _focused
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.black,
                          Color.lerp(
                              Colors.black, scheme.primaryContainer, 0.4)!,
                          Colors.black,
                        ],
                        stops: const [0.0, 0.5, 1.0],
                      )
                    : null,
                boxShadow: GlassBlur.shadows(_focused
                    ? [
                        BoxShadow(
                            color: scheme.primary.withValues(alpha: 0.45),
                            blurRadius: 12)
                      ]
                    : const []),
              ),
              focused: _focused),

      child: MinimalGlassFocus(
        active: RefinedFinish.of(context) && _focused,
        borderRadius: isIcon ? 24 : 20,
        child: Material(
          color: Colors.transparent,
          shape: _focused ? focusedShape : shape,
          child: InkWell(
            focusNode: widget.focusNode,
            customBorder: shape,
            focusColor: quiet ? Colors.transparent : null,
            onTap: widget.onTap,
            onFocusChange: (f) => setState(() => _focused = f),
            child: Padding(
              padding: isIcon
                  ? const EdgeInsets.all(10)
                  : const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: content,
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return button;
  }
}
