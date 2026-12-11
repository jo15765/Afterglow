import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import '../services/app_preferences.dart';
import '../utils/desktop_platform.dart';
import '../utils/refined_finish.dart';

class FrostedTabBar {
  FrostedTabBar._();

  static bool device({required bool television}) =>
      !television && !isDesktopTarget && !isAppleTv;

  static bool on(AppPreferences? prefs) =>
      prefs != null &&
      device(television: prefs.isTelevision) &&
      prefs.frostedTabBar;
}

class PhonePillItem {
  const PhonePillItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
}

class PhonePillSlot extends StatelessWidget {
  const PhonePillSlot({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.iconColor,
    this.detail,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  final Color? iconColor;

  final String? detail;

  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: semanticLabel ?? label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.all(5),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(

            color: selected
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
                color: selected
                    ? Colors.white.withValues(alpha: 0.18)
                    : Colors.transparent),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 24,
                  color:
                      selected ? scheme.primary : iconColor ?? Colors.white70),
              const SizedBox(height: 3),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                          color: selected ? Colors.white : Colors.white70,
                          fontSize: 11.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500)),
                ),
              ),
              if (detail case final detail?)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(detail,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(color: scheme.primary, fontSize: 9.5)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class PhonePillShell extends StatelessWidget {
  const PhonePillShell(
      {super.key, required this.child, this.frosted = false, this.glass});

  final Widget child;

  final PillGlass? glass;

  final bool frosted;

  static const radius = 34.0;

  static const frostSigma = 24.0;

  @override
  Widget build(BuildContext context) {
    if (glass case final glass?) return _own(glass);
    if (frosted) {
      final shape = BorderRadius.circular(radius);
      return RepaintBoundary(
        child: ClipRRect(
          borderRadius: shape,
          child: BackdropFilter(
            enabled: GlassBlur.backdrop,
            filter: ImageFilter.blur(sigmaX: frostSigma, sigmaY: frostSigma),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x592B3039), Color(0x800D0F13)],
                ),
                borderRadius: shape,
              ),
              child: _glass(const _GlassRimPainter(radius, frosted: true)),
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x9E2B3039), Color(0xB80D0F13)],
        ),
        borderRadius: BorderRadius.circular(radius),

        boxShadow: GlassBlur.shadows(const [
          BoxShadow(color: Colors.black54, blurRadius: 14),
        ]),
      ),
      child: _glass(const _GlassRimPainter(radius)),
    );
  }

  Widget _glass(_GlassRimPainter rim) => CustomPaint(
        painter: const _GlassSheenPainter(radius),
        foregroundPainter: rim,
        child: ClipRRect(
            borderRadius: BorderRadius.circular(radius - 1), child: child),
      );

  Widget _own(PillGlass glass) {
    final shape = BorderRadius.circular(radius);
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        for (final c in glass.frost
            ? const [Color(0x592B3039), Color(0x800D0F13)]
            : const [Color(0x9E2B3039), Color(0xB80D0F13)])
          glass.colourOf(c)
      ],
    );
    final inside = ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1), child: child);
    final lit = glass.edgeLight
        ? CustomPaint(
            painter: const _GlassSheenPainter(radius),
            foregroundPainter: _GlassRimPainter(radius, frosted: glass.frost),
            child: inside)
        : inside;
    if (glass.frost) {
      return RepaintBoundary(
        child: ClipRRect(
          borderRadius: shape,
          child: BackdropFilter(
            enabled: GlassBlur.backdrop && glass.blur > 0,
            filter: ImageFilter.blur(sigmaX: glass.blur, sigmaY: glass.blur),
            child: DecoratedBox(
              decoration:
                  BoxDecoration(gradient: gradient, borderRadius: shape),
              child: lit,
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: shape,
        boxShadow: GlassBlur.shadows(const [
          BoxShadow(color: Colors.black54, blurRadius: 14),
        ]),
      ),
      child: lit,
    );
  }
}

@immutable
class PillGlass {
  const PillGlass({
    this.frost = true,
    this.blur = PhonePillShell.frostSigma,
    this.colour = 1,
    this.tint,
    this.edgeLight = true,
  });

  final bool frost;

  final double blur;

  final double colour;

  final Color? tint;

  final bool edgeLight;

  Color colourOf(Color base) {
    final tint = this.tint;
    final mixed = tint == null
        ? base.withValues(alpha: 1)
        : Color.lerp(base.withValues(alpha: 1), tint, 0.45)!;
    return mixed.withValues(alpha: (base.a * colour).clamp(0.0, 1.0));
  }

  @override
  bool operator ==(Object other) =>
      other is PillGlass &&
      other.frost == frost &&
      other.blur == blur &&
      other.colour == colour &&
      other.tint == tint &&
      other.edgeLight == edgeLight;

  @override
  int get hashCode => Object.hash(frost, blur, colour, tint, edgeLight);
}

class _GlassSheenPainter extends CustomPainter {
  const _GlassSheenPainter(this.radius);
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final top = Rect.fromLTWH(0, 0, size.width, size.height * 0.55);
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(
        rect, Radius.circular(math.min(radius, size.height / 2))));
    canvas.drawRect(
        top,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x17FFFFFF), Color(0x00FFFFFF)],
          ).createShader(top));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassSheenPainter old) => old.radius != radius;
}

