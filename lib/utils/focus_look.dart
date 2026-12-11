// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'refined_finish.dart' show GlassBlur;

class FocusLook extends ThemeExtension<FocusLook> {
  const FocusLook({required this.quiet});

  final bool quiet;

  static const standardId = 'standard';
  static const quietId = 'quiet';

  static bool of(BuildContext context) =>
      Theme.of(context).extension<FocusLook>()?.quiet ?? false;

  static const outline = Color(0x99F2F2F2);

  static const outlineWidth = 2.0;

  static const tint = Color(0x21FFFFFF);

  static const text = Colors.white;

  static const shadow = BoxShadow(
      color: Color(0x99000000), blurRadius: 14, offset: Offset(0, 6));

  static const maxZoom = 1.03;

  static const motion = Duration(milliseconds: 120);

  static const barWidth = 3.0;

  static double zoom(BuildContext context, double standard) =>
      of(context) ? math.min(standard, maxZoom) : standard;

  static Duration duration(BuildContext context, Duration standard) =>
      of(context) && standard > motion ? motion : standard;

  static Curve curve(BuildContext context, Curve standard) =>
      of(context) ? Curves.easeOutCubic : standard;

  static Color focusedText(BuildContext context, Color standard) =>
      of(context) ? text : standard;

  static BoxDecoration card(BorderRadiusGeometry radius) => BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: outline, width: outlineWidth),

        boxShadow: GlassBlur.shadows(const [shadow]),
      );

  static BoxDecoration row(BorderRadiusGeometry radius, {double width = 1.5}) =>
      BoxDecoration(
        borderRadius: radius,

        gradient: const LinearGradient(colors: [tint, tint]),
        border: Border.all(color: outline, width: width),
      );

  static Decoration selectedBar(Color accent, {BoxDecoration? base}) =>
      _SideBar(base ?? const BoxDecoration(), accent);

  @override
  FocusLook copyWith({bool? quiet}) => FocusLook(quiet: quiet ?? this.quiet);

  @override
  FocusLook lerp(covariant FocusLook? other, double t) =>
      t < 0.5 || other == null ? this : other;

  @override
  bool operator ==(Object other) => other is FocusLook && other.quiet == quiet;

  @override
  int get hashCode => quiet.hashCode;
}

class _SideBar extends Decoration {
  const _SideBar(this.base, this.color);
  final BoxDecoration base;
  final Color color;

  @override
  EdgeInsetsGeometry get padding => base.padding;

  @override
  bool hitTest(Size size, Offset position, {TextDirection? textDirection}) =>
      base.hitTest(size, position, textDirection: textDirection);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _SideBarPainter(this, onChanged);

  @override
  bool operator ==(Object other) =>
      other is _SideBar && other.base == base && other.color == color;

  @override
  int get hashCode => Object.hash(base, color);
}

class _SideBarPainter extends BoxPainter {
  _SideBarPainter(this.bar, VoidCallback? onChanged)
      : _base = bar.base.createBoxPainter(onChanged),
        super(onChanged);
  final _SideBar bar;
  final BoxPainter _base;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    _base.paint(canvas, offset, configuration);
    final size = configuration.size;
    if (size == null || size.isEmpty) return;
    final inset = size.height / 4;
    final rtl = configuration.textDirection == TextDirection.rtl;
    final left =
        rtl ? offset.dx + size.width - FocusLook.barWidth : offset.dx;
    canvas.drawRRect(
        RRect.fromLTRBR(left, offset.dy + inset, left + FocusLook.barWidth,
            offset.dy + size.height - inset, const Radius.circular(2)),
        Paint()..color = bar.color);
  }

  @override
  void dispose() {
    _base.dispose();
    super.dispose();
  }
}
