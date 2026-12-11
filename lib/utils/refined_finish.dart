import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'desktop_platform.dart' show isAppleTv;
import 'focus_look.dart';

class GlassBlur {
  GlassBlur._();

  static int _videoScreens = 0;

  static bool get live => _videoScreens == 0 && !movingVideo();

  static bool Function() movingVideo = () => false;

  static Duration motion(Duration normal) => live ? normal : Duration.zero;

  static void videoScreenOpened() => _videoScreens++;

  static void videoScreenClosed() =>
      _videoScreens = math.max(0, _videoScreens - 1);

  static bool cheapShadows = isAppleTv;

  static bool get backdrop => live && !cheapShadows;

  static List<T>? shadows<T extends Shadow>(List<T>? list) {
    if (!cheapShadows || list == null || list.isEmpty) return list;
    final out = <Shadow>[];
    for (final s in list) {
      if (s.blurRadius <= 0) {
        out.add(s);
      } else if (s is BoxShadow) {
        if (s.offset == Offset.zero) {
          out.add(BoxShadow(
              color: s.color,
              spreadRadius: s.spreadRadius + (s.blurRadius / 6).clamp(1.0, 3.0),
              blurStyle: s.blurStyle));
        }
      } else {
        out.add(Shadow(
            color: s.color,
            offset: s.offset == Offset.zero ? const Offset(0, 1) : s.offset));
      }
    }
    return out.cast<T>();
  }
}

class RefinedFinish extends ThemeExtension<RefinedFinish> {
  const RefinedFinish({required this.enabled});
  final bool enabled;

  static bool of(BuildContext context) =>
      Theme.of(context).extension<RefinedFinish>()?.enabled ?? false;

  @override
  bool operator ==(Object other) =>
      other is RefinedFinish && other.enabled == enabled;

  @override
  int get hashCode => enabled.hashCode;

  static final _applied = <(ThemeData, bool, bool), ThemeData>{};

  static ThemeData apply(ThemeData base, bool enabled, {bool quiet = false}) {
    final key = (base, enabled, quiet);
    final cached = _applied[key];
    if (cached != null) return cached;
    if (_applied.length >= 16) _applied.clear();
    return _applied[key] = _apply(base, enabled && !quiet, quiet);
  }

