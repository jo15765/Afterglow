// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Focus style Quiet: decorations that loop (RedZone's breathing, Multiview's
// SWAP blink, the cast bubbles' drift) stay on their rest frame and never
// start their controller. Standard keeps them moving.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/multiview_screen.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:nox_iptv/widgets/cast_bubbles.dart';
import 'package:nox_iptv/widgets/sports_widgets.dart';

ThemeData _theme({required bool quiet}) => RefinedFinish.apply(
    ThemeData(
        colorScheme: buildPaletteColorScheme(
            AppConstants.cyberpunkPalettes.first, Brightness.dark)),
    false,
    quiet: quiet);

Future<void> _pump(WidgetTester tester, bool quiet, Widget child) =>
    tester.pumpWidget(MaterialApp(
        theme: _theme(quiet: quiet),
        home: Scaffold(body: Center(child: child))));

void main() {
  // A profile switch while one of them is on screen: the theme changes
  // under it.
  testWidgets('switching profiles stops and restarts the loops',
      (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    Widget all() => Column(children: [
          RedZonePill(focusNode: node, onTap: () {}, onFocus: () {}),
          const MultiviewSwapModePill(),
          const SizedBox(
              width: 700,
              height: 300,
              child: CastBubbles(
                  names: ['Tom Hardy'],
                  visible: true,
                  area: CastBubbles.wideArea)),
        ]);
    await _pump(tester, false, all());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.hasRunningAnimations, isTrue);
    await _pump(tester, true, all());
    // Never settles if one of them still loops.
    await tester.pumpAndSettle();
    await _pump(tester, false, all());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  for (final quiet in [false, true]) {
    final label = quiet ? 'Quiet' : 'Standard';

    testWidgets('RedZone pill ($label)', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await _pump(tester, quiet,
          RedZonePill(focusNode: node, onTap: () {}, onFocus: () {}));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.hasRunningAnimations, !quiet);
      // Rest frame: not lifted.
      final lift = tester
          .widget<Transform>(find
              .descendant(
                  of: find.byType(RedZonePill),
                  matching: find.byType(Transform))
              .first)
          .transform
          .getTranslation()
          .y;
      expect(lift == 0, quiet);
      // Focus starts the breathing in Standard only.
      node.requestFocus();
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.hasRunningAnimations, !quiet);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Multiview SWAP pill ($label)', (tester) async {
      await _pump(tester, quiet, const MultiviewSwapModePill());
      await tester.pump(const Duration(milliseconds: 650));
      expect(tester.hasRunningAnimations, !quiet);
      if (quiet) {
        final fade = tester.widget<FadeTransition>(find
            .descendant(
                of: find.byType(MultiviewSwapModePill),
                matching: find.byType(FadeTransition))
            .first);
        expect(fade.opacity.value, 1.0);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('cast bubbles ($label)', (tester) async {
      await _pump(
          tester,
          quiet,
          const SizedBox(
              width: 800,
              height: 450,
              child: CastBubbles(
                  names: ['Tom Hardy', 'Rose Byrne'],
                  visible: true,
                  area: CastBubbles.wideArea)));
      // Past the one-shot fade in.
      await tester.pump(const Duration(seconds: 2));
      expect(tester.hasRunningAnimations, !quiet);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
