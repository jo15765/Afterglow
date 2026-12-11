import 'package:flutter/material.dart';

class CyberpunkPalette {
  const CyberpunkPalette({
    required this.id,
    required this.label,
    required this.primary,
    required this.secondary,
    this.isMinimal = false,
    this.highlight,
    this.trueBlack = false,
    this.vivid = false,
    this.surface,
  });

  final bool vivid;

  final Color? surface;

  final String id;
  final String label;

  final Color primary;

  final Color secondary;

  final Color? highlight;

  final bool isMinimal;

  final bool trueBlack;
}
