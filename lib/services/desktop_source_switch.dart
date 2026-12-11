// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

abstract class SwitchPlayer {

  Future<double?> queuedSeconds();

  Future<void> dropQueued();

  Future<int> videoTracks();

  Duration get position;
  bool get playing;
  bool get buffering;
}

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

enum SwitchStep {

  dropped,

  reopened,

  kept,
}

class DesktopSourceSwitch {
  DesktopSourceSwitch._();

  static const skipQueue = Duration(seconds: 4);

  static const settle = Duration(milliseconds: 1500);

  static const _poll = Duration(milliseconds: 250);

  static const _patience = Duration(seconds: 20);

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

      if (i < arrivalPolls) continue;
      moving = moved ? moving + 1 : 0;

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