  static ThemeData _apply(ThemeData base, bool enabled, bool quiet) {
    final result = base.copyWith(extensions: [
      ...base.extensions.values
          .where((value) => value is! RefinedFinish && value is! FocusLook),
      RefinedFinish(enabled: enabled),
      FocusLook(quiet: quiet),
    ]);
    if (quiet) return _quietButtons(result);
    if (!enabled) return result;
    const panel = Color(0xEE24272D);
    return result.copyWith(
      dialogTheme: base.dialogTheme.copyWith(
          backgroundColor: panel, surfaceTintColor: Colors.transparent),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
          backgroundColor: panel,
          modalBackgroundColor: panel,
          surfaceTintColor: Colors.transparent),
      popupMenuTheme: base.popupMenuTheme
          .copyWith(color: panel, surfaceTintColor: Colors.transparent),
      filledButtonTheme: FilledButtonThemeData(
          style: _button(base.filledButtonTheme.style, base.colorScheme)),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: _button(base.outlinedButtonTheme.style, base.colorScheme)),
      textButtonTheme: TextButtonThemeData(
          style: _button(base.textButtonTheme.style, base.colorScheme)),
      iconButtonTheme: IconButtonThemeData(
          style: _button(base.iconButtonTheme.style, base.colorScheme)),
    );
  }

  static ThemeData _quietButtons(ThemeData base) => base.copyWith(
        focusColor: FocusLook.tint,
        filledButtonTheme:
            FilledButtonThemeData(style: _quiet(base.filledButtonTheme.style)),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: _quiet(base.outlinedButtonTheme.style)),
        textButtonTheme:
            TextButtonThemeData(style: _quiet(base.textButtonTheme.style)),
        iconButtonTheme:
            IconButtonThemeData(style: _quiet(base.iconButtonTheme.style)),
      );

  static ButtonStyle _quiet(ButtonStyle? original) {
    bool on(Set<WidgetState> s) =>
        s.contains(WidgetState.focused) && !s.contains(WidgetState.disabled);
    return (original ?? const ButtonStyle()).copyWith(
      backgroundColor: WidgetStateProperty.resolveWith((s) => on(s)
          ? FocusLook.tint
          : original?.backgroundColor?.resolve(s)),
      foregroundColor: WidgetStateProperty.resolveWith((s) => on(s)
          ? FocusLook.text
          : original?.foregroundColor?.resolve(s)),
      iconColor: WidgetStateProperty.resolveWith(
          (s) => on(s) ? FocusLook.text : original?.iconColor?.resolve(s)),
      side: WidgetStateProperty.resolveWith((s) => on(s)
          ? const BorderSide(color: FocusLook.outline, width: 1.5)
          : original?.side?.resolve(s)),
      overlayColor: WidgetStateProperty.resolveWith((s) => on(s)
          ? Colors.transparent
          : original?.overlayColor?.resolve(s)),
      elevation: WidgetStateProperty.resolveWith(
          (s) => on(s) ? 0 : original?.elevation?.resolve(s)),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    );
  }

  static ButtonStyle _button(ButtonStyle? original, ColorScheme scheme) =>
      (original ?? const ButtonStyle()).copyWith(
        backgroundColor: WidgetStateProperty.resolveWith((states) {

          if (states.contains(WidgetState.focused) &&
              !states.contains(WidgetState.disabled)) {
            return Colors.white.withValues(alpha: 0.10);
          }
          return original?.backgroundColor?.resolve(states);
        }),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.focused)) return Colors.transparent;
          return original?.overlayColor?.resolve(states);
        }),
      );

  static BoxDecoration decorate(BuildContext context, BoxDecoration original,
      {bool focused = false, bool artwork = false, bool focusOnly = false}) {
    if (!of(context) || (focusOnly && !focused)) return original;
    final translucent = RefinedFinishBackdrop.of(context);

    final shadows = GlassBlur.shadows(<BoxShadow>[
      if (focused)
        BoxShadow(
            color: Theme.of(context)
                .colorScheme
                .primary
                .withValues(alpha: translucent ? 0.12 : 0.42),
            blurRadius: 19,
            spreadRadius: 1),
      BoxShadow(
          color: Colors.black.withValues(
              alpha: translucent
                  ? (focused ? 0.08 : 0.05)
                  : (focused ? 0.65 : 0.4)),
          blurRadius: focused ? 18 : 11,
          offset: Offset(0, focused ? 7 : 4)),
    ])!;
    if (artwork || original.image != null) {
      return original.copyWith(boxShadow: shadows);
    }
    final base = surface(context, original.color ?? Colors.black);

    final flat = GlassBlur.cheapShadows;
    final tint = Color.alphaBlend(
        Theme.of(context)
            .colorScheme
            .primaryContainer
            .withValues(alpha: focused ? 0.19 : 0.025),
        base);

    Color reflection(Color color, double alpha) =>
        translucent ? color.withValues(alpha: alpha) : color;
    final painted = original.copyWith(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          reflection(
              Color.alphaBlend(
                  Colors.white.withValues(
                      alpha: focused
                          ? (flat ? 0.16 : 0.25)
                          : (flat ? 0.07 : 0.15)),
                  tint),
              focused ? 0.32 : 0.18),
          reflection(
              Color.alphaBlend(
                  Colors.white.withValues(alpha: flat ? 0.03 : 0.055), tint),
              focused ? 0.24 : 0.10),
          reflection(tint, focused ? 0.22 : 0.08),
          reflection(
              Color.alphaBlend(Colors.black.withValues(alpha: 0.18), base),
              focused ? 0.28 : 0.12),
        ],
        stops: const [0, 0.09, 0.30, 1],
      ),
      boxShadow: shadows,
    );
    return _GlassDecoration(painted,
        rim: focused ? (flat ? 0.5 : 0.68) : (flat ? 0.16 : 0.32));
  }

  static BoxDecoration artworkRim(BuildContext context, BorderRadius radius,
      {bool focused = false}) {
    final base = BoxDecoration(borderRadius: radius);
    return of(context)
        ? _GlassDecoration(base, rim: focused ? 0.7 : 0.32)
        : base;
  }

  static Color surface(BuildContext context, Color original) {
    if (!of(context)) return original;

    final resolved = Color.alphaBlend(original, const Color(0xFF14171C));

    final tinted = Color.alphaBlend(
        GlassBlur.cheapShadows
            ? const Color(0x137C8CA4)
            : const Color(0x267C8CA4),
        resolved);
    return tinted.withValues(
        alpha: RefinedFinishBackdrop.of(context)
            ? math.min(original.a, 0.20)
            : math.max(original.a, 0.78));
  }

  @override
  RefinedFinish copyWith({bool? enabled}) =>
      RefinedFinish(enabled: enabled ?? this.enabled);

  @override
  RefinedFinish lerp(covariant RefinedFinish? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

class RefinedFinishBackdrop extends InheritedWidget {
  const RefinedFinishBackdrop(
      {super.key, required this.translucent, required super.child});
  final bool translucent;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<RefinedFinishBackdrop>()
          ?.translucent ??
      false;

  @override
  bool updateShouldNotify(RefinedFinishBackdrop oldWidget) =>
      translucent != oldWidget.translucent;
}

class _GlassDecoration extends BoxDecoration {
  _GlassDecoration(this.base, {required this.rim})
      : super(
            color: base.color,
            image: base.image,
            border: base.border,
            borderRadius: base.borderRadius,
            boxShadow: base.boxShadow,
            gradient: base.gradient,
            backgroundBlendMode: base.backgroundBlendMode,
            shape: base.shape);
  final BoxDecoration base;
  final double rim;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _GlassPainter(this, onChanged);

  @override
  bool operator ==(Object other) =>
      other is _GlassDecoration && super == other && rim == other.rim;
  @override
  int get hashCode => Object.hash(super.hashCode, rim);
}

class _GlassPainter extends BoxPainter {
  _GlassPainter(this.glass, VoidCallback? onChanged)
      : basePainter = glass.base.createBoxPainter(onChanged),
        super(onChanged);
  final _GlassDecoration glass;
  final BoxPainter basePainter;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    basePainter.paint(canvas, offset, configuration);
    final size = configuration.size;
    if (size == null || size.shortestSide < 5) return;
    final rect = offset & size;
    final radius = glass.borderRadius
            ?.resolve(configuration.textDirection ?? TextDirection.ltr) ??
        BorderRadius.zero;
    Path edge(double inset) => Path()
      ..addPath(
          glass.shape == BoxShape.circle
              ? (Path()
                ..addOval(Rect.fromCircle(
                    center: rect.center,
                    radius: size.shortestSide / 2 - inset)))
              : (Path()..addRRect(radius.toRRect(rect.deflate(inset)))),
          Offset.zero);
    final highlight = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: glass.rim),
            Colors.white.withValues(alpha: glass.rim * 0.32),
            Colors.white.withValues(alpha: 0.035),
            Colors.white.withValues(alpha: glass.rim * 0.45)
          ],
          stops: const [
            0,
            0.35,
            0.7,
            1
          ]).createShader(rect);
    canvas.drawPath(edge(0.85), highlight);
    canvas.drawPath(
        edge(2.25),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = Colors.white.withValues(alpha: glass.rim * 0.16));
  }

  @override
  void dispose() {
    basePainter.dispose();
    super.dispose();
  }
}
