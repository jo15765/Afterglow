import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'glass_menu.dart';
import 'ink_layer.dart';

class GlassFilterChip extends StatefulWidget {
  const GlassFilterChip({
    super.key,
    required this.focusNode,
    required this.label,
    required this.selected,
    required this.onSelect,
    required this.onKey,
    this.icon,
    this.maxLabelWidth,
  });

  final FocusNode focusNode;
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onSelect;
  final KeyEventResult Function(KeyEvent event) onKey;

  final double? maxLabelWidth;

  @override
  State<GlassFilterChip> createState() => _GlassFilterChipState();
}

class _GlassFilterChipState extends State<GlassFilterChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    Widget label = Text(widget.label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
            fontSize: 14,
            fontWeight: widget.selected ? FontWeight.w800 : FontWeight.w500,
            color:
                widget.selected || _focused ? Colors.white : Colors.white70));
    final max = widget.maxLabelWidth;
    if (max != null) {
      label = ConstrainedBox(
          constraints: BoxConstraints(maxWidth: max), child: label);
    }
    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent &&
            (e.logicalKey == LogicalKeyboardKey.select ||
                e.logicalKey == LogicalKeyboardKey.enter ||
                e.logicalKey == LogicalKeyboardKey.numpadEnter)) {
          widget.onSelect();
          return KeyEventResult.handled;
        }
        return widget.onKey(e);
      },
      child: InkLayer(
        child: InkWell(
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            widget.focusNode.requestFocus();
            widget.onSelect();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: GlassMenuSurface.rowDecoration(context,
                focused: _focused, selected: widget.selected, radius: 20),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (widget.icon != null) ...[
                Icon(widget.icon,
                    size: 16,
                    color: widget.selected || _focused
                        ? Colors.white
                        : Colors.white70),
                const SizedBox(width: 6),
              ],
              label,
            ]),
          ),
        ),
      ),
    );
  }
}

class GlassMenuChoice extends StatelessWidget {
  const GlassMenuChoice(
      {super.key, required this.label, required this.on, this.detail});
  final String label;
  final bool on;
  final String? detail;

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox(
          width: 26,
          child: on
              ? Icon(Icons.check,
                  size: 18, color: Theme.of(context).colorScheme.primary)
              : null,
        ),
        Expanded(child: Text(label)),
        if (detail != null)
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Text(detail!,
                style: const TextStyle(fontSize: 13, color: Colors.white54)),
          ),
      ]);
}
