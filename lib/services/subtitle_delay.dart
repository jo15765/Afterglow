import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import 'storage_service.dart';
import 'subtitle_tracks.dart';

class SubtitleDelay extends ChangeNotifier {
  SubtitleDelay._();

  static final instance = SubtitleDelay._();

  static const maxMs = 10000;
  static const stepMs = 100;

  static const maxTitles = 300;

  static int stepFor(int repeats) => repeats < 8
      ? stepMs
      : repeats < 20
          ? 200
          : 500;

  static int step(int ms, int direction, {int by = stepMs}) =>
      (ms + direction * by).clamp(-maxMs, maxMs);

  static String? detail(int ms) {
    if (ms == 0) return null;
    final seconds = ms.abs() / 1000;
    final value =
        ms % 100 == 0 ? seconds.toStringAsFixed(1) : seconds.toStringAsFixed(2);
    return '${ms > 0 ? '+' : '-'}$value s';
  }

  static String label(int ms) {
    final value = detail(ms);
    if (value == null) return tr('No delay');
    return ms > 0
        ? tr('{value} · subtitles later', {'value': value})
        : tr('{value} · subtitles earlier', {'value': value});
  }

  static Duration captionOffset(int ms) => Duration(milliseconds: -ms);

  static void applyToCaptions(VideoPlayerHdrController controller, int ms) {
    final offset = captionOffset(ms);
    controller.setCaptionOffset(offset);
    controller.setCaptionOffset(offset);
  }

  static final _catchupOfLive = RegExp('^${Channel.catchupPrefix}(.+)_\\d+\$');

  static String? keyOf(Channel? channel) {
    if (channel == null) return null;
    final raw = channel.rawId;
    if (Channel.isCatchupId(raw)) {
      final live = _catchupOfLive.firstMatch(raw)?.group(1);
      if (live != null) return 'live:${channel.playlistId}::$live';
    }
    if (channel.isLive) return 'live:${channel.id}';
    return SubtitleTracks.seriesKeyOf(channel);
  }

  static String keptFor(Channel channel) {
    final key = keyOf(channel);
    if (key == null) return '';
    if (key.startsWith('live:')) return tr('Saved for this channel.');
    if (key.startsWith('title:')) return tr('Saved for this title.');
    return tr('Saved for every episode of this show.');
  }

  StorageService? _storage;
  String? _viewer;

  Map<String, int> _delays = {};
  Timer? _saveTimer;

  ({String key, int ms})? lastChange;

  Map<String, int> _loaded(StorageService storage) {
    final viewer = storage.getActiveViewerId();
    if (identical(storage, _storage) && viewer == _viewer) return _delays;
    final raw = storage.getSubtitleDelaysJson();

    unawaited(flush());
    _storage = storage;
    _viewer = viewer;
    _delays = _decode(raw);
    return _delays;
  }

  static Map<String, int> _decode(String? raw) {
    final out = <String, int>{};
    if (raw == null || raw.isEmpty) return out;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return out;
      for (final MapEntry(:key, :value) in data.entries) {
        if (key is String && value is num && value.toInt() != 0) {
          out[key] = value.toInt().clamp(-maxMs, maxMs);
        }
      }
    } catch (_) {

    }
    return out;
  }

  int of(StorageService storage, Channel? channel) {
    final key = keyOf(channel);
    return key == null ? 0 : _loaded(storage)[key] ?? 0;
  }

  void set(StorageService storage, Channel channel, int ms) {
    final key = keyOf(channel);
    if (key == null) return;
    final value = ms.clamp(-maxMs, maxMs);
    final delays = _loaded(storage);
    if ((delays[key] ?? 0) == value) return;
    delays.remove(key);
    if (value != 0) {
      delays[key] = value;
      while (delays.length > maxTitles) {
        delays.remove(delays.keys.first);
      }
    }
    lastChange = (key: key, ms: value);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () {
      unawaited(flush());
    });
    notifyListeners();
  }

  Future<void> flush() {
    final timer = _saveTimer;
    final storage = _storage;
    if (timer == null || storage == null) return Future.value();
    timer.cancel();
    _saveTimer = null;

    if (lastChange case (:final key, :final ms)) {
      final kind = key.startsWith('live:')
          ? 'channel'
          : key.startsWith('title:')
              ? 'title'
              : 'series';
      debugPrint('SubtitleDelay: ${detail(ms) ?? 'none'} saved ($kind)');
    }
    return storage.setSubtitleDelaysJson(jsonEncode(_delays),
        viewerId: _viewer);
  }

  @visibleForTesting
  void resetForTesting() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _storage = null;
    _viewer = null;
    _delays = {};
    lastChange = null;
  }
}
