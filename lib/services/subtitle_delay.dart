import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import 'storage_service.dart';
import 'subtitle_tracks.dart';

/// Subtitle sync, the player's Subtitle sync button (Discord suggestion,
/// owner 2026-12-05: "like the audio sync"): subtitles up to 10 s later
/// (positive) or earlier (negative). Remembered per title: that movie, every
/// episode of that show, or that live channel (its catch-up programmes go
/// with it); anything else starts at no delay. Per viewer, this device only
/// (`AppConstants.keySubtitleDelays`: not transferred or synced).
///
/// Every player gets it: Android's text renderer (the vendored
/// `SubtitleDelay.java`, one value for every player, set by
/// `PlaybackService` for the title it plays) and a downloaded file's captions
/// ([captionOffset]); mpv's `sub-delay` on Apple TV, iPhone and computers
/// (`desktop_stream_setup.dart`). The audio delay moves the clock the picture
/// and the subtitles follow, so the two add up.
class SubtitleDelay extends ChangeNotifier {
  SubtitleDelay._();

  static final instance = SubtitleDelay._();

  static const maxMs = 10000;
  static const stepMs = 100;

  /// Titles remembered; the one changed longest ago goes first.
  static const maxTitles = 300;

  /// Holding Left / Right speeds up: 0.1 s steps, then 0.2, then 0.5 s
  /// (whole tenths, so the label stays exact): 10 s in one hold.
  static int stepFor(int repeats) => repeats < 8
      ? stepMs
      : repeats < 20
          ? 200
          : 500;

  static int step(int ms, int direction, {int by = stepMs}) =>
      (ms + direction * by).clamp(-maxMs, maxMs);

  /// "+1.2 s", "-0.5 s"; null for no delay (a tile shows nothing then).
  static String? detail(int ms) {
    if (ms == 0) return null;
    final seconds = ms.abs() / 1000;
    final value =
        ms % 100 == 0 ? seconds.toStringAsFixed(1) : seconds.toStringAsFixed(2);
    return '${ms > 0 ? '+' : '-'}$value s';
  }

  /// "+1.2 s · subtitles later", "-0.5 s · subtitles earlier", "No delay".
  static String label(int ms) {
    final value = detail(ms);
    if (value == null) return tr('No delay');
    return ms > 0
        ? tr('{value} · subtitles later', {'value': value})
        : tr('{value} · subtitles earlier', {'value': value});
  }

  /// video_player_hdr's caption offset for a downloaded subtitle file: it
  /// looks the caption up at the position plus the offset, so a positive
  /// offset shows captions EARLIER (its doc comment says the opposite; the
  /// code decides).
  static Duration captionOffset(int ms) => Duration(milliseconds: -ms);

  /// A downloaded file's captions on [controller] follow [ms]. Set twice:
  /// `setCaptionOffset` looks the caption up with the offset it had before
  /// (it reads it before storing the new one), so the line would only
  /// change at the next position tick, never while paused; the second call
  /// shows the right one at once.
  static void applyToCaptions(VideoPlayerHdrController controller, int ms) {
    final offset = captionOffset(ms);
    controller.setCaptionOffset(offset);
    controller.setCaptionOffset(offset);
  }

  static final _catchupOfLive = RegExp('^${Channel.catchupPrefix}(.+)_\\d+\$');

  /// The title [channel]'s delay belongs to: one per series
  /// ([SubtitleTracks.seriesKeyOf]), per movie, per live channel (its
  /// catch-up programmes, `cu_<live raw id>_<start>`, share it). Null when
  /// nothing plays.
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

  /// What a delay set for [channel] is kept for (the dialog says it).
  static String keptFor(Channel channel) {
    final key = keyOf(channel);
    if (key == null) return '';
    if (key.startsWith('live:')) return tr('Saved for this channel.');
    if (key.startsWith('title:')) return tr('Saved for this title.');
    return tr('Saved for every episode of this show.');
  }

  // ------------------------------------------------------------ memory

  StorageService? _storage;
  String? _viewer;

  /// In the order changed (map literals keep it): the oldest goes first.
  Map<String, int> _delays = {};
  Timer? _saveTimer;

  /// The title whose delay changed last and its new delay: the players
  /// showing that title apply it (this notifier's listeners).
  ({String key, int ms})? lastChange;

  /// The delays of the profile in use, read once per profile: the player
  /// bar asks on every rebuild.
  Map<String, int> _loaded(StorageService storage) {
    final viewer = storage.getActiveViewerId();
    if (identical(storage, _storage) && viewer == _viewer) return _delays;
    final raw = storage.getSubtitleDelaysJson();
    // A pending save still goes to the profile it was made in.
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
      // Unreadable: every title starts at no delay again.
    }
    return out;
  }

  /// The delay of [channel]'s title (0 = none set).
  int of(StorageService storage, Channel? channel) {
    final key = keyOf(channel);
    return key == null ? 0 : _loaded(storage)[key] ?? 0;
  }

  /// [ms] for [channel]'s title: the players apply it at once (listeners),
  /// the save follows a moment later (a held arrow changes it many times a
  /// second) or at [flush]. 0 forgets the title.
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

  /// Writes a change waiting to be saved (the Subtitle sync dialog closing).
  Future<void> flush() {
    final timer = _saveTimer;
    final storage = _storage;
    if (timer == null || storage == null) return Future.value();
    timer.cancel();
    _saveTimer = null;
    // Send log: one line per adjustment, not one per step of a hold.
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
