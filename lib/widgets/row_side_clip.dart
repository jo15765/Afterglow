// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/widgets.dart';

/// A sideways row of cards that zoom when focused (the Media Hub tab's rows,
/// a collection's page). Its ListView takes `clipBehavior: Clip.none` and
/// this goes around it: the row is cut at its left and right ends only (cards
/// scrolled away never draw over the rail or past the screen's side), while
/// the focused card's zoom, frame and glow draw over the row title above and
/// the gap below.
///
/// A ListView clips to its own strip, so the focused poster's top edge (its
/// rounded corners, the gold frame) was cut flat (LOG-Y7F953 video, Fire
/// Stick, 2026-12-04; collection tiles got 6 px of room for the same thing
/// on 2026-11-11).
class RowSideClip extends StatelessWidget {
  const RowSideClip({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ClipRect(clipper: const RowSideClipper(), child: child);
}

/// [RowSideClip]'s clip: the row's own width, open above and below.
class RowSideClipper extends CustomClipper<Rect> {
  const RowSideClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, -1000, size.width, size.height + 1000);

  @override
  bool shouldReclip(RowSideClipper oldClipper) => false;
}
