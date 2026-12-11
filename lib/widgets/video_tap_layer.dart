import 'package:flutter/material.dart';

class VideoTapLayer extends StatelessWidget {
  const VideoTapLayer({super.key, required this.onTap, required this.child});

  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (onTap == null) return child;
    return Stack(
      children: [
        child,
        Positioned.fill(
          child:
              GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap),
        ),
      ],
    );
  }
}
