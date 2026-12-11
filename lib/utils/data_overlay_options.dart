import 'package:flutter/painting.dart' show Alignment;

class DataOverlayOptions {
  DataOverlayOptions._();

  static const download = 'download';
  static const need = 'need';
  static const data = 'data';
  static const buffer = 'buffer';
  static const video = 'video';
  static const audio = 'audio';
  static const dropped = 'dropped';
  static const reconnects = 'reconnects';
  static const rebuffers = 'rebuffers';

  static const items = [
    download,
    need,
    data,
    buffer,
    rebuffers,
    video,
    audio,
    dropped,
    reconnects,
  ];

  static const defaultItems = {download, need, data, buffer, rebuffers};

  static Set<String> parseItems(String? raw) {
    if (raw == null) return {...defaultItems};
    return {
      for (final id in raw.split(','))
        if (items.contains(id.trim())) id.trim()
    };
  }

  static String joinItems(Set<String> ticked) =>
      items.where(ticked.contains).join(',');

  static const topLeft = 'top_left';
  static const topRight = 'top_right';
  static const bottomLeft = 'bottom_left';
  static const bottomRight = 'bottom_right';
  static const corners = [topLeft, topRight, bottomLeft, bottomRight];

  static const defaultCorner = topLeft;

  static String corner(String? raw) =>
      corners.contains(raw) ? raw! : defaultCorner;

  static bool isTop(String corner) => corner.startsWith('top');
  static bool isLeft(String corner) => corner.endsWith('left');

  static Alignment alignmentOf(String corner) => switch (corner) {
        topRight => Alignment.topRight,
        bottomLeft => Alignment.bottomLeft,
        bottomRight => Alignment.bottomRight,
        _ => Alignment.topLeft,
      };

  static const transparencies = [0, 25, 50, 75, 100];
  static const defaultTransparency = 50;

  static int transparency(int? raw) =>
      transparencies.contains(raw) ? raw! : defaultTransparency;

  static const sizes = [75, 100, 125, 150, 200];
  static const defaultSize = 100;

  static int size(int? raw) => sizes.contains(raw) ? raw! : defaultSize;
}
