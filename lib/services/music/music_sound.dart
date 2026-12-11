// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import '../device_memory_service.dart' show DeviceTypeService;
import '../storage_service.dart';
import 'music_player.dart';

const musicEqBands = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

String musicEqBandLabel(int hz) => hz >= 1000 ? '${hz ~/ 1000}k' : '$hz';

String musicDbLabel(double db, {bool unit = true}) {
  final r = (db * 2).round() / 2;
  final text = r == r.roundToDouble()
      ? r.abs().toStringAsFixed(0)
      : r.abs().toStringAsFixed(1);
  final sign = r > 0 ? '+' : (r < 0 ? '−' : '');
  return unit ? '$sign$text dB' : '$sign$text';
}

@immutable
class MusicEqPreset {
  const MusicEqPreset({
    required this.id,
    required this.name,
    required this.bands,
    this.builtIn = false,
  });

  final String id;

  final String name;

  final List<double> bands;
  final bool builtIn;

  String get label => builtIn ? tr(name) : name;

  bool matches(List<double> other) {
    if (other.length != bands.length) return false;
    for (var i = 0; i < bands.length; i++) {
      if ((bands[i] - other[i]).abs() > 0.26) return false;
    }
    return true;
  }

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'bands': bands};

  static MusicEqPreset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], name = raw['name'];
    if (id is! String || name is! String || name.trim().isEmpty) return null;
    return MusicEqPreset(
        id: id, name: name, bands: MusicSound.cleanBands(raw['bands']));
  }

  static const builtIns = <MusicEqPreset>[
    MusicEqPreset(
        id: 'flat',
        name: 'Flat',
        bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        builtIn: true),
    MusicEqPreset(
        id: 'bass_boost',
        name: 'Bass boost',
        bands: [5.5, 4.5, 3.5, 2.5, 1, 0, 0, 0, 0, 0],
        builtIn: true),
    MusicEqPreset(
        id: 'bass_reducer',
        name: 'Bass reducer',
        bands: [-5.5, -4.5, -3.5, -2.5, -1, 0, 0, 0, 0, 0],
        builtIn: true),
    MusicEqPreset(
        id: 'treble_boost',
        name: 'Treble boost',
        bands: [0, 0, 0, 0, 0, 1, 2.5, 3.5, 4.5, 5.5],
        builtIn: true),
    MusicEqPreset(
        id: 'treble_reducer',
        name: 'Treble reducer',
        bands: [0, 0, 0, 0, 0, -1, -2.5, -3.5, -4.5, -5.5],
        builtIn: true),
    MusicEqPreset(
        id: 'vocal',
        name: 'Vocal',
        bands: [-1.5, -3, -3, 1.5, 3.5, 3.5, 3, 1.5, 0, -1.5],
        builtIn: true),
    MusicEqPreset(
        id: 'spoken_word',
        name: 'Spoken word',
        bands: [-3.5, -0.5, 0, 0.5, 3.5, 4.5, 5, 4.5, 2.5, 0],
        builtIn: true),
    MusicEqPreset(
        id: 'loudness',
        name: 'Loudness',
        bands: [6, 5, 3.5, 1.5, 0, -0.5, 0, 1.5, 3.5, 4.5],
        builtIn: true),
    MusicEqPreset(
        id: 'rock',
        name: 'Rock',
        bands: [5, 4, 3, 1.5, -0.5, -1, 0.5, 2.5, 3.5, 4.5],
        builtIn: true),
    MusicEqPreset(
        id: 'pop',
        name: 'Pop',
        bands: [-1.5, -1, 0, 2, 4, 4, 2, 0, -1, -1.5],
        builtIn: true),
    MusicEqPreset(
        id: 'hip_hop',
        name: 'Hip-hop',
        bands: [5, 4.5, 1.5, 3, -1, -1, 1.5, -0.5, 2, 3],
        builtIn: true),
    MusicEqPreset(
        id: 'electronic',
        name: 'Electronic',
        bands: [4.5, 4, 1, 0, -2, 2, 1, 1.5, 4, 5],
        builtIn: true),
    MusicEqPreset(
        id: 'classical',
        name: 'Classical',
        bands: [5, 4, 3, 2.5, -1.5, -1.5, 0, 2, 3, 4],
        builtIn: true),
    MusicEqPreset(
        id: 'jazz',
        name: 'Jazz',
        bands: [4, 3, 1.5, 2, -1.5, -1.5, 0, 1.5, 3, 4],
        builtIn: true),
    MusicEqPreset(
        id: 'acoustic',
        name: 'Acoustic',
        bands: [5, 5, 4, 1, 2, 2, 3.5, 4, 3.5, 2],
        builtIn: true),
  ];
}

