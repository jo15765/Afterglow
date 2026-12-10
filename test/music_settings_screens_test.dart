
// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/music/music_settings_screen.dart';
import 'package:nox_iptv/screens/music/spotify_import_screen.dart';

/// V-Musik settings and Import from Spotify draw on a phone and a TV-sized
/// screen without layout errors (owner, 2026-12-05: "these settings should
/// all be within V musik").
void main() {
  Future<void> show(WidgetTester tester, Widget page, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pump(const Duration(milliseconds: 50));
  }

  for (final size in const [Size(390, 844), Size(1920, 1080)]) {
    testWidgets('V-Musik settings at ${size.width.toInt()}', (tester) async {
      await show(tester, const MusicSettingsScreen(), size);
      expect(find.text('V-Musik settings'), findsOneWidget);
      expect(find.text('Import from Spotify'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Import from Spotify at ${size.width.toInt()}', (tester) async {
      await show(tester, const SpotifyImportScreen(), size);
      expect(find.text('Your whole Spotify library'), findsOneWidget);
      expect(find.text('One playlist or album'), findsOneWidget);
      expect(find.text('Through your YouTube Music account'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the whole library at ${size.width.toInt()}', (tester) async {
      await show(tester, const SpotifyLibraryImportScreen(), size);
      expect(find.text('1. Ask Spotify for your data'), findsOneWidget);
      expect(find.text('2. Bring the file here'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the transfer guide at ${size.width.toInt()}', (tester) async {
      await show(tester, const SpotifyTransferGuideScreen(), size);
      expect(find.text('1. Copy Spotify to YouTube Music'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
