// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

class RadioDetect {
  RadioDetect._();

  static bool androidAudioOnly(Map<Object?, Object?> stats) {
    final video =
        stats['mime'] != null || ((stats['height'] as num?)?.toInt() ?? 0) > 0;
    final audio = stats['audioMime'] != null ||
        ((stats['audioChannels'] as num?)?.toInt() ?? 0) > 0;
    return !video && audio;
  }

  static bool mpvAudioOnly(String videoTrackId, String audioChannels) =>
      videoTrackId.trim().isEmpty &&
      (int.tryParse(audioChannels.trim()) ?? 0) > 0;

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

class RadioWatch {
  RadioWatch({this.needed = 3});

  final int needed;
  int _run = 0;
  bool on = false;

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