@immutable
class MusicOutput {
  const MusicOutput({
    required this.id,
    required this.kind,
    this.name = '',
    this.inUse = false,
  });

  final String id;

  final String kind;

  final String name;

  final bool inUse;

  static bool get _phone {
    if (DeviceTypeService.television) return false;
    final views = PlatformDispatcher.instance.views;
    if (views.isEmpty) return true;
    final view = views.first;
    final size = view.physicalSize / view.devicePixelRatio;
    return size.shortestSide < 600;
  }

  String get label => switch (kind) {
        'speaker' => _phone ? tr('Phone speaker') : tr('Built-in speaker'),
        'wired' => tr('Wired headphones'),
        'bluetooth' => name.isNotEmpty ? name : tr('Bluetooth'),
        'hearing' => name.isNotEmpty ? name : tr('Hearing aid'),
        'usb' => name.isNotEmpty ? name : tr('USB audio'),
        'hdmi' => tr('HDMI'),
        'hdmi_arc' => tr('HDMI ARC (soundbar or receiver)'),
        'digital' => tr('Optical / digital out'),
        'line' => tr('Line out'),
        'dock' => tr('Dock'),
        _ => name.isNotEmpty ? name : id,
      };

  String? get detail {
    final own = name.trim();
    return switch (kind) {
      'bluetooth' => own.isEmpty ? null : tr('Bluetooth'),
      'hearing' => own.isEmpty ? null : tr('Hearing aid'),
      'usb' => own.isEmpty ? null : tr('USB audio'),

      'hdmi' || 'hdmi_arc' => own.isEmpty ? null : own,
      _ => null,
    };
  }

  static MusicOutput? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], kind = raw['kind'];
    if (id is! String || id.isEmpty || kind is! String) return null;
    return MusicOutput(
        id: id,
        kind: kind,
        name: raw['name'] is String ? raw['name'] as String : '',
        inUse: raw['inUse'] == true);
  }

  static List<MusicOutput> listFrom(Object? raw) => [
        for (final o in raw is List ? raw : const [])
          if (fromMap(o) case final output?) output,
      ];
}

enum MusicQuality {

  high,

  saver,
}

abstract interface class MusicSoundTarget {

  Future<void> setEqualizer(
      {required bool on, required List<double> bands, required double preamp});

  Future<void> setOutput(String? id);

  Future<List<MusicOutput>?> outputs();

  Future<void> watchOutputs(bool on);

  Stream<List<MusicOutput>> get outputsChanged;
}

class MusicSound extends ChangeNotifier {
  MusicSound({
    StorageService? Function()? storage,
    MusicSoundTarget? Function()? target,
    bool Function()? supported,
    Duration saveDelay = const Duration(milliseconds: 400),
    DateTime Function()? now,
  })  : _storage = storage ?? (() => MusicPlayer.storageHook),
        _target = target ?? _playerTarget,
        _supported = supported ?? (() => MusicPlayer.supported),
        _saveDelay = saveDelay,
        _now = now ?? DateTime.now;

  static MusicSound instance = MusicSound();

  static MusicSoundTarget? _playerTarget() =>
      MusicPlayer.supported ? MusicPlayer.instance.soundTarget : null;

  final StorageService? Function() _storage;
  final MusicSoundTarget? Function() _target;
  final bool Function() _supported;
  final Duration _saveDelay;
  final DateTime Function() _now;

  static const maxDb = 12.0;

