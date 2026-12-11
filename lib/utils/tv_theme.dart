import 'focus_look.dart';
import 'refined_finish.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/cyberpunk_palette.dart';
import '../services/app_preferences.dart';
import 'constants.dart';

ColorScheme buildPaletteColorScheme(
    CyberpunkPalette palette, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  if (palette.trueBlack) {

    const onFocus = Color(0xFF1A1203);
    final base = isDark ? const ColorScheme.dark() : const ColorScheme.light();
    return base.copyWith(
      primary: palette.primary,
      onPrimary: onFocus,

      primaryContainer: palette.primary,
      onPrimaryContainer: palette.primary,
      secondary: palette.secondary,
      onSecondary: Colors.white,
      secondaryContainer: palette.secondary.withValues(alpha: 0.18),
      onSecondaryContainer: palette.secondary,

      tertiary: palette.primary,
      surface: isDark ? Colors.black : Colors.white,
      surfaceTint: Colors.transparent,
    );
  }
  if (palette.surface case final surface?) {

    final base = isDark ? const ColorScheme.dark() : const ColorScheme.light();
    return base.copyWith(
      primary: palette.primary,
      onPrimary: const Color(0xFF12161C),
      primaryContainer: palette.primary,
      onPrimaryContainer: palette.primary,
      secondary: palette.secondary,
      onSecondary: Colors.white,
      secondaryContainer: palette.secondary.withValues(alpha: 0.22),
      onSecondaryContainer: palette.primary,
      tertiary: palette.primary,
      surface: isDark ? surface : Colors.white,
      surfaceContainerLowest: isDark ? const Color(0xFF16181B) : null,
      surfaceContainerLow: isDark ? const Color(0xFF212428) : null,
      surfaceContainer: isDark ? const Color(0xFF26292E) : null,
      surfaceContainerHigh: isDark ? const Color(0xFF2C3035) : null,
      surfaceContainerHighest: isDark ? const Color(0xFF33373D) : null,
      outline: isDark ? const Color(0xFF6B7178) : null,
      outlineVariant: isDark ? const Color(0xFF3E4248) : null,
      surfaceTint: Colors.transparent,
    );
  }
  if (!palette.isMinimal) {
    final seeded =
        ColorScheme.fromSeed(seedColor: palette.primary, brightness: brightness)
            .copyWith(secondary: palette.secondary);
    final hasHighlight = palette.highlight != null;
    if (palette.vivid) {
      return seeded.copyWith(
        primary: palette.primary,
        onPrimary: Colors.black,
        tertiary: palette.primary,
        primaryContainer: palette.primary,
      );
    }

    return seeded.copyWith(
      primary: hasHighlight ? palette.primary : seeded.primary,
      onPrimary: hasHighlight ? Colors.white : seeded.onPrimary,

      tertiary: hasHighlight ? palette.secondary : seeded.primary,

      primaryContainer: hasHighlight ? palette.primary : seeded.primary,
    );
  }

  final neutral = isDark ? Colors.white : Colors.black;
  final neutralDim = isDark ? Colors.white70 : Colors.black54;
  final onNeutral = isDark ? Colors.black : Colors.white;
  final base = isDark ? const ColorScheme.dark() : const ColorScheme.light();
  return base.copyWith(
    primary: neutral,
    onPrimary: onNeutral,

    primaryContainer: neutral,
    onPrimaryContainer: neutral,
    secondary: neutralDim,
    onSecondary: onNeutral,
    secondaryContainer: neutral.withValues(alpha: 0.12),
    onSecondaryContainer: neutral,

    tertiary: neutral,
    surface: isDark ? Colors.black : Colors.white,
    surfaceTint: Colors.transparent,
  );
}

class MinimalGlassFocus extends StatelessWidget {
  const MinimalGlassFocus(
      {super.key,
      required this.active,
      required this.borderRadius,
      required this.child});

  final bool active;
  final double borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(

            child: active
                ? DecoratedBox(

                    decoration: FocusLook.of(context)
                        ? FocusLook.row(BorderRadius.circular(borderRadius))
                        : BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(borderRadius),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.8),
                          width: 1.5),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          child,
        ],
      ),
    );
  }
}

