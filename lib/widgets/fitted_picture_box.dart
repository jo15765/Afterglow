// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/widgets.dart';

/// The picture's box for a picture mode ([VideoFit.sizeIn]): exactly
/// [size], centred on the space it's given, whatever that space's own
/// constraints. Fit leaves bars around it, Crop and the zooms spill past
/// the edges (the parent clips).
///
/// The minimums are 0 on purpose. An `OverflowBox` keeps its parent's
/// minimum when none is given, and the full-screen player's box sits under
/// a tight parent (a `StackFit.expand` Stack): every mode's box grew back
/// to the whole screen, and with the texture drawn `BoxFit.fill` every
/// picture was stretched to it (computers, iPhone: a 4:3 channel looked
/// "too wide" in every mode, 2026-12-02).
class FittedPictureBox extends StatelessWidget {
  const FittedPictureBox({super.key, required this.size, required this.child});

  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) => OverflowBox(
        minWidth: 0,
        minHeight: 0,
        maxWidth: double.infinity,
        maxHeight: double.infinity,
        child: SizedBox.fromSize(size: size, child: child),
      );
}