  static const stepDb = 0.5;

  static const q = 1.41;

  bool _loaded = false;

  bool _eqOn = false;
  var _bands = List<double>.filled(musicEqBands.length, 0);
  double _preamp = 0;
  final _saved = <MusicEqPreset>[];

  String? _lastPreset;

  bool get eqOn {
    _ensureLoaded();
    return _eqOn;
  }

  List<double> get bands {
    _ensureLoaded();
    return List.unmodifiable(_bands);
  }

  double get preamp {
    _ensureLoaded();
    return _preamp;
  }

  List<MusicEqPreset> get savedPresets {
    _ensureLoaded();
    return List.unmodifiable(_saved);
  }

  List<MusicEqPreset> get presets =>
      [...MusicEqPreset.builtIns, ...savedPresets];

  MusicEqPreset? get matchingPreset {
    final all = presets;
    final last = all.where((p) => p.id == _lastPreset).firstOrNull;
    if (last != null && last.matches(_bands)) return last;
    return all.where((p) => p.matches(_bands)).firstOrNull;
  }

  bool get isFlat => _bands.every((b) => b == 0) && preamp == 0;

  String get eqSummary {
    if (!eqOn) return tr('Turned off');
    return matchingPreset?.label ?? tr('Custom');
  }

  void setEqOn(bool on) {
    _ensureLoaded();
    if (_eqOn == on) return;
    _eqOn = on;
    _eqChanged();
  }

  void setBand(int index, double db) {
    _ensureLoaded();
    if (index < 0 || index >= _bands.length) return;
    final value = _clean(db);
    if (_bands[index] == value && _eqOn) return;
    _bands = List.of(_bands)..[index] = value;
    _eqOn = true;
    _eqChanged();
  }

  void nudgeBand(int index, int steps) {
    if (index < 0 || index >= musicEqBands.length) return;
    setBand(index, bands[index] + steps * stepDb);
  }

  void setPreamp(double db) {
    _ensureLoaded();
    final value = _clean(db);
    if (_preamp == value) return;
    _preamp = value;
    _eqChanged();
  }

  void nudgePreamp(int steps) => setPreamp(preamp + steps * stepDb);

  void applyPreset(MusicEqPreset preset) {
    _ensureLoaded();
    _bands = cleanBands(preset.bands);
    _lastPreset = preset.id;
    _eqOn = true;
    _eqChanged();
  }

  void resetToFlat() {
    _ensureLoaded();
    _bands = List<double>.filled(musicEqBands.length, 0);
    _preamp = 0;
    _lastPreset = 'flat';
    _eqChanged();
  }

  MusicEqPreset? savePreset(String name) {
    _ensureLoaded();
    final clean = name.trim();
    if (clean.isEmpty) return null;
    final at =
        _saved.indexWhere((p) => p.name.toLowerCase() == clean.toLowerCase());
    final preset = MusicEqPreset(
        id: at >= 0 ? _saved[at].id : 'user-${_now().microsecondsSinceEpoch}',
        name: clean,
        bands: List.of(_bands));
    if (at >= 0) {
      _saved[at] = preset;
    } else {
      _saved.add(preset);
    }
    _lastPreset = preset.id;
    notifyListeners();
    _saveSoon();
    return preset;
  }

  void deletePreset(MusicEqPreset preset) {
    _ensureLoaded();
    if (preset.builtIn) return;
    final before = _saved.length;
    _saved.removeWhere((p) => p.id == preset.id);
    if (_saved.length == before) return;
    if (_lastPreset == preset.id) _lastPreset = null;
    notifyListeners();
    _saveSoon();
  }

  void _eqChanged() {
    notifyListeners();
    _saveSoon();
    unawaited(_pushEqualizer());
  }

  static double _clean(Object? v) {
    final d = v is num ? v.toDouble() : 0.0;
    if (!d.isFinite) return 0;
    return ((d.clamp(-maxDb, maxDb)) * 2).round() / 2;
  }

  static List<double> cleanBands(Object? raw) {
    final list = raw is List ? raw : const [];
    return [
      for (var i = 0; i < musicEqBands.length; i++)
        _clean(i < list.length ? list[i] : 0),
    ];
  }

