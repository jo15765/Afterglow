import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'refined_finish.dart';

@immutable
class SubtitleStyle {
  const SubtitleStyle(
      {this.background = 'box', this.colour = 'white', this.font = ''});

  final String background;

  final String colour;

  final String font;

  static const backgrounds = [
    ('box', 'Black box'),
    ('faded', 'Faded box'),
    ('outline', 'Outline only'),
    ('shadow', 'Shadow only'),
  ];
  static const colours = [
    ('white', 'White'),
    ('yellow', 'Yellow'),
    ('aqua', 'Aqua'),
    ('green', 'Green'),
  ];
  static const fonts = [
    ('', 'Default'),
    ('serif', 'Serif'),
    ('mono', 'Monospace'),
  ];

  static String nameOf(List<(String, String)> choices, String id) =>
      (choices.where((c) => c.$1 == id).firstOrNull ?? choices.first).$2;

  String get summary => [
        tr(nameOf(backgrounds, background)),
        tr(nameOf(colours, colour)),
        tr(nameOf(fonts, font)),
      ].join(' · ');

  Color get textColour => switch (colour) {
        'yellow' => const Color(0xFFFFE14D),
        'aqua' => const Color(0xFF7FEFFF),
        'green' => const Color(0xFF8CFF8C),
        _ => Colors.white,
      };

  Color? get boxColour => switch (background) {
        'faded' => Colors.black.withValues(alpha: 0.28),
        'outline' || 'shadow' => null,
        _ => Colors.black.withValues(alpha: 0.55),
      };

  List<Shadow> shadowsFor(double fontSize) {
    switch (background) {
      case 'outline':
        final w = (fontSize / 16).clamp(1.0, 3.0);
        return [
          for (final (dx, dy) in const [
            (-1.0, -1.0), (0.0, -1.0), (1.0, -1.0), (1.0, 0.0),
            (1.0, 1.0), (0.0, 1.0), (-1.0, 1.0), (-1.0, 0.0),
          ])
            Shadow(
                color: Colors.black,
                offset: Offset(dx * w, dy * w),
                blurRadius: w / 2),
        ];
      case 'shadow':
        final w = (fontSize / 14).clamp(1.5, 4.0);
        return [
          Shadow(
              color: Colors.black.withValues(alpha: 0.9),
              offset: Offset(w, w),
              blurRadius: w * 1.5),
          Shadow(color: Colors.black.withValues(alpha: 0.6), blurRadius: w * 3),
        ];
      case 'faded':
        return [
          Shadow(
              color: Colors.black.withValues(alpha: 0.7),
              blurRadius: (fontSize / 10).clamp(1.5, 4.0)),
        ];
      default:
        return const [];
    }
  }

  String? fontFamilyFor(TargetPlatform platform) {
    final generic = platform == TargetPlatform.android ||
        platform == TargetPlatform.linux ||
        platform == TargetPlatform.fuchsia;
    return switch (font) {
      'serif' => generic ? 'serif' : 'Georgia',
      'mono' => generic
          ? 'monospace'
          : platform == TargetPlatform.windows
              ? 'Consolas'
              : 'Menlo',
      _ => null,
    };
  }

  TextStyle apply(TextStyle base, {TargetPlatform? platform}) => base.copyWith(
        color: textColour,
        fontFamily: fontFamilyFor(platform ?? defaultTargetPlatform),

        shadows: GlassBlur.shadows(shadowsFor(base.fontSize ?? 24)),
      );

  TextStyle mediaKit({TargetPlatform? platform}) => apply(
        TextStyle(
          height: 1.4,
          fontSize: 32.0,
          letterSpacing: 0.0,
          wordSpacing: 0.0,
          fontWeight: font == '' ? FontWeight.normal : FontWeight.w500,
          backgroundColor: switch (background) {
            'faded' => const Color(0x48000000),
            'outline' || 'shadow' => Colors.transparent,
            _ => const Color(0xaa000000),
          },
        ),
        platform: platform,
      );

  @override
  bool operator ==(Object other) =>
      other is SubtitleStyle &&
      other.background == background &&
      other.colour == colour &&
      other.font == font;

  @override
  int get hashCode => Object.hash(background, colour, font);
}
