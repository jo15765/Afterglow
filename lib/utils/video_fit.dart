import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart' show IconData, Icons;

enum VideoFit {
  fit('Fit', Icons.fit_screen),
  stretch('Stretched', Icons.open_in_full),
  crop('Crop', Icons.crop),
  fitHeight('Fit height', Icons.height),
  fitWidth('Fit width', Icons.swap_horiz),
  zoom('Slight zoom', Icons.zoom_in),
  cinema('Cinema zoom', Icons.theaters);

  const VideoFit(this.label, this.icon);

  final String label;
  final IconData icon;

  VideoFit get next => values[(index + 1) % values.length];

  static VideoFit byName(String? name) =>
      values.where((f) => f.name == name).firstOrNull ?? fit;

  static const cinemaRatio = 2.39;

  static const zoomFactor = 1.12;

  Size sizeIn(Size pane, double ratio) {
    final w = pane.width, h = pane.height;
    final paneRatio = w / h;
    final fitSize =
        paneRatio > ratio ? Size(h * ratio, h) : Size(w, w / ratio);
    return switch (this) {
      fit => fitSize,
      stretch => pane,
      crop => paneRatio > ratio ? Size(w, w / ratio) : Size(h * ratio, h),
      fitHeight => Size(h * ratio, h),
      fitWidth => Size(w, w / ratio),
      zoom => fitSize * zoomFactor,

      cinema => fitSize * math.min(math.max(1.0, cinemaRatio / paneRatio), 1.5),
    };
  }
}