  static double responseDb(List<double> bands, double hz,
      {double preamp = 0, int sampleRate = 48000}) {
    var db = preamp;
    final w = 2 * math.pi * hz / sampleRate;
    for (var k = 0; k < musicEqBands.length && k < bands.length; k++) {
      final g = bands[k];
      final f0 = musicEqBands[k];
      if (g == 0 || f0 >= sampleRate * 0.45) continue;
      final a = math.pow(10, g / 40).toDouble();
      final w0 = 2 * math.pi * f0 / sampleRate;
      final alpha = math.sin(w0) / (2 * q);
      final cw = math.cos(w0);
      final a0 = 1 + alpha / a;
      final b0 = (1 + alpha * a) / a0, b1 = -2 * cw / a0;
      final b2 = (1 - alpha * a) / a0, a1 = -2 * cw / a0;
      final a2 = (1 - alpha / a) / a0;
      final nr = b0 + b1 * math.cos(w) + b2 * math.cos(2 * w);
      final ni = -(b1 * math.sin(w) + b2 * math.sin(2 * w));
      final dr = 1 + a1 * math.cos(w) + a2 * math.cos(2 * w);
      final di = -(a1 * math.sin(w) + a2 * math.sin(2 * w));
      db +=
          10 * math.log((nr * nr + ni * ni) / (dr * dr + di * di)) / math.ln10;
    }
    return db;
  }

  static double peakDb(List<double> bands) {
    if (bands.every((b) => b <= 0)) return 0;
    var peak = 0.0;
    for (var i = 0; i <= 180; i++) {
      final hz = 20 * math.pow(1000, i / 180).toDouble();
      peak = math.max(peak, responseDb(bands, hz));
    }
    return peak;
  }

  var _outputs = <MusicOutput>[];

  bool _outputsKnown = false;
  String? _outputId;
  String? _outputName;
  String? _outputKind;
  StreamSubscription<List<MusicOutput>>? _outputsSub;
  int _listening = 0;

  bool get outputsSupported => _supported();

  List<MusicOutput> get outputs => List.unmodifiable(_outputs);

  String? get outputId {
    _ensureLoaded();
    return _outputId;
  }

  MusicOutput? get chosenOutput {
    final id = outputId;
    if (id == null) return null;
    return _outputs.where((o) => o.id == id).firstOrNull ??
        MusicOutput(
            id: id, kind: _outputKind ?? 'device', name: _outputName ?? '');
  }

  bool get outputConnected =>
      outputId == null ||
      !_outputsKnown ||
      _outputs.any((o) => o.id == outputId);

  MusicOutput? get outputInUse {
    final id = outputId;
    if (id != null) {
      final picked = _outputs.where((o) => o.id == id).firstOrNull;
      if (picked != null) return picked;
    }
    return _outputs.where((o) => o.inUse).firstOrNull;
  }

  String get outputSummary {
    final picked = chosenOutput;
    if (picked == null) {
      final now = outputInUse;
      return now == null
          ? tr('Automatic')
          : '${tr('Automatic')} · ${now.label}';
    }
    return outputConnected
        ? picked.label
        : '${picked.label} · ${tr('Not connected')}';
  }

  Future<void> setOutput(MusicOutput? output) async {
    _ensureLoaded();
    _outputId = output?.id;
    _outputName = output?.name;
    _outputKind = output?.kind;
    _outputs = [
      for (final o in _outputs)
        MusicOutput(
            id: o.id,
            kind: o.kind,
            name: o.name,
            inUse: output == null ? o.inUse : o.id == output.id),
    ];
    notifyListeners();
    _saveSoon();
    await _target()?.setOutput(_outputId);

    if (output == null) await refreshOutputs();
  }

  Future<void> refreshOutputs() async {
    if (!outputsSupported) return;
    final list = await _target()?.outputs();
    if (list == null) return;
    _gotOutputs(list);
  }