class _GlassRimPainter extends CustomPainter {
  const _GlassRimPainter(this.radius, {this.frosted = false});
  final double radius;
  final bool frosted;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final r = math.min(radius, size.height / 2);
    canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(0.6), Radius.circular(r - 0.6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: frosted
                ? const [
                    Color(0x8CFFFFFF),
                    Color(0x3DFFFFFF),
                    Color(0x29FFFFFF),
                    Color(0x3DFFFFFF),
                  ]
                : const [
                    Color(0x73FFFFFF),
                    Color(0x1FFFFFFF),
                    Color(0x0DFFFFFF),
                    Color(0x24FFFFFF),
                  ],
            stops: const [0, 0.45, 0.8, 1],
          ).createShader(rect));
  }

  @override
  bool shouldRepaint(_GlassRimPainter old) =>
      old.radius != radius || old.frosted != frosted;
}

class PhonePillBar extends StatelessWidget {
  const PhonePillBar({
    super.key,
    required this.items,
    this.padding = const EdgeInsets.fromLTRB(0, 6, 0, 8),
    this.frosted = false,
    this.glass,
    this.bottomMinimum = 0,
  });

  final List<PhonePillItem> items;
  final EdgeInsets padding;

  final bool frosted;

  final PillGlass? glass;

  final double bottomMinimum;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: EdgeInsets.only(bottom: bottomMinimum),
      child: Padding(
        padding: padding,
        child: PhonePillShell(
          frosted: frosted,
          glass: glass,
          child: Row(children: [
            for (final item in items)
              Expanded(
                child: PhonePillSlot(
                  icon: item.icon,
                  label: item.label,
                  selected: item.selected,
                  onTap: item.onTap,
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class PhonePillLayout extends StatelessWidget {
  const PhonePillLayout({
    super.key,
    required this.body,
    required this.pill,
    this.frosted = false,
  });

  final Widget body;
  final Widget pill;
  final bool frosted;

  @override
  Widget build(BuildContext context) => CustomMultiChildLayout(
        delegate: _PillLayoutDelegate(frosted: frosted),
        children: [
          LayoutId(
            id: _PillPart.body,
            child: LayoutBuilder(builder: (context, constraints) {
              final covered = constraints is _UnderPillConstraints
                  ? constraints.pillHeight
                  : 0.0;
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: covered > 0
                    ? media.copyWith(
                        padding: media.padding.copyWith(bottom: covered))
                    : media,
                child: PhonePillInset(height: covered, child: body),
              );
            }),
          ),

          LayoutId(id: _PillPart.pill, child: pill),
        ],
      );
}

class PhonePillInset extends InheritedWidget {
  const PhonePillInset({super.key, required this.height, required super.child});

  final double height;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhonePillInset>()?.height ?? 0;

  @override
  bool updateShouldNotify(PhonePillInset oldWidget) =>
      height != oldWidget.height;
}

enum _PillPart { body, pill }

class _PillLayoutDelegate extends MultiChildLayoutDelegate {
  _PillLayoutDelegate({required this.frosted});

  final bool frosted;

  @override
  void performLayout(Size size) {
    final pill = layoutChild(
        _PillPart.pill,
        BoxConstraints(
            minWidth: size.width,
            maxWidth: size.width,
            maxHeight: size.height));
    final top = math.max(0.0, size.height - pill.height);
    positionChild(_PillPart.pill, Offset(0, top));
    layoutChild(
        _PillPart.body,
        frosted
            ? _UnderPillConstraints(
                width: size.width,
                height: size.height,
                pillHeight: size.height - top)
            : BoxConstraints.tightFor(width: size.width, height: top));
    positionChild(_PillPart.body, Offset.zero);
  }

  @override
  bool shouldRelayout(_PillLayoutDelegate oldDelegate) =>
      oldDelegate.frosted != frosted;
}

class _UnderPillConstraints extends BoxConstraints {
  const _UnderPillConstraints({
    required double width,
    required double height,
    required this.pillHeight,
  }) : super(
            minWidth: width,
            maxWidth: width,
            minHeight: height,
            maxHeight: height);

  final double pillHeight;

  @override
  bool operator ==(Object other) =>
      other is _UnderPillConstraints &&
      super == other &&
      other.pillHeight == pillHeight;

  @override
  int get hashCode => Object.hash(super.hashCode, pillHeight);
}
