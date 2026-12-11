// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import '../models/channel.dart';
import 'storage_service.dart';

class MultiviewPresetScreen {
  const MultiviewPresetScreen({required this.id, required this.name});

  final String id;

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

  final String id;
  final String name;

  final bool main;

  final bool pip;

  final bool nine;

  final List<MultiviewPresetScreen?> screens;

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

typedef MultiviewPresetChannels = ({List<Channel?> channels, int missing});

class MultiviewPresets {
  MultiviewPresets._();

  static const max = 5;

  static const screens = 4;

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

  static String encode(List<MultiviewPreset> presets) => jsonEncode({
        'presets': [for (final p in presets.take(max)) p.toJson()],
      });

  static String autoName(List<String?> names) {
    final parts = [
      for (final n in names)
        if (n != null && n.trim().isNotEmpty) n.trim(),
    ];
    if (parts.isEmpty) return 'Multiview';
    final name = parts.join(' · ');
    return name.length <= 60 ? name : '${name.substring(0, 59).trimRight()}…';
  }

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
