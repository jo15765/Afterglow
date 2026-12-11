import 'package:flutter/widgets.dart';

Rect overlayRectOf(BuildContext context, RenderBox box) {
  final overlay =
      Overlay.maybeOf(context, rootOverlay: true)?.context.findRenderObject();
  final ancestor = overlay is RenderBox && overlay.attached ? overlay : null;
  return box.localToGlobal(Offset.zero, ancestor: ancestor) & box.size;
}

class TvCanvas extends StatelessWidget {
  const TvCanvas({super.key, required this.child});

  static const double height = 540;

  final Widget child;

  static double scaleFor(Size screen) {
    final scale = screen.shortestSide / height;
    return scale > 1.05 ? scale : 1;
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scale = scaleFor(mq.size);
    if (scale == 1) return child;
    final size = mq.size / scale;
    return FittedBox(
      fit: BoxFit.fill,
      alignment: Alignment.topLeft,
      child: SizedBox.fromSize(
        size: size,
        child: MediaQuery(

          data: mq.copyWith(
            size: size,
            devicePixelRatio: mq.devicePixelRatio * scale,
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.zero,
            viewInsets: mq.viewInsets / scale,
            systemGestureInsets: mq.systemGestureInsets / scale,
          ),
          child: child,
        ),
      ),
    );
  }
}
