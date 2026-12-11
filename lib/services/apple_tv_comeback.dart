// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/widgets.dart';

import '../utils/desktop_platform.dart';

const appleTvRelaunchAfter = Duration(minutes: 15);

({bool due, bool byMenu}) appleTvRelaunchDue(
    {required DateTime hiddenAt,
    required DateTime backAt,
    DateTime? menuLeftAt}) {
  final byMenu = menuLeftAt != null &&
      hiddenAt.difference(menuLeftAt).abs() <= const Duration(seconds: 5);
  return (
    due: byMenu || backAt.difference(hiddenAt) >= appleTvRelaunchAfter,
    byMenu: byMenu
  );
}

class AppleTvComeback {
  AppleTvComeback._();

  static AppLifecycleListener? listen(void Function(Duration away) onBack,
      {bool? enabled}) {
    if (!(enabled ?? isAppleTv)) return null;
    DateTime? hiddenAt;
    return AppLifecycleListener(
      onHide: () => hiddenAt ??= DateTime.now(),
      onResume: () {
        final at = hiddenAt;
        hiddenAt = null;
        if (at != null) onBack(DateTime.now().difference(at));
      },
    );
  }
}
