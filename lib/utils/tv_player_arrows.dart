// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/services.dart';

/// Where a remote arrow on the full-screen picture goes while the player's
/// bar or options row is on screen (Apple TV's remote layout in
/// `DesktopPlayerScreen`).
enum TvPictureArrow {
  /// Nothing on screen holds it: the usual picture keys (Settings > Remote's
  /// arrows, zap, side panel...).
  normal,

  /// The bar is up: the arrow goes into it, on Play / Pause.
  focusBar,

  /// The options row is up: the arrow goes into it.
  focusOptions,
}

/// GitHub #37 (Apple TV): the bar was up while the picture held the
/// remote, so Down changed channel instead of reaching the bar and its
/// options row. Like Android's `PlayerScreen._remoteDown`: with the bar or
/// the options row shown, an arrow moves into them; the zap's info bar
/// alone (nothing focusable, [barShown] false) keeps zapping.
///
/// [catchup]: Left / Right keep their catch-up meaning (side panel, last
/// channel); only Up / Down go into the bar. A movie / episode ([live]
/// false) keeps its own arrows (Left = rewind, Up / Down open the bar).
TvPictureArrow tvPictureArrow({
  required LogicalKeyboardKey key,
  required bool barShown,
  required bool optionsShown,
  required bool live,
  required bool catchup,
}) {
  if (!live || !(barShown || optionsShown)) return TvPictureArrow.normal;
  final upDown =
      key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown;
  final leftRight = key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;
  if (!upDown && !(leftRight && !catchup)) return TvPictureArrow.normal;
  return optionsShown ? TvPictureArrow.focusOptions : TvPictureArrow.focusBar;
}
