import 'package:flutter/painting.dart' show Alignment;

/// The Data pool overlay's choices (Settings > Advanced > Data pool
/// overlay): which lines it keeps on screen, its corner and how see-through
/// it is, like a game's performance overlay. Ids are saved: never rename.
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

  /// In the overlay's order.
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

  /// Ticked until the viewer changes them: what a slow provider shows.
  static const defaultItems = {download, need, data, buffer, rebuffers};

  /// Saved as a comma list; unknown ids (a newer version's) are dropped,
  /// null = never chosen = [defaultItems]. An empty string = nothing ticked.
  static Set<String> parseItems(String? raw) {
    if (raw == null) return {...defaultItems};
    return {
      for (final id in raw.split(','))
        if (items.contains(id.trim())) id.trim()
    };
  }

  /// [items] order, so the saved value doesn't change with the tick order.
  static String joinItems(Set<String> ticked) =>
      items.where(ticked.contains).join(',');

  static const topLeft = 'top_left';
  static const topRight = 'top_right';
  static const bottomLeft = 'bottom_left';
  static const bottomRight = 'bottom_right';
  static const corners = [topLeft, topRight, bottomLeft, bottomRight];

  /// Top left: the clock is top right.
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

  /// Background transparency in percent: 0 = solid black, 100 = text only.
  static const transparencies = [0, 25, 50, 75, 100];
  static const defaultTransparency = 50;

  static int transparency(int? raw) =>
      transparencies.contains(raw) ? raw! : defaultTransparency;

  /// Text size in percent of the usual (12 points on phones, 14 elsewhere).
  static const sizes = [75, 100, 125, 150, 200];
  static const defaultSize = 100;

  static int size(int? raw) => sizes.contains(raw) ? raw! : defaultSize;
}
