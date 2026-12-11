import 'package:flutter/widgets.dart';

bool jumpToIfLaidOut(ScrollController controller, double offset) {
  if (!controller.hasClients ||
      controller.positions
          .any((p) => !p.hasContentDimensions || !p.hasPixels)) {
    return false;
  }
  controller.jumpTo(offset);
  return true;
}
