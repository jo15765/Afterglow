import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/tv_theme.dart';

void main() {
  ThemeData build(bool refined) => RefinedFinish.apply(
      ThemeData(colorScheme: const ColorScheme.dark(), useMaterial3: true),
      refined);

  for (final refined in [false, true]) {
    test('the same inputs give the same theme (refined $refined)', () {
      expect(identical(build(refined), build(refined)), isTrue);
    });
  }

  test('the finish switch still changes the theme', () {
    expect(build(true) == build(false), isFalse);
    expect(build(true).extension<RefinedFinish>()?.enabled, isTrue);
    expect(build(false).extension<RefinedFinish>()?.enabled, isFalse);
  });

  for (final refined in [false, true]) {
    test('the TV theme is built once per palette (refined $refined)', () {
      final palette = AppConstants.cyberpunkPalettes.first;
      expect(
          identical(tvThemeFor(palette, refined), tvThemeFor(palette, refined)),
          isTrue);
    });
  }
}
