import 'dart:convert';

import 'package:video_player_hdr/video_player_hdr.dart';

import '../models/channel.dart';
import 'storage_service.dart';
import 'subtitle_tracks.dart';

/// Viewer-scoped audio choices. Track IDs are session-local: store
/// language/label. A series, a movie, and since 2026-12-04 each live channel
/// ([keyOf]; owner, from Nuvio One's "remembered audio track for each
/// channel": a channel with an English and a French track kept starting in
/// the provider's first one).
class AudioTrackPreferences {
  /// Most live channels remembered; the oldest goes first.
  static const maxLiveChoices = 300;

  static const _livePrefix = 'live:';

  /// Where [channel]'s choice is kept: its series / the movie (shared with
  /// the subtitle memory), or `live:<channel id>` for a live channel (its
  /// catch-up too). Null = nothing to remember.
  static String? keyOf(Channel channel) =>
      SubtitleTracks.seriesKeyOf(channel) ??
      (channel.isLive ? '$_livePrefix${channel.id}' : null);

  /// A track was picked on [channel] itself (not just the preferred
  /// language).
  static bool hasOwnChoice(StorageService storage, Channel channel) {
    final key = keyOf(channel);
    return key != null && _choices(storage)[key] is Map;
  }

  static Map<String, dynamic> _choices(StorageService storage) {
    try {
      return Map<String, dynamic>.from(
          jsonDecode(storage.getAudioTrackChoicesJson() ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  static Map<String, dynamic>? choice(StorageService storage, Channel channel) {
    final key = keyOf(channel);
    final saved = key == null ? null : _choices(storage)[key];
    if (saved is Map) return Map<String, dynamic>.from(saved);
    // A live channel without its own choice: the preferred language, as
    // before (the key used to be null for live channels).
    final lang = storage.getPreferredAudioLanguage();
    return lang.isEmpty ? null : {'lang': lang};
  }

  static Future<void> remember(
          StorageService storage, Channel channel, VideoAudioTrack track) =>
      rememberChoice(storage, channel,
          language: track.language, label: track.label);

  /// [remember] for any player's track (Windows: media_kit's `AudioTrack`).
  static Future<void> rememberChoice(StorageService storage, Channel channel,
      {String? language, String? label}) async {
    final key = keyOf(channel);
    if (key == null) return;
    final all = _choices(storage);
    // Last picked = last in the map: the oldest live channels go first.
    all.remove(key);
    all[key] = {'lang': language, 'label': label};
    final live = [
      for (final k in all.keys)
        if (k.startsWith(_livePrefix)) k
    ];
    if (live.length > maxLiveChoices) {
      for (final k in live.take(live.length - maxLiveChoices)) {
        all.remove(k);
      }
    }
    await storage.setAudioTrackChoicesJson(jsonEncode(all));
  }

  static VideoAudioTrack? match(
          List<VideoAudioTrack> tracks, Map<String, dynamic> choice) =>
      matchWith(tracks, choice,
          language: (t) => t.language, label: (t) => t.label);

  /// [match] for any player's tracks: same language (the label decides
  /// between several), or the same label when the choice had no language.
  static T? matchWith<T>(List<T> tracks, Map<String, dynamic> choice,
      {required String? Function(T) language,
      required String? Function(T) label}) {
    final lang = choice['lang'] as String?;
    final wanted = choice['label'] as String?;
    final candidates = tracks.where((track) =>
        sameTrackLanguage(language(track), lang) ||
        ((lang == null || lang.isEmpty || lang == 'und') &&
            wanted != null &&
            wanted.isNotEmpty &&
            label(track) == wanted));
    return candidates
            .where((t) => wanted != null && label(t) == wanted)
            .firstOrNull ??
        candidates.firstOrNull;
  }

  static Future<void> apply(StorageService storage, Channel channel,
      VideoPlayerHdrController controller,
      {required bool Function() isCurrent}) async {
    final saved = choice(storage, channel);
    if (saved == null) return;
    final viewer = storage.getActiveViewerId();
    final initial = jsonEncode(saved);
    bool current() =>
        isCurrent() &&
        storage.getActiveViewerId() == viewer &&
        jsonEncode(choice(storage, channel)) == initial;
    try {
      for (var attempt = 0; attempt < 6 && current(); attempt++) {
        final tracks = await controller.getAudioTracks();
        if (!current()) return;
        final picked = match(tracks, saved);
        if (picked != null) {
          if (!picked.isSelected) await controller.selectAudioTrack(picked.id);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } catch (_) {
      // Unsupported device or disposed player. Keep the file's default audio.
    }
  }
}
