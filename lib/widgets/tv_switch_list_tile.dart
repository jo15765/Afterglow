import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'package:flutter/material.dart';

import '../utils/tv_theme.dart';
import 'glass_menu.dart';
import 'tv_menu_tile.dart';
import 'ink_layer.dart';

class TvSwitchListTile extends StatefulWidget {
  const TvSwitchListTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.focusNode,
  });

  final FocusNode? focusNode;
  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  State<TvSwitchListTile> createState() => _TvSwitchListTileState();
}

class _TvSwitchListTileState extends State<TvSwitchListTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final quiet = FocusLook.of(context);
    final focusForeground = FocusLook.focusedText(context, scheme.primary);

    final compact = CompactMenus.of(context);
    final glass = GlassMenuSurface.of(context);
    return Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 2 : 3),
        child: Container(

          decoration: glass
              ? GlassMenuSurface.rowDecoration(context,
                  focused: _focused,
                  radius: 8,
                  quiet: GlassMenuSurface.quietRows(context))
              : quiet
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: _focused
                          ? Border.all(
                              color: FocusLook.outline,
                              width: FocusLook.outlineWidth)
                          : null)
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
            active: !glass && RefinedFinish.of(context) && _focused,
            borderRadius: 8,
            child: InkLayer(
                child: SwitchListTile(
              focusNode: widget.focusNode,

              contentPadding: compact
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 0)
                  : const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              materialTapTargetSize:
                  compact ? MaterialTapTargetSize.shrinkWrap : null,
              onFocusChange: (f) => setState(() => _focused = f),
              title: DefaultTextStyle.merge(
                style: TextStyle(color: _focused ? focusForeground : null),
                child: widget.title,
              ),
              subtitle: widget.subtitle == null
                  ? null
                  : DefaultTextStyle.merge(
                      style: TextStyle(
                          color: _focused
                              ? focusForeground.withValues(alpha: 0.85)
                              : null),
                      child: widget.subtitle!,
                    ),
              value: widget.value,
              onChanged: widget.onChanged,
            )),
          ),
        ));
  }
}