  void _gotOutputs(List<MusicOutput> list) {
    _outputs = list;
    _outputsKnown = true;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (++_listening == 1) unawaited(_watch(true));
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_listening > 0 && --_listening == 0) unawaited(_watch(false));
  }

  Future<void> _watch(bool on) async {
    if (!outputsSupported) return;
    final target = _target();
    if (target == null) return;
    if (on) {
      _outputsSub ??= target.outputsChanged.listen(_gotOutputs);
      await target.watchOutputs(true);
      await refreshOutputs();
    } else {

      unawaited(_outputsSub?.cancel());
      _outputsSub = null;
      await target.watchOutputs(false);
    }
  }

  MusicQuality _quality = MusicQuality.high;

  bool get qualitySupported => _supported() || MusicPlayer.serverOnly;

  MusicQuality get quality {
    _ensureLoaded();
    return _quality;
  }

  bool get dataSaver => quality == MusicQuality.saver;

  void setQuality(MusicQuality value) {
    _ensureLoaded();
    if (_quality == value) return;
    _quality = value;
    notifyListeners();
    _saveSoon();
  }

  static String qualityLabel(MusicQuality q) => switch (q) {
        MusicQuality.high => tr('High'),
        MusicQuality.saver => tr('Data saver'),
      };

  static String qualityDetail(MusicQuality q) => switch (q) {
        MusicQuality.high => tr('AAC, about 130 kbit/s'),
        MusicQuality.saver =>
          tr('HE-AAC, about 50 kbit/s: less than half the data'),
      };

  String get qualitySummary => qualityLabel(quality);

  void _ensureLoaded() {
    if (!_loaded) load();
  }

  void load() {
    if (_loaded) return;
    final storage = _storage();
    if (storage == null) return;
    _loaded = true;
    try {
      final raw = storage.getMusicSound();
      final json = raw == null ? null : jsonDecode(raw);
      if (json is Map) {
        _eqOn = json['on'] == true;
        _bands = cleanBands(json['bands']);
        _preamp = _clean(json['preamp']);
        _saved
          ..clear()
          ..addAll([
            for (final p in (json['presets'] as List?) ?? const [])
              if (MusicEqPreset.fromJson(p) case final preset?) preset,
          ]);
        _lastPreset = json['preset'] as String?;
        final output = json['output'];
        if (output is Map && output['id'] is String) {
          _outputId = output['id'] as String;
          _outputName = output['name'] as String?;
          _outputKind = output['kind'] as String?;
        }
        _quality =
            json['quality'] == 'saver' ? MusicQuality.saver : MusicQuality.high;
      }
    } catch (e) {
      debugPrint('MusicSound: unreadable settings ($e)');
    }

    scheduleMicrotask(() {
      final target = _target();
      if (target != null) unawaited(applyTo(target));
    });
  }

  Future<void> applyTo(MusicSoundTarget target) async {
    _ensureLoaded();
    await target.setEqualizer(on: _eqOn, bands: _bands, preamp: _preamp);
    await target.setOutput(_outputId);
  }

  Future<void> _pushEqualizer() async {
    final target = _target();
    if (target == null) return;
    await target.setEqualizer(on: _eqOn, bands: _bands, preamp: _preamp);
  }

  Timer? _saveTimer;

  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDelay, saveNow);
  }

  Future<void> saveNow() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final storage = _storage();
    if (storage == null || !_loaded) return;
    await storage.setMusicSound(jsonEncode({
      'on': _eqOn,
      'bands': _bands,
      'preamp': _preamp,
      if (_saved.isNotEmpty) 'presets': [for (final p in _saved) p.toJson()],
      if (_lastPreset != null) 'preset': _lastPreset,
      if (_outputId != null)
        'output': {
          'id': _outputId,
          if (_outputName != null) 'name': _outputName,
          if (_outputKind != null) 'kind': _outputKind,
        },
      if (_quality == MusicQuality.saver) 'quality': 'saver',
    }));
  }

  @visibleForTesting
  bool get debugSavePending => _saveTimer?.isActive ?? false;

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_outputsSub?.cancel());
    super.dispose();
  }
}
