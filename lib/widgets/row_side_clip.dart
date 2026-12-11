// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/widgets.dart';

class RowSideClip extends StatelessWidget {
  const RowSideClip({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ClipRect(clipper: const RowSideClipper(), child: child);
}

class RowSideClipper extends CustomClipper<Rect> {
  const RowSideClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, -1000, size.width, size.height + 1000);

  @override
  bool shouldReclip(RowSideClipper oldClipper) => false;
}
