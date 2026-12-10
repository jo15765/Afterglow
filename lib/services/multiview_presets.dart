// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import '../models/channel.dart';
import 'storage_service.dart';

/// Multiview presets (owner, 2026-11-28: "save preset for multiview on all
/// platform, up to 5 presets"): a saved set of screens (their channels, the
/// layout and the screen with the sound) that Multiview's Presets menu opens
/// again in one step. Shared by Android's Multiview and the computers' /
/// iPhone's / Apple TV's (`MultiviewScreen`, `DesktopMultiviewScreen`).
///
/// Saved per viewer (`StorageService.getMultiviewPresets`), so each profile
/// has its own; they go with Transfer, backups and sync (channel ids are
/// remapped like favourites: `SyncIds._json`).
class MultiviewPresetScreen {
  const MultiviewPresetScreen({required this.id, required this.name});

  /// The channel's composite id (`playlistId::rawId`).
  final String id;

  /// Its name when saved: found by name when the id is gone (a playlist
  /// added again, an event channel renumbered).
  final String name;

  Map<String, Object?> toJson() => {'id': id, 'name': name};

  static MultiviewPresetScreen? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final name = json['name'];
    return MultiviewPresetScreen(id: id, name: name is String ? name : '');
  }
}

class MultiviewPreset {
  const MultiviewPreset({
    required this.id,
    required this.name,
    required this.main,
    required this.screens,
    this.audio = 0,
    this.pip = false,
    this.nine = false,
  });

  /// Stable, for Rename / Replace / Delete.
  final String id;
  final String name;

  /// The 1 + 3 layout (one big screen, three small); else equal screens.
  final bool main;

  /// Picture in picture: screen 1 full, the others small over it. Kept in
  /// places like [main] (screen 1 = the big one).
  final bool pip;

  /// The 9 screens (3x3) layout: equal screens, up to 9 ([screens] has no
  /// gaps, like equal screens). Older apps leave it out and open the first
  /// 4 as equal screens.
  final bool nine;

  /// In screen order. Equal screens: the playing ones, no gaps. 1 + 3: the
  /// four places, null = an empty place.
  final List<MultiviewPresetScreen?> screens;

  /// The screen with the sound (an index into [screens]).
  final int audio;

  int get count => screens.whereType<MultiviewPresetScreen>().length;

  MultiviewPreset copyWith({String? name}) => MultiviewPreset(
      id: id,
      name: name ?? this.name,
      main: main,
      pip: pip,
      nine: nine,
      screens: screens,
      audio: audio);

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'main': main,
        // Older apps leave it out: equal screens there.
        if (pip) 'pip': true,
        if (nine) 'nine': true,
        'audio': audio,
        'screens': [for (final s in screens) s?.toJson()],
      };

  static MultiviewPreset? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final rawScreens = json['screens'];
    if (id is! String || rawScreens is! List) return null;
    final nine = json['nine'] == true;
    final screens = [
      for (final s in rawScreens
          .take(nine ? MultiviewPresets.nineScreens : MultiviewPresets.screens))
        MultiviewPresetScreen.fromJson(s),
    ];
    if (screens.every((s) => s == null)) return null;
    final name = json['name'];
    final audio = json['audio'];
    return MultiviewPreset(
      id: id,
      name: name is String && name.trim().isNotEmpty
          ? name
          : MultiviewPresets.autoName([for (final s in screens) s?.name]),
      main: json['main'] == true,
      pip: json['pip'] == true && !nine,
      nine: nine,
      screens: screens,
      audio: audio is int && audio >= 0 && audio < screens.length ? audio : 0,
    );
  }
}

/// What a preset gives back when it opens: the channels found, in place
/// (null = an empty place, or a channel that wasn't found), and how many
/// of its channels weren't found.
typedef MultiviewPresetChannels = ({List<Channel?> channels, int missing});

class MultiviewPresets {
  MultiviewPresets._();

  /// How many presets a viewer keeps (owner: "up to 5").
  static const max = 5;

  /// Screens in a preset (Multiview's own limit).
  static const screens = 4;

  /// Screens in a 9 screens preset ([MultiviewPreset.nine]).
  static const nineScreens = 9;

  static List<MultiviewPreset> read(StorageService storage) =>
      decode(storage.getMultiviewPresets());

  static Future<void> write(
          StorageService storage, List<MultiviewPreset> presets) =>
      storage.setMultiviewPresets(encode(presets));

