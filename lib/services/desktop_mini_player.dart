import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/channel.dart';
import 'apple_tv_comeback.dart';
import 'apple_tv_display.dart';
import 'apple_tv_render_size.dart';
import 'desktop_catchup.dart';
import 'epg_service.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'desktop_live_recovery.dart';
import 'desktop_stream_setup.dart';
import 'tuliprox.dart';

class DesktopMiniPlayer {
  DesktopMiniPlayer._();
  static final DesktopMiniPlayer instance = DesktopMiniPlayer._();

  final ValueNotifier<Channel?> channel = ValueNotifier(null);

  Player? _player;
  VideoController? _controller;

  VideoController? get controller => _controller;

  Player? get player => _player;

  DesktopCatchup? _catchup;

  DesktopCatchup? _handover;

  int _openToken = 0;

  bool get inCatchup => _catchup?.active ?? false;

  void playCatchup(Channel live, DateTime at,
      {required PlaylistManager playlists,
      required EpgService epg,
      required StorageService storage}) {
    final player = _ensurePlayer();
    _openToken++;
    _completedSub?.cancel();
    _completedSub = null;
    _catchup?.dispose();
    DesktopLiveRecovery.of(player).stop();
    final catchup = DesktopCatchup.forApp(player,
        playlists: playlists, epg: epg, storage: storage, onLive: _toLive);
    _catchup = catchup;
    channel.value = live;
    unawaited(catchup.play(live, at));
  }

  Future<void> _toLive(Channel live) async {
    _catchup?.dispose();
    _catchup = null;
    final player = _player;
    if (player == null) return;
    try {
      await openDesktopStream(player, live);
    } catch (e) {
      debugPrint('DesktopMiniPlayer: live open failed (${e.runtimeType})');
    }
    if (_player == player && channel.value?.id == live.id) {
      DesktopLiveRecovery.of(player).watch(live);
    }
  }

  DesktopCatchup? claimCatchup(Player player) {
    final catchup = _handover;
    _handover = null;
    if (catchup == null || catchup.player == player) return catchup;
    catchup.dispose();
    return null;
  }

  Player _ensurePlayer() {
    if (_player == null || _controller == null) {
      final created = newDesktopPlayer(bigCache: true);

      configureDesktopStreamPlayer(created, 'mini');
      _player = created;
      _controller = desktopVideoController(created, tag: 'mini player');
    }
    return _player!;
  }

  StreamSubscription<bool>? _completedSub;

  AppLifecycleListener? _comeback;
  bool _comebackSet = false;

  void _listenForComeback() {
    if (_comebackSet) return;
    _comebackSet = true;
    _comeback ??= AppleTvComeback.listen(_onBackOnScreen);
  }

  void _onBackOnScreen(Duration away) {
    final ch = channel.value;
    final player = _player;
    if (ch == null || player == null || !ch.isLive || _catchup != null) {
      debugPrint('AppleTvComeback: back after ${away.inSeconds} s away, '
          'preview ${ch == null ? 'empty' : _catchup != null ? 'in catch-up' : 'not live'}');
      return;
    }
    debugPrint('AppleTvComeback: preview ${ch.name} opened again after '
        '${away.inSeconds} s away');
    unawaited(openDesktopStream(player, ch).then((_) {
      if (_player == player && channel.value?.id == ch.id) {
        DesktopLiveRecovery.of(player).watch(ch);
      }
    }));
  }

  void play(Channel ch) {
    _listenForComeback();
    _catchup?.dispose();
    _catchup = null;
    final player = _ensurePlayer();
    final leaving = channel.value;
    channel.value = ch;

    final token = ++_openToken;
    bool current() => _openToken == token;
    unawaited(() async {

      if (leaving != null && leaving.url != ch.url) {
        final at = DateTime.now();
        await Tuliprox.instance
            .release(leaving)
            .timeout(const Duration(milliseconds: 1500), onTimeout: () {});
        final ms = DateTime.now().difference(at).inMilliseconds;
        if (ms > 50) {
          debugPrint('MiniPlayer: ${ch.name} after releasing ${leaving.name} '
              '($ms ms)');
        }
        if (!current()) return;
      }

      try {
        await openDesktopStream(player, ch);
      } catch (e) {
        debugPrint('MiniPlayer: ${ch.name} open failed (${e.runtimeType})');
        return;
      }
      if (!current()) return;
      DesktopLiveRecovery.of(player).watch(ch);
      if (ch.isLive) Tuliprox.instance.noteStarted(ch);
    }());
  }

  void minimize(Channel ch, Player player, VideoController controller,
      {DesktopCatchup? catchup}) {
    _minimizedAt = DateTime.now();
    _listenForComeback();
    _completedSub?.cancel();
    _completedSub = null;
    if (_catchup != catchup) _catchup?.dispose();
    _catchup = catchup;
    catchup?.onLive = _toLive;

    if (_player != null && _player != player) {
      DesktopLiveRecovery.disposePlayer(_player);
      final old = channel.value;
      if (old != null && old.url != ch.url) {
        unawaited(Tuliprox.instance.release(old));
      }
    }
    _player = player;
    _controller = controller;
    channel.value = ch;

    if (catchup == null) {
      DesktopLiveRecovery.of(player).watch(ch);
    } else {
      DesktopLiveRecovery.of(player).stop();
    }
  }

  DateTime? _minimizedAt;

  bool takeJustMinimized() {
    final at = _minimizedAt;
    _minimizedAt = null;
    return at != null &&
        DateTime.now().difference(at) < const Duration(seconds: 3);
  }

  (Player, VideoController)? take() {
    final player = _player;
    final controller = _controller;
    if (player == null || controller == null) return null;

    unawaited(AppleTvRenderSize.setCovered(player, false));
    _completedSub?.cancel();
    _completedSub = null;
    _handover?.dispose();
    _handover = _catchup;
    _catchup = null;
    _player = null;
    _controller = null;
    channel.value = null;
    return (player, controller);
  }

  void clear() {
    _openToken++;

    final leaving = channel.value;
    if (leaving != null) unawaited(Tuliprox.instance.release(leaving));
    _completedSub?.cancel();
    _completedSub = null;
    _catchup?.dispose();
    _catchup = null;
    _handover?.dispose();
    _handover = null;
    DesktopLiveRecovery.disposePlayer(_player);
    _player = null;
    _controller = null;
    channel.value = null;

    AppleTvDisplayMatch.reset();
  }
}