Widget withTvThemeIfNeeded(BuildContext context, WidgetBuilder builder) {
  final prefs = context.watch<AppPreferences>();
  final isTv = prefs.layoutMode == 'tv' ||
      (prefs.layoutMode == 'auto' &&
          MediaQuery.of(context).size.width >=
              AppConstants.tvLayoutWidthThreshold);
  if (!isTv) return Builder(builder: builder);
  return Theme(
      data: tvThemeFor(prefs.palette, prefs.refinedFinish,
          quiet: prefs.quietFocus),
      child: Builder(builder: builder));
}

ThemeData tvThemeFor(CyberpunkPalette palette, bool refinedFinish,
    {bool quiet = false}) {
  final key = (palette, refinedFinish, quiet);
  final cached = _tvThemes[key];
  if (cached != null) return cached;
  if (_tvThemes.length >= 16) _tvThemes.clear();
  return _tvThemes[key] = _tvTheme(palette, refinedFinish, quiet);
}

final _tvThemes = <(CyberpunkPalette, bool, bool), ThemeData>{};

ThemeData _tvTheme(CyberpunkPalette palette, bool refinedFinish, bool quiet) {

  final scheme = buildPaletteColorScheme(palette, Brightness.dark);
  return RefinedFinish.apply(
      ThemeData(
        colorScheme: scheme,
        useMaterial3: true,

        appBarTheme: const AppBarTheme(centerTitle: false),

        focusColor: Colors.white.withValues(alpha: 0.16),

        outlinedButtonTheme:
            OutlinedButtonThemeData(style: _tvButtonStyle(scheme)),
        filledButtonTheme:
            FilledButtonThemeData(style: tvFilledButtonStyle(scheme)),
        textButtonTheme: TextButtonThemeData(style: _tvButtonStyle(scheme)),

        iconButtonTheme:
            IconButtonThemeData(style: _tvButtonStyle(scheme, isIcon: true)),
      ),
      refinedFinish,
      quiet: quiet);
}

ButtonStyle tvFilledButtonStyle(ColorScheme scheme) {
  final cached = _tvFilledStyles[scheme];
  if (cached != null) return cached;
  if (_tvFilledStyles.length >= 16) _tvFilledStyles.clear();
  return _tvFilledStyles[scheme] = _buildTvFilledButtonStyle(scheme);
}

final _tvFilledStyles = <ColorScheme, ButtonStyle>{};

ButtonStyle _buildTvFilledButtonStyle(ColorScheme scheme) {
  bool on(Set<WidgetState> s) =>
      s.contains(WidgetState.focused) && !s.contains(WidgetState.disabled);
  return ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.disabled)) return null;
      return on(s)
          ? Color.lerp(Colors.black, scheme.primaryContainer, 0.4)
          : Colors.transparent;
    }),
    foregroundColor: WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.disabled)) return null;
      return on(s) ? scheme.primary : scheme.onSurface;
    }),
    iconColor: WidgetStateProperty.resolveWith((s) {
      if (s.contains(WidgetState.disabled)) return null;
      return on(s) ? scheme.tertiary : scheme.onSurface;
    }),
    side: WidgetStateProperty.resolveWith((s) {
      if (on(s)) return BorderSide(color: scheme.primary, width: 2);
      if (s.contains(WidgetState.disabled)) {
        return BorderSide(color: scheme.onSurface.withValues(alpha: 0.12));
      }
      return BorderSide(color: scheme.outline);
    }),
    elevation: WidgetStateProperty.resolveWith((s) => on(s) ? 6 : 0),
    shadowColor: WidgetStatePropertyAll(scheme.primary.withValues(alpha: 0.6)),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  );
}

ButtonStyle _tvButtonStyle(ColorScheme scheme, {bool isIcon = false}) {
  const focusFill = Colors.transparent;
  final focusForeground = isIcon ? scheme.tertiary : scheme.primary;
  final focusBorder = scheme.primary;
  return ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) return focusFill;
      return null;
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) return focusForeground;
      return null;
    }),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) {
        return BorderSide(color: focusBorder, width: 2);
      }
      return null;
    }),
  );
}
