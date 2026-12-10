import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/subtitle_style.dart';

// A user via the owner, 2026-11-29: "customize subtitles? Such as font or
// removing the black box". SubtitleStyle is shared by both players.
void main() {
  test('the default is the old look: white on the black box', () {
    const style = SubtitleStyle();
    expect(style.textColour, Colors.white);
    expect(style.boxColour, Colors.black.withValues(alpha: 0.55));
    expect(style.shadowsFor(24), isEmpty);
    expect(style.fontFamilyFor(TargetPlatform.android), isNull);
    expect(style.mediaKit().backgroundColor, const Color(0xaa000000));
    expect(style.mediaKit().color, Colors.white);
  });

  test('outline and shadow draw no box; the edge follows the text size', () {
    const outline = SubtitleStyle(background: 'outline');
    expect(outline.boxColour, isNull);
    expect(outline.mediaKit().backgroundColor, Colors.transparent);
    final small = outline.shadowsFor(16), big = outline.shadowsFor(48);
    expect(small, hasLength(8));
    expect(big.first.offset.distance, greaterThan(small.first.offset.distance));
    const shadow = SubtitleStyle(background: 'shadow');
    expect(shadow.boxColour, isNull);
    expect(shadow.shadowsFor(24), isNotEmpty);
  });

  test('fonts every device has under that name', () {
    const serif = SubtitleStyle(font: 'serif');
    const mono = SubtitleStyle(font: 'mono');
    expect(serif.fontFamilyFor(TargetPlatform.android), 'serif');
    expect(serif.fontFamilyFor(TargetPlatform.linux), 'serif');
    expect(serif.fontFamilyFor(TargetPlatform.windows), 'Georgia');
    expect(serif.fontFamilyFor(TargetPlatform.iOS), 'Georgia');
    expect(mono.fontFamilyFor(TargetPlatform.android), 'monospace');
    expect(mono.fontFamilyFor(TargetPlatform.windows), 'Consolas');
    expect(mono.fontFamilyFor(TargetPlatform.macOS), 'Menlo');
    expect(mono.mediaKit(platform: TargetPlatform.iOS).fontFamily, 'Menlo');
  });

  test('an id from a newer app falls back to the default', () {
    const odd = SubtitleStyle(background: 'neon', colour: 'pink', font: 'x');
    expect(odd.boxColour, Colors.black.withValues(alpha: 0.55));
    expect(odd.textColour, Colors.white);
    expect(odd.fontFamilyFor(TargetPlatform.android), isNull);
    expect(
        SubtitleStyle.nameOf(SubtitleStyle.backgrounds, 'neon'), 'Black box');
    expect(const SubtitleStyle(background: 'outline', colour: 'aqua').summary,
        'Outline only · Aqua · Default');
  });
}
