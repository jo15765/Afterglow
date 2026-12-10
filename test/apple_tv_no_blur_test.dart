import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/refined_finish.dart';

/// Apple TV draws no blur (owner, 2026-11-28: "investigate every blur menu
/// and fix them on tvOS"): every boxShadow / text shadow in lib goes through
/// GlassBlur.shadows.
void main() {
  tearDown(() => GlassBlur.cheapShadows = false);

  const glow = BoxShadow(color: Color(0x66FFD700), blurRadius: 12);
  const drop =
      BoxShadow(color: Colors.black54, blurRadius: 28, offset: Offset(0, 10));
  const text = Shadow(color: Colors.black, blurRadius: 8);

  test('elsewhere every shadow stays as it is', () {
    GlassBlur.cheapShadows = false;
    final list = [glow, drop];
    expect(GlassBlur.shadows(list), same(list));
  });

  test('Apple TV: a glow is a sharp ring, a drop shadow goes, text is sharp',
      () {
    GlassBlur.cheapShadows = true;
    final boxes = GlassBlur.shadows([glow, drop])!;
    expect(boxes, hasLength(1));
    expect(boxes.single.blurRadius, 0);
    expect(boxes.single.spreadRadius, 2);
    expect(boxes.single.color, glow.color);
    final texts = GlassBlur.shadows([text])!;
    expect(texts.single.blurRadius, 0);
    expect(texts.single.offset, const Offset(0, 1));
    expect(GlassBlur.backdrop, isFalse);
  });

  test('no file in lib draws a shadow outside GlassBlur.shadows', () {
    final bare =
        RegExp(r'\b(boxShadow|shadows):(?!\s*(GlassBlur\.shadows\(|null\b))');
    final found = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.endsWith('utils/refined_finish.dart')) continue;
      // Across line breaks: the formatter puts the call on the next line.
      final text = entity.readAsStringSync();
      for (final m in bare.allMatches(text)) {
        final line = text.substring(0, m.start).split('\n').length;
        found.add('$path:$line');
      }
    }
    expect(found, isEmpty,
        reason: 'wrap these in GlassBlur.shadows(...): Apple TV draws no blur');
  });
}
