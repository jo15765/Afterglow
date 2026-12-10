// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../widgets/phone_pill_bar.dart' show PhonePillShell, PillGlass;
import '../persistent_image_cache.dart';
import '../storage_service.dart';
import 'music_player.dart';

/// Now playing's background.
enum MusicBackdrop {
  /// The cover's colours, blurred, under a dark shade (the first look).
  cover,

  /// The same, lighter.
  bright,

  /// Plain black.
  black,
}

/// V-Musik's look (owner, 2026-12-05, after a music app's Glass page): the
/// glass of the phone's mini player and tab bar, and Now playing's
/// background. Per profile, synced like the app's other look settings
/// (StorageService `getMusicLook`).
class MusicLook extends ChangeNotifier {
  MusicLook({StorageService? Function()? storage})
      : _storage = storage ?? (() => storageHook ?? MusicPlayer.storageHook);

  static MusicLook instance = MusicLook();

  /// Tests; the app uses V-Musik's player's storage ([MusicPlayer.storageHook]).
  static StorageService? storageHook;

  final StorageService? Function() _storage;

  /// The profile whose look is loaded (another profile = read again).
  String? _loadedFor;

  bool _frost = true;
  double _blur = PhonePillShell.frostSigma;
  double _colour = 1;
  Color? _tint;
  bool _edgeLight = true;
  MusicBackdrop _backdrop = MusicBackdrop.cover;

  static const minBlur = 4.0;
  static const maxBlur = 40.0;

  /// Below this the bar's labels get hard to read over a bright page.
  static const minColour = 0.2;

  /// The tints offered (owner's screenshot: a row of colour dots).
  static const tints = <Color>[
    Color(0xFF4FC3F7),
    Color(0xFFEF5350),
    Color(0xFFFFA726),
    Color(0xFFFFEE58),
    Color(0xFF66BB6A),
    Color(0xFF4DD0E1),
    Color(0xFF5C6BC0),
    Color(0xFF7E57C2),
    Color(0xFFEC407A),
  ];

  bool get frost => _read(() => _frost);
  double get blur => _read(() => _blur);
  double get colour => _read(() => _colour);
  Color? get tint => _read(() => _tint);
  bool get edgeLight => _read(() => _edgeLight);
  MusicBackdrop get backdrop => _read(() => _backdrop);

  /// The glass V-Musik's phone bars use.
  PillGlass get glass => PillGlass(
      frost: frost,
      blur: blur,
      colour: colour,
      tint: tint,
      edgeLight: edgeLight);

  /// Back to how V-Musik first looked.
  bool get isDefault =>
      glass == const PillGlass() && backdrop == MusicBackdrop.cover;

  T _read<T>(T Function() value) {
    _loadIfNeeded();
    return value();
  }

  void _loadIfNeeded() {
    final storage = _storage();
    if (storage == null) return;
    final viewer = storage.getActiveViewerId();
    if (_loadedFor == viewer) return;
    _loadedFor = viewer;
    _frost = true;
    _blur = PhonePillShell.frostSigma;
    _colour = 1;
    _tint = null;
    _edgeLight = true;
    _backdrop = MusicBackdrop.cover;
    final raw = storage.getMusicLook();
    if (raw == null || raw.isEmpty) return;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return;
      if (json['frost'] is bool) _frost = json['frost'] as bool;
      if (json['blur'] is num) {
        _blur = (json['blur'] as num).toDouble().clamp(minBlur, maxBlur);
      }
      if (json['colour'] is num) {
        _colour = (json['colour'] as num).toDouble().clamp(minColour, 1.0);
      }
      if (json['tint'] is int) _tint = Color(json['tint'] as int);
      if (json['edge'] is bool) _edgeLight = json['edge'] as bool;
      final backdrop = MusicBackdrop.values
          .where((b) => b.name == json['backdrop'])
          .firstOrNull;
      if (backdrop != null) _backdrop = backdrop;
    } catch (_) {
      // A broken value: the first look.
    }
  }

  void _changed() {
    notifyListeners();
    final storage = _storage();
    if (storage == null) return;
    unawaited(storage.setMusicLook(jsonEncode({
      'frost': _frost,
      'blur': _blur,
      'colour': _colour,
      if (_tint case final tint?) 'tint': tint.toARGB32(),
      'edge': _edgeLight,
      'backdrop': _backdrop.name,
    })));
  }

  void setFrost(bool on) {
    _loadIfNeeded();
    _frost = on;
    _changed();
  }

  void setBlur(double value) {
    _loadIfNeeded();
    _blur = value.clamp(minBlur, maxBlur);
    _changed();
  }

  void setColour(double value) {
    _loadIfNeeded();
    _colour = value.clamp(minColour, 1.0);
    _changed();
  }

  void setTint(Color? value) {
    _loadIfNeeded();
    _tint = value;
    _changed();
  }

  void setEdgeLight(bool on) {
    _loadIfNeeded();
    _edgeLight = on;
    _changed();
  }

  void setBackdrop(MusicBackdrop value) {
    _loadIfNeeded();
    _backdrop = value;
    _changed();
  }

  /// Every look setting back to the first look.
  void reset() {
    _loadIfNeeded();
    _frost = true;
    _blur = PhonePillShell.frostSigma;
    _colour = 1;
    _tint = null;
    _edgeLight = true;
    _backdrop = MusicBackdrop.cover;
    _changed();
  }
}

/// V-Musik's covers: their own cache next to the posters' (they shared the
/// posters' 1500 files and pushed each other out), which V-Musik settings >
/// Storage can measure and clear.
class MusicCovers {
  MusicCovers._();

  static const key = 'vmusik_covers';

  static final CacheManager cache = persistentCacheManager(key,
      maxFiles: 2000, stale: const Duration(days: 60));

  /// What the covers take on this device, in bytes.
  static Future<int> bytes() => persistentCacheBytes(key);

  static Future<void> clear() => cache.emptyCache();
}
