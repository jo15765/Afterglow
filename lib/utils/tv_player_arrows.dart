// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/services.dart';

enum TvPictureArrow {

  normal,

  focusBar,

  focusOptions,
}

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