  static List<MultiviewPreset> decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final data = jsonDecode(raw);
      final list = data is Map ? data['presets'] : null;
      if (list is! List) return const [];
      return [
        for (final p in list)
          if (MultiviewPreset.fromJson(p) case final preset?) preset,
      ].take(max).toList();
    } catch (_) {
      return const [];
    }
  }

  /// An object (not a bare list): sync's value rewriter maps channel ids
  /// inside JSON objects (`SyncIds._json`).
  static String encode(List<MultiviewPreset> presets) => jsonEncode({
        'presets': [for (final p in presets.take(max)) p.toJson()],
      });

  /// "ESPN 4K · TSN 1 · Sky Sports F1": the channels' names, cut short.
  static String autoName(List<String?> names) {
    final parts = [
      for (final n in names)
        if (n != null && n.trim().isNotEmpty) n.trim(),
    ];
    if (parts.isEmpty) return 'Multiview';
    final name = parts.join(' · ');
    return name.length <= 60 ? name : '${name.substring(0, 59).trimRight()}…';
  }

  /// A preset of the screens on show. Equal screens drop the empty ones
  /// (the screens close up like Remove screen does); 1 + 3 and picture in
  /// picture ([pip]) keep the places. Only live channels are kept (a recording or a movie on a
  /// screen can't come back from a channel list). Null when nothing live
  /// plays.
  static MultiviewPreset? fromScreens({
    required List<Channel?> channels,
    required bool main,
    required int audio,
    bool pip = false,
    bool nine = false,
    String? id,
    String? name,
  }) {
    if (nine) {
      main = false;
      pip = false;
    }
    final kept = [
      for (final c in channels.take(nine ? nineScreens : screens))
        c != null && c.isLive ? c : null,
    ];
    if (kept.every((c) => c == null)) return null;
    final List<Channel?> placed;
    var sound = audio;
    if (main || pip) {
      placed = [...kept, for (var i = kept.length; i < screens; i++) null];
      if (sound < 0 || sound >= placed.length || placed[sound] == null) {
        sound = placed.indexWhere((c) => c != null);
      }
    } else {
      final soundChannel =
          audio >= 0 && audio < kept.length ? kept[audio] : null;
      placed = kept.whereType<Channel>().toList();
      sound = soundChannel == null ? 0 : placed.indexOf(soundChannel);
      if (sound < 0) sound = 0;
    }
    return MultiviewPreset(
      id: id ?? newId(),
      name: name ?? autoName([for (final c in placed) c?.name]),
      main: main && !pip,
      pip: pip,
      nine: nine,
      screens: [
        for (final c in placed)
          c == null ? null : MultiviewPresetScreen(id: c.id, name: c.name),
      ],
      audio: sound,
    );
  }

  static String newId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  /// The preset's channels among [live] (the channels Multiview's picker
  /// lists): by id, else by the saved name (case and spacing aside).
  static MultiviewPresetChannels resolve(
      MultiviewPreset preset, List<Channel> live) {
    final wanted = preset.screens.whereType<MultiviewPresetScreen>();
    final ids = {for (final s in wanted) s.id};
    final byId = <String, Channel>{};
    for (final c in live) {
      if (ids.contains(c.id)) byId.putIfAbsent(c.id, () => c);
    }
    Map<String, Channel>? byName;
    var missing = 0;
    final channels = <Channel?>[];
    for (final s in preset.screens) {
      if (s == null) {
        channels.add(null);
        continue;
      }
      var found = byId[s.id];
      if (found == null && s.name.trim().isNotEmpty) {
        byName ??= {
          for (final c in live.reversed) _nameKey(c.name): c,
        };
        found = byName[_nameKey(s.name)];
      }
      if (found == null) missing++;
      channels.add(found);
    }
    return (channels: channels, missing: missing);
  }

  static String _nameKey(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Saves [preset]: in place when its id is there, else added (at most
  /// [max]; the caller asks which one to replace first).
  static List<MultiviewPreset> put(
      List<MultiviewPreset> presets, MultiviewPreset preset) {
    final at = presets.indexWhere((p) => p.id == preset.id);
    if (at >= 0) {
      return [...presets]..[at] = preset;
    }
    return [...presets, preset].take(max).toList();
  }

  static List<MultiviewPreset> remove(
          List<MultiviewPreset> presets, String id) =>
      [
        for (final p in presets)
          if (p.id != id) p
      ];
}
