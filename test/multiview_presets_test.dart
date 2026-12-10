// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/multiview_presets.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/sync_merge.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/multiview_presets_menu.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Channel live(String playlist, String raw, String name) => Channel(
    id: '$playlist::$raw',
    rawId: raw,
    playlistId: playlist,
    name: name,
    group: 'Sports',
    url: 'https://example.invalid/$raw.ts');

final espn = live('p1', 'live_1', 'ESPN 4K');
final tsn = live('p1', 'live_2', 'TSN 1');
final sky = live('p2', 'live_3', 'Sky Sports F1');
final movie = Channel(
    id: 'p1::xt_vod_9',
    rawId: 'xt_vod_9',
    playlistId: 'p1',
    name: 'A movie',
    group: 'Movies',
    url: 'https://example.invalid/9.mkv',
    onDemand: true);

void main() {
  group('MultiviewPresets', () {
    test('equal screens close up the gaps and keep the sound on its channel',
        () {
      final p = MultiviewPresets.fromScreens(
          channels: [espn, null, sky, tsn], main: false, audio: 2)!;
      expect(p.main, isFalse);
      expect(p.screens.map((s) => s!.id), [espn.id, sky.id, tsn.id]);
      expect(p.audio, 1, reason: 'Sky moved from place 3 to place 2');
      expect(p.name, 'ESPN 4K · Sky Sports F1 · TSN 1');
      expect(p.count, 3);
    });

    test('1 + 3 keeps the four places, empty ones too', () {
      final p = MultiviewPresets.fromScreens(
          channels: [espn, null, tsn, null], main: true, audio: 0)!;
      expect(p.screens.length, 4);
      expect(p.screens[1], isNull);
      expect(p.screens[2]!.id, tsn.id);
      expect(p.audio, 0);
      // The sound on an empty place moves to the first channel.
      expect(
          MultiviewPresets.fromScreens(
                  channels: [null, espn, null, null], main: true, audio: 0)!
              .audio,
          1);
    });

    test('picture in picture keeps the places; older presets stay as saved',
        () {
      final p = MultiviewPresets.fromScreens(
          channels: [espn, null, tsn, null], main: true, pip: true, audio: 2)!;
      expect(p.pip, isTrue);
      expect(p.main, isFalse, reason: 'one layout: picture in picture');
      expect(p.screens.length, 4);
      expect(p.screens[1], isNull);
      expect(p.screens[2]!.id, tsn.id);
      expect(p.audio, 2);
      final back = MultiviewPresets.decode(MultiviewPresets.encode([p])).single;
      expect(back.pip, isTrue);
      expect(back.screens[2]!.id, tsn.id);
      expect(back.copyWith(name: 'Mine').pip, isTrue);
      // Saved by an app before picture in picture: no 'pip' = as saved.
      final old =
          MultiviewPresets.fromScreens(channels: [espn], main: true, audio: 0)!;
      expect(old.toJson().containsKey('pip'), isFalse);
      final oldBack =
          MultiviewPresets.decode(MultiviewPresets.encode([old])).single;
      expect(oldBack.pip, isFalse);
      expect(oldBack.main, isTrue);
    });

    test('9 screens keeps up to 9 channels; older apps open the first 4', () {
      final nine = [
        for (var i = 0; i < 10; i++) live('p1', 'live_n$i', 'Channel $i'),
      ];
      final p = MultiviewPresets.fromScreens(
          channels: [nine[0], null, ...nine.sublist(1, 10)],
          main: true,
          pip: true,
          nine: true,
          audio: 7)!;
      expect(p.nine, isTrue);
      expect(p.main, isFalse);
      expect(p.pip, isFalse);
      // Equal screens' rule: the gap closes up, at most 9 places read.
      expect(p.screens, hasLength(8));
      expect(p.screens.first!.id, nine[0].id);
      expect(p.screens.last!.id, nine[7].id);
      expect(p.audio, 6, reason: 'its channel moved up one place');
      final back = MultiviewPresets.decode(MultiviewPresets.encode([p])).single;
      expect(back.nine, isTrue);
      expect(back.screens, hasLength(8));
      expect(back.copyWith(name: 'Mine').nine, isTrue);
      // An app before 9 screens: no 'nine' = the first 4 as equal screens.
      final json = p.toJson()..remove('nine');
      final old = MultiviewPreset.fromJson(json)!;
      expect(old.nine, isFalse);
      expect(old.screens, hasLength(MultiviewPresets.screens));
      expect(old.audio, 0, reason: 'its sound place was past the 4');
      // Other layouts never write it.
      expect(
          MultiviewPresets.fromScreens(channels: [espn], main: false, audio: 0)!
              .toJson()
              .containsKey('nine'),
          isFalse);
    });

    test('only live channels are saved; nothing live = no preset', () {
      final p = MultiviewPresets.fromScreens(
          channels: [movie, espn], main: false, audio: 0)!;
      expect(p.screens.map((s) => s!.id), [espn.id]);
      expect(
          MultiviewPresets.fromScreens(
              channels: [movie, null], main: false, audio: 0),
          isNull);
    });

    test('encode / decode keep everything; at most 5; bad data = none', () {
      final presets = [
        for (var i = 0; i < 7; i++)
          MultiviewPresets.fromScreens(
              id: 'id$i', channels: [espn, tsn], main: i.isEven, audio: 1)!,
      ];
      final back = MultiviewPresets.decode(MultiviewPresets.encode(presets));
      expect(back.length, MultiviewPresets.max);
      expect(back.first.id, 'id0');
      expect(back.first.main, isTrue);
      expect(back.first.audio, 1);
      expect(back.first.screens.first!.name, 'ESPN 4K');
      expect(MultiviewPresets.decode('not json'), isEmpty);
      expect(MultiviewPresets.decode('[1,2]'), isEmpty);
      expect(MultiviewPresets.decode(null), isEmpty);
    });

    test('resolve finds by id, else by name, and counts the missing', () {
      final p = MultiviewPreset(id: 'x', name: 'Games', main: true, screens: [
        MultiviewPresetScreen(id: espn.id, name: espn.name),
        // The playlist was added again: new id, same name.
        const MultiviewPresetScreen(id: 'old::live_3', name: 'sky  sports F1'),
        null,
        const MultiviewPresetScreen(id: 'gone::1', name: 'Gone'),
      ]);
      final r = MultiviewPresets.resolve(p, [tsn, sky, espn]);
      expect(r.channels, [espn, sky, null, null]);
      expect(r.missing, 1);
    });

    test('put replaces in place or adds; remove drops by id', () {
      final a = MultiviewPresets.fromScreens(
          id: 'a', channels: [espn], main: false, audio: 0)!;
      final b = MultiviewPresets.fromScreens(
          id: 'b', channels: [tsn], main: false, audio: 0)!;
      var list = MultiviewPresets.put([a], b);
      expect(list.map((p) => p.id), ['a', 'b']);
      list = MultiviewPresets.put(list, a.copyWith(name: 'Mine'));
      expect(list.map((p) => p.name), ['Mine', 'TSN 1']);
      expect(MultiviewPresets.remove(list, 'a').map((p) => p.id), ['b']);
    });

    test('per viewer in storage', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final p = MultiviewPresets.fromScreens(
          channels: [espn], main: false, audio: 0)!;
      await MultiviewPresets.write(storage, [p]);
      expect(MultiviewPresets.read(storage).single.id, p.id);
      await storage.setActiveViewerId('kids');
      expect(MultiviewPresets.read(storage), isEmpty);
    });
  });

  test('sync maps the playlist ids inside presets', () {
    Map<String, Object?> tagged(String value) => {'t': 's', 'v': value};
    Map<String, Object?> playlist(String id) => {
          'id': id,
          'name': 'Home',
          'mode': 'xtream',
          'xtreamServer': 'https://example.invalid',
          'xtreamUsername': 'Viewer',
          'xtreamPassword': 'fixture-only',
        };
    const preset =
        MultiviewPreset(id: 'x', name: 'Games', main: false, screens: [
      MultiviewPresetScreen(id: 'local::live_1', name: 'ESPN 4K'),
    ]);
    final local = {
      AppConstants.keyPlaylists: tagged(jsonEncode([playlist('local')])),
      AppConstants.keyMultiviewPresets:
          tagged(MultiviewPresets.encode([preset])),
    };
    final remote = {
      AppConstants.keyPlaylists: tagged(jsonEncode([playlist('remote')])),
    };
    final result = matchSyncPlaylists(local, remote);
    final value =
        (result[AppConstants.keyMultiviewPresets] as Map)['v'] as String;
    final back = MultiviewPresets.decode(value).single;
    expect(back.screens.single!.id, 'remote::live_1');
    expect(back.name, 'Games');
  });

  group('Presets menu', () {
    late StorageService storage;

    /// Pumps a page, then opens the menu: the outer future is the page,
    /// the record's future is the menu's answer.
    Future<({Future<MultiviewPreset?> answer})> openMenu(WidgetTester tester,
        {MultiviewScreensNow? now}) async {
      late BuildContext ctx;
      await tester.pumpWidget(Provider<StorageService>.value(
        value: storage,
        child: MaterialApp(
          home: Scaffold(body: Builder(builder: (context) {
            ctx = context;
            return const SizedBox();
          })),
        ),
      ));
      return (answer: showMultiviewPresets(ctx, now: now));
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
    });

    testWidgets('Save these screens, then OK on the preset opens it',
        (tester) async {
      final now =
          (channels: <Channel?>[espn, tsn], main: false, audio: 1, pip: false);
      final saving = (await openMenu(tester, now: now)).answer;
      await tester.pumpAndSettle();
      expect(find.text('Multiview presets'), findsOneWidget);
      // No presets yet: Save is focused first.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(await saving, isNull);
      final saved = MultiviewPresets.read(storage).single;
      expect(saved.name, 'ESPN 4K · TSN 1');
      expect(saved.audio, 1);

      final opening = (await openMenu(tester)).answer;
      await tester.pumpAndSettle();
      expect(find.text('ESPN 4K · TSN 1'), findsOneWidget);
      expect(find.text('2 screens'), findsOneWidget);
      // Nothing playing: no Save row.
      expect(find.text('Save these screens as a preset'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect((await opening)?.id, saved.id);
    });

    testWidgets('a picture in picture preset says so', (tester) async {
      await MultiviewPresets.write(storage, [
        MultiviewPresets.fromScreens(
            channels: [espn, tsn], main: false, pip: true, audio: 0)!,
      ]);
      final menu = (await openMenu(tester)).answer;
      await tester.pumpAndSettle();
      expect(find.text('Picture-in-picture'), findsOneWidget);
      expect(find.byIcon(Icons.picture_in_picture_alt), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await menu, isNull);
    });

    testWidgets('hold OK on a preset > Delete', (tester) async {
      await MultiviewPresets.write(storage, [
        MultiviewPresets.fromScreens(channels: [espn], main: false, audio: 0)!,
      ]);
      final menu = (await openMenu(tester)).answer;
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Rename…'), findsOneWidget);
      // Nothing playing: no Replace.
      expect(find.text('Replace with these screens'), findsNothing);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(MultiviewPresets.read(storage), isEmpty);
      // Back on the presets menu, now empty.
      expect(find.textContaining('No presets yet'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await menu, isNull);
    });

    testWidgets('six presets: Save asks which one to replace', (tester) async {
      await MultiviewPresets.write(storage, [
        for (var i = 0; i < 5; i++)
          MultiviewPresets.fromScreens(
              id: 'p$i',
              name: 'Preset $i',
              channels: [espn],
              main: false,
              audio: 0)!,
      ]);
      final menu = (await openMenu(tester, now: (
        channels: <Channel?>[sky],
        main: false,
        audio: 0,
        pip: false
      )))
          .answer;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save these screens as a preset'));
      await tester.pumpAndSettle();
      expect(find.text('Replace which preset?'), findsOneWidget);
      await tester.tap(find.text('Preset 3'));
      await tester.pumpAndSettle();
      expect(await menu, isNull);
      final list = MultiviewPresets.read(storage);
      expect(list.length, 5);
      expect(list[3].id, 'p3');
      expect(list[3].name, 'Sky Sports F1');
      expect(list[3].screens.single!.id, sky.id);
    });
  });
}
