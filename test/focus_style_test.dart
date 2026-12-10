// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

// Settings > Appearance > Look > Focus style: Standard / Quiet (owner,
// 2026-12-08: "less flashy") + the Graphite palette.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/viewer_profile.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/focus_look.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:nox_iptv/widgets/mode_button.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:nox_iptv/widgets/tv_app_bar_button.dart';
import 'package:nox_iptv/widgets/tv_dialog_option.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';
import 'package:nox_iptv/widgets/tv_switch_list_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _luminance(Color c) => c.computeLuminance();

double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

ThemeData _theme(String palette, {required bool quiet, bool refined = false}) {
  final p = AppConstants.cyberpunkPalettes.firstWhere((x) => x.id == palette);
  return RefinedFinish.apply(
      ThemeData(colorScheme: buildPaletteColorScheme(p, Brightness.dark)),
      refined,
      quiet: quiet);
}

/// Every border colour drawn under [of] (Containers, DecoratedBoxes,
/// Material shapes).
List<Color> _borders(WidgetTester tester, Finder of) {
  final out = <Color>[];
  void addBox(Decoration? d) {
    if (d is BoxDecoration && d.border is Border) {
      out.add((d.border! as Border).top.color);
    }
  }

  for (final e
      in find.descendant(of: of, matching: find.byType(Container)).evaluate()) {
    addBox((e.widget as Container).decoration);
  }
  for (final e in find
      .descendant(of: of, matching: find.byType(DecoratedBox))
      .evaluate()) {
    addBox((e.widget as DecoratedBox).decoration);
  }
  for (final e
      in find.descendant(of: of, matching: find.byType(Material)).evaluate()) {
    final shape = (e.widget as Material).shape;
    if (shape is RoundedRectangleBorder && shape.side != BorderSide.none) {
      out.add(shape.side.color);
    }
  }
  return out;
}

