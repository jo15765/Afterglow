// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Settings > Appearance > Look > Focus style (owner, 2026-12-08: some
/// viewers want less glow and flash). Standard = the app's own focus look
/// (gold ring, accent fill, glow, Refined finish when on). Quiet:
/// - a focused card lifts a little (at most [maxZoom]) over a soft dark
///   shadow with a thin off-white outline: no ring, no glow;
/// - a focused button / menu row / list row gets a light white tint and
///   white text instead of the accent fill;
/// - a selected entry (current tab, playing channel, current source) shows
///   a thin accent bar at its side ([selectedBar]);
/// - Refined finish's gloss, bevels and reflections are off;
/// - focus moves animate shorter, without overshoot.
/// Per viewer. One theme extension ([of]) the shared focus widgets read,
/// set by `RefinedFinish.apply` on every theme the app builds. Costs
/// nothing: one static shadow, no blur, no repeating animation.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'refined_finish.dart' show GlassBlur;

class FocusLook extends ThemeExtension<FocusLook> {
  const FocusLook({required this.quiet});

  final bool quiet;

  /// Standard: 'standard', Quiet: 'quiet' (the saved ids).
  static const standardId = 'standard';
  static const quietId = 'quiet';

  /// Whether the theme above [context] uses the Quiet look.
  static bool of(BuildContext context) =>
      Theme.of(context).extension<FocusLook>()?.quiet ?? false;

  /// Off-white at ~60 %: the focused card's / row's outline.
  static const outline = Color(0x99F2F2F2);

  /// Thin outline width.
  static const outlineWidth = 2.0;

  /// White at ~13 %: a focused button's / row's fill.
  static const tint = Color(0x21FFFFFF);

  /// A focused element's text and icons.
  static const text = Colors.white;

  /// The soft dark shadow under a lifted card (static, never animated).
  static const shadow = BoxShadow(
      color: Color(0x99000000), blurRadius: 14, offset: Offset(0, 6));

  /// The most a focused card grows in Quiet.
  static const maxZoom = 1.03;

  /// Focus animations at most this long in Quiet.
  static const motion = Duration(milliseconds: 120);

  /// The selected entry's side bar width.
  static const barWidth = 3.0;

  /// [standard] zoom, capped to [maxZoom] in Quiet (1 stays 1).
  static double zoom(BuildContext context, double standard) =>
      of(context) ? math.min(standard, maxZoom) : standard;

  /// [standard], at most [motion] in Quiet.
  static Duration duration(BuildContext context, Duration standard) =>
      of(context) && standard > motion ? motion : standard;

  /// [standard], or a plain ease-out in Quiet (no overshoot).
  static Curve curve(BuildContext context, Curve standard) =>
      of(context) ? Curves.easeOutCubic : standard;

  /// A focused element's text / icon colour: [standard] (the accent), or
  /// white in Quiet.
  static Color focusedText(BuildContext context, Color standard) =>
      of(context) ? text : standard;

  /// A focused card in Quiet: outline + one soft shadow, [radius] kept.
  static BoxDecoration card(BorderRadiusGeometry radius) => BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: outline, width: outlineWidth),
        // Apple TV draws no blurred shadow (GlassBlur.cheapShadows).
        boxShadow: GlassBlur.shadows(const [shadow]),
      );

  /// A focused button / menu row / list row in Quiet: tint + a hairline of
  /// the outline, so it reads from across the room on a dark page. [width]:
  /// the row's own focus border width, so focus never shifts its content.
  static BoxDecoration row(BorderRadiusGeometry radius, {double width = 1.5}) =>
      BoxDecoration(
        borderRadius: radius,
        // A flat gradient, not `color`: a ListTile under a coloured box
        // asserts (its own focus ink would be hidden).
        gradient: const LinearGradient(colors: [tint, tint]),
        border: Border.all(color: outline, width: width),
      );

  /// A selected (not focused) entry in Quiet: [base] (its idle look) with a
  /// thin [accent] bar on its start side. A rounded box can't take a
  /// one-sided border, so the bar is painted.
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

/// [FocusLook.selectedBar]: [base], then a [FocusLook.barWidth] bar at the
/// start side, inset a quarter of the height top and bottom.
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
