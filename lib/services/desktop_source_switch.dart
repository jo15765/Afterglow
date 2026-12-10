// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// What [DesktopSourceSwitch] needs from the player (mpv; a fake in tests).
abstract class SwitchPlayer {
  /// Seconds of the stream mpv holds ahead of the picture
  /// (`demuxer-cache-duration`), null when unknown.
  Future<double?> queuedSeconds();

  /// Throws away everything queued and goes on reading the same connection
  /// (mpv's `drop-buffers`).
  Future<void> dropQueued();

  /// How many video tracks mpv lists: a new source with its own PIDs adds
  /// one (mpv stays on the old one, so it never shows).
  Future<int> videoTracks();

  Duration get position;
  bool get playing;
  bool get buffering;
}

/// [SwitchPlayer] over a media_kit [Player].
class MpvSwitchPlayer implements SwitchPlayer {
  MpvSwitchPlayer(this.player);
  final Player player;

  NativePlayer? get _native =>
      player.platform is NativePlayer ? player.platform as NativePlayer : null;

  Future<String> _get(String name) async {
    try {
      return (await _native?.getProperty(name))?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  Future<double?> queuedSeconds() async =>
      double.tryParse(await _get('demuxer-cache-duration'));

  @override
  Future<void> dropQueued() async => _native?.command(['drop-buffers']);

  @override
  Future<int> videoTracks() async {
    final n = int.tryParse(await _get('track-list/count')) ?? 0;
    var video = 0;
    for (var i = 0; i < n; i++) {
      if (await _get('track-list/$i/type') == 'video') video++;
    }
    return video;
  }

  @override
  Duration get position => player.state.position;
  @override
  bool get playing => player.state.playing;
  @override
  bool get buffering => player.state.buffering;
}

/// What [DesktopSourceSwitch.watch] did about the old source.
enum SwitchStep {
  /// Dropped mpv's queue: the new source shows in ~2 s, not after the
  /// provider's burst of the old one has played (~15 s).
  dropped,

  /// The new source came with its own PIDs: mpv stays on the old ones and
  /// would never show it, so the stream opened again.
  reopened,

  /// Little queued, or the viewer is behind live on purpose: left alone.
  kept,
}

/// iPhone / iPad / Apple TV / computers: a server switched the live stream
/// to another source (Tuliprox's failover, picked in Sources) while mpv
/// still holds the provider's start-up burst of the old one, so the new
/// source showed 15-30 s later (owner, 2026-11-30: "add all these to TVos
/// and iOS"; Android jumps to the newest bytes of its Live pause copy).
///
/// Measured with the app's Windows libmpv against a splicing server (a
/// 15 s burst, then the next source spliced in with a new PAT/PMT, like
/// Tuliprox), 2026-11-30:
/// - same PIDs: nothing done = the new source after 14.6 s; `drop-buffers`
///   1.5 s after the switch = 2.3 s, also with Live pause & rewind on (the
///   copy before the switch goes; it is the old source anyway);
/// - new PIDs: mpv lists the new tracks but stays on the old PID, the
///   picture froze for good (also after a drop; picking the new tracks by
///   hand blanked it): only opening the stream again shows the new source.
///
/// Then says when the new picture is on screen ([onPicture]: "Source
/// changed" with it, not seconds before).
class DesktopSourceSwitch {
  DesktopSourceSwitch._();

  /// At least this much queued: worth dropping.
  static const skipQueue = Duration(seconds: 4);

  /// After the switch, before the drop: the server's new source has
  /// reached the read position by then (Tuliprox switches in ~0.3 s; the
  /// new PIDs were listed within 0.2 s in the measurement).
  static const settle = Duration(milliseconds: 1500);

  static const _poll = Duration(milliseconds: 250);

  /// After the expected arrival, how long to wait for the new picture.
  static const _patience = Duration(seconds: 20);

  /// Watches one switch on [player]. [current] false = the viewer left the
  /// channel (or a newer switch began): stop. [behindOnPurpose]: the viewer
  /// paused this live channel or went back in it, so the queue is their
  /// place, kept. [reopen] opens the stream again (new PIDs). True once the
  /// new picture moves.
  static Future<bool> watch(
    SwitchPlayer player, {
    required bool Function() current,
    required bool behindOnPurpose,
    Future<void> Function()? reopen,
    void Function()? onPicture,
  }) async {
    final queued = await player.queuedSeconds() ?? 0;
    final tracksBefore = await player.videoTracks();
    await Future<void>.delayed(settle);
    if (!current()) return false;
    final newPids = await player.videoTracks() > tracksBefore;
    final queuedMs = (queued * 1000).round();
    final step = stepFor(
        queued: Duration(milliseconds: queuedMs),
        newPids: newPids,
        canReopen: reopen != null,
        behindOnPurpose: behindOnPurpose);
    var arrivalPolls = 0;
    switch (step) {
      case SwitchStep.reopened:
        debugPrint('SourceSwitch: the new source has its own PIDs (mpv '
            'stays on the old ones): opening the stream again');
        await reopen!();
      case SwitchStep.dropped:
        await player.dropQueued();
        debugPrint('SourceSwitch: dropped ~${queued.round()} s of the old '
            'source in mpv');
      case SwitchStep.kept:
        // The old source still plays out what's queued.
        arrivalPolls = (queuedMs - settle.inMilliseconds).clamp(0, 1 << 30) ~/
            _poll.inMilliseconds;
        debugPrint('SourceSwitch: lands in ~${queued.toStringAsFixed(1)} s'
            '${behindOnPurpose ? ' (behind live on purpose: kept)' : ''}'
            '${newPids ? ' (new PIDs, no reopen)' : ''}');
    }
    if (!current()) return false;
    var last = player.position;
    var moving = 0;
    final polls =
        arrivalPolls + _patience.inMilliseconds ~/ _poll.inMilliseconds;
    for (var i = 1; i <= polls; i++) {
      await Future<void>.delayed(_poll);
      if (!current()) return false;
      final now = player.position;
      final moved = now != last && player.playing && !player.buffering;
      last = now;
      // The old source still playing out: its frames don't count.
      if (i < arrivalPolls) continue;
      moving = moved ? moving + 1 : 0;
      // Two moving polls in a row: after a drop the position first jumps
      // to the new source's clock while it refills.
      if (moving >= 2) {
        final after = settle + _poll * i;
        debugPrint('SourceSwitch: new picture after ${after.inMilliseconds} '
            'ms (${step.name})');
        onPicture?.call();
        return true;
      }
    }
    debugPrint('SourceSwitch: no new picture in time (${step.name})');
    return false;
  }

  /// What to do about the old source ([watch]).
  @visibleForTesting
  static SwitchStep stepFor(
      {required Duration queued,
      required bool newPids,
      required bool canReopen,
      required bool behindOnPurpose}) {
    if (behindOnPurpose) return SwitchStep.kept;
    if (newPids && canReopen) return SwitchStep.reopened;
    if (queued >= skipQueue) return SwitchStep.dropped;
    return SwitchStep.kept;
  }
}