Future<void> _pump(WidgetTester tester, ThemeData theme, Widget child) =>
    tester.pumpWidget(MaterialApp(
        theme: theme,
        home:
            Scaffold(body: Center(child: SizedBox(width: 420, child: child)))));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Graphite', () {
    test('is in the registry with a charcoal, hand-built scheme', () {
      final graphite =
          AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'graphite');
      expect(graphite.label, 'Graphite');
      final scheme = buildPaletteColorScheme(graphite, Brightness.dark);
      expect(scheme.surface, const Color(0xFF1D2024));
      expect(scheme.primary, graphite.primary);
      expect(scheme.surfaceTint, Colors.transparent);
      // A muted accent that stays readable on its own surface.
      expect(_contrast(scheme.primary, scheme.surface), greaterThan(4.5));
      final hsl = HSLColor.fromColor(scheme.primary);
      expect(hsl.saturation, lessThan(0.45));
    });

    test('tvThemeFor caches it per palette, finish and focus style', () {
      final graphite =
          AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'graphite');
      expect(
          identical(tvThemeFor(graphite, false), tvThemeFor(graphite, false)),
          isTrue);
      expect(
          identical(tvThemeFor(graphite, false),
              tvThemeFor(graphite, false, quiet: true)),
          isFalse);
    });
  });

  // NOTES.md §10 frame rules (2): the TV home builds its ThemeData again
  // on every build; the finished theme must stay the same object.
  test('a theme built again with Quiet is the same object', () {
    final palette =
        AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'graphite');
    ThemeData built() => RefinedFinish.apply(
        ThemeData(
            colorScheme: buildPaletteColorScheme(palette, Brightness.dark),
            useMaterial3: true),
        true,
        quiet: true);
    expect(identical(built(), built()), isTrue);
  });

  group('Quiet contrast from across the room', () {
    for (final palette in ['dark_gold', 'graphite']) {
      test(palette, () {
        final p =
            AppConstants.cyberpunkPalettes.firstWhere((x) => x.id == palette);
        final surface = buildPaletteColorScheme(p, Brightness.dark).surface;
        final outline = Color.alphaBlend(FocusLook.outline, surface);
        final tinted = Color.alphaBlend(FocusLook.tint, surface);
        // The outline against the page (WCAG non-text: 3:1; measured 6.7 on
        // black, 6.1 on Graphite), and against an idle
        // row's faint 4 % wash.
        expect(_contrast(outline, surface), greaterThan(5.5));
        expect(
            _contrast(
                outline,
                Color.alphaBlend(
                    Colors.white.withValues(alpha: 0.04), surface)),
            greaterThan(5));
        // White text on the focused tint.
        expect(_contrast(FocusLook.text, tinted), greaterThan(10));
        // The tint itself is visible against the page.
        expect(_contrast(tinted, surface), greaterThan(1.3));
      });
    }
  });

  group('the theme', () {
    test('Quiet turns Refined finish off and says so', () {
      final quiet = _theme('dark_gold', quiet: true, refined: true);
      expect(quiet.extension<RefinedFinish>()!.enabled, isFalse);
      expect(quiet.extension<FocusLook>()!.quiet, isTrue);
      final standard = _theme('dark_gold', quiet: false, refined: true);
      expect(standard.extension<RefinedFinish>()!.enabled, isTrue);
      expect(standard.extension<FocusLook>()!.quiet, isFalse);
      // Same inputs, same theme object (NOTES.md §10 frame cost (2)).
      expect(identical(_theme('dark_gold', quiet: true, refined: true), quiet),
          isTrue);
    });

    test('a focused button: tint, white text, off-white outline, no glow', () {
      const focused = {WidgetState.focused};
      final quiet = _theme('dark_gold', quiet: true).filledButtonTheme.style!;
      expect(quiet.backgroundColor!.resolve(focused), FocusLook.tint);
      expect(quiet.foregroundColor!.resolve(focused), FocusLook.text);
      expect(quiet.side!.resolve(focused)!.color, FocusLook.outline);
      expect(quiet.elevation!.resolve(focused), 0);
      final gold = AppConstants.cyberpunkPalettes
          .firstWhere((p) => p.id == 'dark_gold')
          .primary;
      final standard = tvThemeFor(
              AppConstants.cyberpunkPalettes
                  .firstWhere((p) => p.id == 'dark_gold'),
              false)
          .filledButtonTheme
          .style!;
      expect(standard.side!.resolve(focused)!.color, gold);
    });

    testWidgets('zoom, duration and curve', (tester) async {
      late BuildContext quiet, standard;
      await tester.pumpWidget(Column(children: [
        Theme(
            data: _theme('dark_gold', quiet: true),
            child: Builder(builder: (c) {
              quiet = c;
              return const SizedBox();
            })),
        Theme(
            data: _theme('dark_gold', quiet: false),
            child: Builder(builder: (c) {
              standard = c;
              return const SizedBox();
            })),
      ]));
      expect(FocusLook.zoom(quiet, 1.10), FocusLook.maxZoom);
      expect(FocusLook.zoom(quiet, 1.0), 1.0);
      expect(FocusLook.zoom(standard, 1.10), 1.10);
      expect(FocusLook.duration(quiet, const Duration(milliseconds: 250)),
          FocusLook.motion);
      expect(FocusLook.duration(standard, const Duration(milliseconds: 250)),
          const Duration(milliseconds: 250));
      expect(FocusLook.curve(quiet, Curves.easeOutBack), Curves.easeOutCubic);
      expect(FocusLook.curve(standard, Curves.easeOutBack), Curves.easeOutBack);
    });
  });

  for (final quiet in [false, true]) {
    final label = quiet ? 'Quiet' : 'Standard';
    final gold = AppConstants.cyberpunkPalettes
        .firstWhere((p) => p.id == 'dark_gold')
        .primary;

    testWidgets('TvMenuTile focused ($label)', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await _pump(
          tester,
          _theme('dark_gold', quiet: quiet),
          TvMenuTile(
              icon: Icons.tv, title: 'Live TV', focusNode: node, onTap: () {}));
      node.requestFocus();
      await tester.pumpAndSettle();
      final tile = find.byType(TvMenuTile);
      final text = tester.widget<Text>(find.text('Live TV'));
      expect(text.style?.color, quiet ? FocusLook.text : gold);
      final borders = _borders(tester, tile);
      expect(borders, contains(quiet ? FocusLook.outline : gold));
      expect(borders, quiet ? isNot(contains(gold)) : anything);
    });

    testWidgets('TvSwitchListTile and TvAppBarButton focused ($label)',
        (tester) async {
      final row = FocusNode(), button = FocusNode();
      addTearDown(row.dispose);
      addTearDown(button.dispose);
      await _pump(
          tester,
          _theme('dark_gold', quiet: quiet),
          Column(children: [
            TvSwitchListTile(
                focusNode: row,
                title: const Text('Clock'),
                value: true,
                onChanged: (_) {}),
            TvAppBarButton.label(
                focusNode: button, label: 'Save', onTap: () {}),
          ]));
      row.requestFocus();
      await tester.pumpAndSettle();
      expect(_borders(tester, find.byType(TvSwitchListTile)),
          contains(quiet ? FocusLook.outline : gold));
      button.requestFocus();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text('Save')).style?.color,
          quiet ? FocusLook.text : gold);
    });

    testWidgets('TvDialogOption focused ($label)', (tester) async {
      await _pump(
          tester,
          _theme('dark_gold', quiet: quiet),
          TvDialogOption(
              autofocus: true, onPressed: () {}, child: const Text('Remove')));
      await tester.pumpAndSettle();
      final borders = _borders(tester, find.byType(TvDialogOption));
      expect(borders, contains(quiet ? FocusLook.outline : gold));
    });

    testWidgets('ModeButton focused and selected ($label)', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await _pump(
          tester,
          _theme('dark_gold', quiet: quiet),
          Column(children: [
            ModeButton(
                label: 'Timeline',
                selected: false,
                focusNode: node,
                onTap: () {}),
            ModeButton(label: 'List', selected: true, onTap: () {}),
          ]));
      node.requestFocus();
      await tester.pumpAndSettle();
      final focused = _borders(tester, find.byType(ModeButton).first);
      expect(focused, contains(quiet ? FocusLook.outline : gold));
      final selected = _borders(tester, find.byType(ModeButton).last);
      // Quiet: the selected choice's mark is the side bar, not a gold border.
      expect(selected.contains(gold), !quiet);
    });

    testWidgets('PosterCard focused ($label)', (tester) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      await _pump(
          tester,
          _theme('dark_gold', quiet: quiet),
          PosterCard(
              title: 'War',
              imageUrl: null,
              focusNode: node,
              onTap: () {},
              onFocusGained: () {}));
      node.requestFocus();
      await tester.pumpAndSettle();
      final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
      expect(scale.scale, quiet ? FocusLook.maxZoom : 1.10);
      final borders = _borders(tester, find.byType(PosterCard));
      expect(borders, contains(quiet ? FocusLook.outline : gold));
      if (quiet) {
        final shadows = [
          for (final e in find
              .descendant(
                  of: find.byType(PosterCard), matching: find.byType(Container))
              .evaluate())
            if ((e.widget as Container).decoration
                case BoxDecoration(:final boxShadow?))
              ...boxShadow
        ];
        expect(shadows, [FocusLook.shadow]);
      }
    });
  }

  group('per profile', () {
    test('Quiet stays on the profile that chose it', () async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyViewerProfiles: jsonEncode([
          ViewerProfile.main().toJson(),
          ViewerProfile(
                  id: 'wife',
                  name: 'wife',
                  colorIndex: 1,
                  isRestricted: false,
                  createdAt: DateTime(2026))
              .toJson(),
        ]),
      });
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      expect(prefs.quietFocus, isFalse);

      await storage.setActiveViewerId('wife');
      prefs.reloadPaletteForViewer();
      prefs.setQuietFocus(true);
      expect(prefs.quietFocus, isTrue);

      await storage.setActiveViewerId(AppConstants.mainViewerId);
      prefs.reloadPaletteForViewer();
      expect(prefs.quietFocus, isFalse);

      await storage.setActiveViewerId('wife');
      prefs.reloadPaletteForViewer();
      expect(prefs.quietFocus, isTrue);

      // A fresh start reads it back.
      final again = AppPreferences(storage);
      await again.init();
      expect(again.quietFocus, isTrue);
      prefs.dispose();
      again.dispose();
    });
  });
}
