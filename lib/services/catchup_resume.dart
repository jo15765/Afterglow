// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../utils/time_format.dart';
import 'catchup_session.dart';
import 'storage_service.dart';

class CatchupResume {
  CatchupResume._();

  static StorageService? _storage;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static final ValueNotifier<int> changes = ValueNotifier(0);

  static void init(StorageService storage) {
    _storage = storage;
    _loadedKey = null;
    _places = {};
    _lastWrite = null;
  }

  static const minWatched = Duration(minutes: 1);

  static const endMargin = Duration(minutes: 2);

  static const liveMargin = Duration(minutes: 3);

  static const writeEvery = Duration(seconds: 15);

  static const keepFor = Duration(days: 15);

  static const maxPlaces = 150;

  static String? _loadedKey;
  static Map<String, _Place> _places = {};
  static DateTime? _lastWrite;
  static String? _lastWrittenKey;

  @visibleForTesting
  static String keyFor(String liveId, DateTime programmeStart) =>
      '$liveId|${_secs(programmeStart)}';

  static int _secs(DateTime t) => t.toUtc().millisecondsSinceEpoch ~/ 1000;
  static DateTime _time(int secs) =>
      DateTime.fromMillisecondsSinceEpoch(secs * 1000, isUtc: true);

  static Map<String, _Place> _current() {
    final storage = _storage;
    if (storage == null) return _places;
    final key = storage.catchupPlacesKey();
    if (key == _loadedKey) return _places;
    _loadedKey = key;
    _places = {};
    final raw = storage.getCatchupPlaces();
    if (raw == null) return _places;
    try {
      final map = jsonDecode(raw);
      if (map is Map) {
        map.forEach((k, v) {
          final p = _Place.fromJson(v);
          if (k is String && p != null) _places[k] = p;
        });
      }
    } catch (_) {

    }
    return _places;
  }

  static DateTime? placeFor(String liveId, DateTime programmeStart) {
    final p = _current()[keyFor(liveId, programmeStart)];
    return p == null ? null : _time(p.at);
  }

  static double? watchedFraction(String liveId, DateTime start, DateTime stop) {
    final at = placeFor(liveId, start);
    final total = stop.difference(start).inSeconds;
    if (at == null || total <= 0) return null;
    return (at.difference(start).inSeconds / total).clamp(0.0, 1.0);
  }

  static ({DateTime at, String? notice}) reopen(Channel live, DateTime start) {
    final place = placeFor(live.id, start);
    if (place == null) return (at: start, notice: null);
    debugPrint('CatchupResume: ${live.name} programme of '
        '${start.toUtc().toIso8601String()} carries on from '
        '${place.toIso8601String()}');
    return (
      at: place,
      notice: tr(
          'Resumed at {time}', {'time': TimeFormat.hm.format(place.toLocal())}),
    );
  }

  static void noteSession(
      CatchupSession s, List<EpgProgram> programmes, DateTime at,
      {bool leaving = false}) {
    final until = s.until;
    if (until != null && !at.isBefore(until)) {

      final watched = CatchupSession.programmeAt(
          programmes, until.subtract(const Duration(seconds: 1)));
      if (watched != null) _forget(keyFor(s.live.id, watched.start));
      return;
    }
    note(s.live.id, CatchupSession.programmeAt(programmes, at), at,
        leaving: leaving);
  }

  static void note(String liveId, EpgProgram? programme, DateTime at,
      {bool leaving = false}) {
    if (programme == null) return;
    final key = keyFor(liveId, programme.start);
    final now = clock();
    final length = programme.stop.difference(programme.start);
    final left = programme.stop.difference(at);
    final watched = at.difference(programme.start);
    if (watched < minWatched ||
        left <= endMargin ||
        left.inSeconds * 20 <= length.inSeconds ||
        now.difference(at) < liveMargin) {
      _forget(key);
      return;
    }
    final places = _current();
    final atSecs = _secs(at);
    final before = places[key];
    if (before != null && before.at == atSecs) return;
    if (!leaving &&
        before != null &&
        _lastWrittenKey == key &&
        _lastWrite != null &&
        now.difference(_lastWrite!) < writeEvery) {
      return;
    }
    places[key] = _Place(atSecs, _secs(programme.stop), _secs(now));
    _prune(places, now);
    _write(places, key, now);
  }

  static void _forget(String key) {
    final places = _current();
    if (places.remove(key) == null) return;
    _write(places, null, clock());
  }

  static void _prune(Map<String, _Place> places, DateTime now) {
    final oldest = _secs(now.subtract(keepFor));
    places.removeWhere((_, p) => p.saved < oldest);
    if (places.length <= maxPlaces) return;
    final byAge = places.entries.toList()
      ..sort((a, b) => a.value.saved.compareTo(b.value.saved));
    for (final e in byAge.take(places.length - maxPlaces)) {
      places.remove(e.key);
    }
  }

  static void _write(Map<String, _Place> places, String? key, DateTime now) {
    _lastWrite = now;
    _lastWrittenKey = key;
    final storage = _storage;
    if (storage != null) {
      final json = places.isEmpty
          ? null
          : jsonEncode({for (final e in places.entries) e.key: e.value.json});
      storage.setCatchupPlaces(json).catchError((Object e) {
        debugPrint('CatchupResume: not saved ($e)');
      });
    }
    changes.value++;
  }

  @visibleForTesting
  static void debugReset() {
    _storage = null;
    _loadedKey = null;
    _places = {};
    _lastWrite = null;
    _lastWrittenKey = null;
    clock = DateTime.now;
  }
}

class _Place {
  const _Place(this.at, this.end, this.saved);
  final int at;
  final int end;
  final int saved;

  List<int> get json => [at, end, saved];

  static _Place? fromJson(Object? v) {
    if (v is! List || v.length < 3) return null;
    final at = v[0], end = v[1], saved = v[2];
    if (at is! int || end is! int || saved is! int) return null;
    return _Place(at, end, saved);
  }
}
