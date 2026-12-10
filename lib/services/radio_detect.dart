// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

/// Audio-only (radio) streams, for the radio screen (`widgets/radio_screen.dart`,
/// owner 2026-12-02: "people just listen to radio channels without image.
/// Right now it's just the previous video that just freezes"). A stream with
/// sound and no video track left the last picture of the channel before on
/// screen: Android's native-surface channel change keeps the same player and
/// surface, and mpv's texture keeps its last frame.
class RadioDetect {
  RadioDetect._();

  /// Android: a StatsBridge `getStats` sample with sound and no video format
  /// (`mime` / `height` come from ExoPlayer's video format, absent when the
  /// stream has no video track; a video format without a size still counts
  /// as a picture).
  static bool androidAudioOnly(Map<Object?, Object?> stats) {
    final video =
        stats['mime'] != null || ((stats['height'] as num?)?.toInt() ?? 0) > 0;
    final audio = stats['audioMime'] != null ||
        ((stats['audioChannels'] as num?)?.toInt() ?? 0) > 0;
    return !video && audio;
  }

  /// mpv: no video track at all (`current-tracks/video/id` empty: a 4K
  /// channel slow to show its first picture already has its track) and
  /// sound coming out (`audio-params/channel-count`).
  static bool mpvAudioOnly(String videoTrackId, String audioChannels) =>
      videoTrackId.trim().isEmpty &&
      (int.tryParse(audioChannels.trim()) ?? 0) > 0;

  /// AetherEngine (iOS / tvOS 18+): no picture yet, no video codec or size
  /// in the engine's video facts (sent once a second: a 4K channel slow to
  /// show its first picture already has its codec), and an audio track.
  static bool aetherAudioOnly(
          {required bool firstFrame,
          required String? videoCodec,
          required int? videoHeight,
          required int audioTracks}) =>
      !firstFrame &&
      (videoCodec == null || videoCodec.trim().isEmpty) &&
      (videoHeight ?? 0) <= 0 &&
      audioTracks > 0;
}

/// Readings once a second into a steady answer: [needed] audio-only readings
/// in a row turn [on] (a channel's first seconds can show sound first), one
/// reading with a picture turns it off.
class RadioWatch {
  RadioWatch({this.needed = 3});

  final int needed;
  int _run = 0;
  bool on = false;

  /// True when [on] changed.
  bool add(bool audioOnly) {
    if (!audioOnly) {
      _run = 0;
      if (!on) return false;
      on = false;
      return true;
    }
    if (on) return false;
    if (++_run < needed) return false;
    on = true;
    return true;
  }

  void reset() {
    _run = 0;
    on = false;
  }
}
