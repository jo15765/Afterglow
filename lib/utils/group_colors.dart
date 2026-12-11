import 'package:flutter/material.dart';

LinearGradient groupColorFade(Color color) => LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [
        color.withValues(alpha: 0.42),
        color.withValues(alpha: 0.14),
        color.withValues(alpha: 0),
      ],
      stops: const [0, 0.55, 1],
    );

class GroupColor {
  const GroupColor(this.id, this.name, this.color);

  final String id;

  final String name;
  final Color color;

  static const presets = [
    GroupColor('red', 'Red', Color(0xFFFF5252)),
    GroupColor('orange', 'Orange', Color(0xFFFF9800)),
    GroupColor('yellow', 'Yellow', Color(0xFFFFD600)),
    GroupColor('green', 'Green', Color(0xFF66BB6A)),
    GroupColor('aqua', 'Aqua', Color(0xFF26C6DA)),
    GroupColor('blue', 'Blue', Color(0xFF448AFF)),
    GroupColor('purple', 'Purple', Color(0xFFB388FF)),
    GroupColor('pink', 'Pink', Color(0xFFFF4081)),
  ];

  static const ownScope = 'own';

  static GroupColor? byId(String? id) {
    if (id == null) return null;
    for (final c in presets) {
      if (c.id == id) return c;
    }
    return null;
  }

  static Color? of(String? id) => byId(id)?.color;
}

Color? columnLineColorOf(String id, ColorScheme scheme) => switch (id) {
      '' => null,
      'accent' => scheme.primary,
      'white' => Colors.white70,
      'none' => Colors.transparent,
      _ => GroupColor.of(id),
    };
