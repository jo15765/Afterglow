import 'package:flutter/material.dart';

import 'ink_layer.dart';

/// A button of Multiview's full-screen bar (Android `MultiviewScreen`,
/// computers / iPhone / Apple TV `DesktopMultiviewScreen`): a round icon over
/// its name, gold when the remote is on it or the mouse is over it (like the
/// player's options row).
class MultiviewBarButton extends StatefulWidget {
  const MultiviewBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.focusNode,
  });

  final Widget icon;
  final String label;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  State<MultiviewBarButton> createState() => _MultiviewBarButtonState();
}

class _MultiviewBarButtonState extends State<MultiviewBarButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final lit = _focused || _hovered;
    return InkLayer(
      child: InkWell(
        focusNode: widget.focusNode,
        onTap: widget.onPressed,
        onFocusChange: (f) => setState(() => _focused = f),
        onHover: (h) => setState(() => _hovered = h),
        borderRadius: BorderRadius.circular(16),
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        child: SizedBox(
          width: 76,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: lit ? accent : Colors.white.withValues(alpha: 0.08),
                  border: Border.all(
                      color: lit ? accent : Colors.white38, width: 1),
                ),
                child: IconTheme(
                  data: IconThemeData(
                      color: lit ? Colors.black : Colors.white, size: 22),
                  child: Center(child: widget.icon),
                ),
              ),
              const SizedBox(height: 4),
              Text(widget.label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: lit ? accent : Colors.white,
                      fontSize: 11,
                      fontWeight: lit ? FontWeight.w700 : FontWeight.w500)),
            ],
          ),
        ),
      ),
    );
  }
}
