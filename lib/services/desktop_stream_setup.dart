import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../models/channel.dart';
import '../models/stream_drm.dart';
import '../utils/desktop_platform.dart' show isAppleTv;
import 'aether/aether_player.dart';
import 'aether/player_engine.dart';
import 'apple_tv_render_size.dart';
import 'apple_tv_video_plane.dart';
import 'desktop_audio.dart';
import 'recording_service.dart';
import 'stream_open_check.dart';
import 'subtitle_delay.dart';
import 'live_stream_format.dart';
import 'live_timeshift.dart';
import 'mpv_live_cushion.dart';
import 'playback_speed.dart';
import 'playlist_dns_relay.dart';
import 'playlist_user_agent.dart';
import 'rebuffer_count.dart';
import 'vod_buffering.dart';
import 'connection_check.dart';
import 'music/music_player.dart';

const kDesktopMainCacheBytes = 256 * 1024 * 1024;

const kAppleTvMainCacheBytes = 128 * 1024 * 1024;

final Set<Player> _openPlayers = {};

Player newDesktopPlayer({bool bigCache = false, Channel? aetherFor}) {

  if (aetherFor != null) {
    final aether = PlayerEngine.newAetherPlayer(aetherFor);
    if (aether != null) {
      _openPlayers.add(aether);
      _IosBackgroundVideo.ensure();
      return aether;
    }
  }
  final appleTv = bigCache && isAppleTv;
  final big = bigCache && !Platform.isIOS && !Platform.isAndroid;
  final player = big
      ? Player(
          configuration:
              const PlayerConfiguration(bufferSize: kDesktopMainCacheBytes))

      : Platform.isIOS
          ? Player(
              configuration: PlayerConfiguration(
                  logLevel: MPVLogLevel.warn,
                  bufferSize:
                      appleTv ? kAppleTvMainCacheBytes : 32 * 1024 * 1024))
          : Player();
  if (big || appleTv) {

    unawaited((player.platform as NativePlayer)
        .setProperty('demuxer-max-back-bytes', '${32 * 1024 * 1024}'));
  }
  _openPlayers.add(player);
  _IosBackgroundVideo.ensure();
  return player;
}

class _IosBackgroundVideo with WidgetsBindingObserver {
  static _IosBackgroundVideo? _instance;

  static void ensure() {
    if (!Platform.isIOS || _instance != null) return;
    WidgetsBinding.instance.addObserver(_instance = _IosBackgroundVideo());
  }

  final Map<Player, VideoTrack> _parked = {};

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _park();
      case AppLifecycleState.resumed:
        _restore();
      default:
        break;
    }
  }

  void _park() {
    for (final player in _openPlayers) {
      if (_parked.containsKey(player)) continue;
      final track = player.state.track.video;
      if (track.id == 'no') continue;
      _parked[player] = track;
      unawaited(player
          .setVideoTrack(VideoTrack.no())
          .catchError((Object e) => debugPrint('IosBackground: park $e')));
    }
    if (_parked.isNotEmpty) {
      debugPrint('IosBackground: video off for ${_parked.length} player(s)');
    }
  }

  void _restore() {
    if (_parked.isEmpty) return;
    final parked = Map.of(_parked);
    _parked.clear();
    final back = DateTime.now();
    for (final MapEntry(key: player, value: track) in parked.entries) {

      if (!_openPlayers.contains(player)) continue;

      final safe = AppleTvVideoPlane.isOn(player)
          ? AppleTvVideoPlane.whenDisplaySafe(back)
          : Future<void>.value();
      unawaited(safe.then((_) {
        if (!_openPlayers.contains(player)) return null;
        return player.setVideoTrack(track);
      }).catchError((Object e) => debugPrint('IosBackground: restore $e')));
    }
    debugPrint('IosBackground: video back for ${parked.length} player(s)');
  }
}

final Map<Player, String> _streamAccounts = {};

Map<String, int> desktopStreamsByPlaylist() {
  final m = <String, int>{};
  for (final id in _streamAccounts.values) {
    m.update(id, (n) => n + 1, ifAbsent: () => 1);
  }
  return m;
}

void _reportStreams() {
  if (!RecordingService.downloadsSupported) return;
  RecordingService.instance.multiviewChanged(_streamAccounts.values.toList());
}

void forgetDesktopStream(Player player) {
  if (_streamAccounts.remove(player) != null) _reportStreams();
}

Future<void> disposeDesktopPlayer(Player player) async {
  if (_streamAccounts.remove(player) != null) _reportStreams();
  if (!_openPlayers.remove(player)) return;

  if (AppleTvVideoPlane.isOn(player)) {
    await AppleTvVideoPlane.playerClosing(player)
        .timeout(const Duration(seconds: 2), onTimeout: () {});
  }
  return player.dispose();
}

Future<void> disposeAllDesktopPlayers() async {
  final players = _openPlayers.toList();
  if (players.isEmpty) return;
  debugPrint('AppExit: closing ${players.length} player(s)');
  await Future.wait([
    for (final player in players)
      disposeDesktopPlayer(player)
          .timeout(const Duration(seconds: 2))
          .catchError((Object e) {
        debugPrint('AppExit: player close failed (${e.runtimeType})');
      }),
  ]);
}

String get kDesktopStreamUserAgent =>
    'Dalvik/2.1.0 (Linux; U; Android 11; Afterglow TV $desktopDeviceName)';

String get desktopDeviceName => isAppleTv
    ? 'Apple TV'
    : Platform.isIOS
        ? 'iPhone'
        : Platform.isMacOS
            ? 'Mac'
            : Platform.isLinux
                ? 'Linux'
                : 'Windows';

void configureDesktopStreamPlayer(Player player, String tag) {

  if (isAetherPlayer(player)) {
    DesktopAudio.track(player, multiview: false);
    return;
  }
  final native = player.platform as NativePlayer;
  DesktopAudio.track(player, multiview: tag == 'multiview');

  final hwdec = desktopSoftwareHwdec;
  if (hwdec != null) native.setProperty('hwdec', hwdec);

  if (Platform.isIOS) native.setProperty('hwdec-image-format', 'nv12');

  if (isAppleTv) unawaited(_appleTvFastDrawing(native));
  native.setProperty(
      'demuxer-lavf-o', desktopLavfOptions(apple: Platform.isIOS));

  native.setProperty('network-timeout', '30');

  if (Platform.isMacOS || Platform.isIOS) {
    native.setProperty('cache-on-disk', 'no');
  }
  native.setProperty('user-agent', kDesktopStreamUserAgent);

  native.setProperty('sub-create-cc-track', 'yes');

  final logTracks = isAppleTv || Platform.isIOS;
  String? lastTracks;
  String? lastChoice;
  var autoLooks = 0;
  Timer? lookAgain;
  Future<void> captionsOff() async {
    if (native.disposed) return;
    if (logTracks) {
      final list = [
        for (final t in player.state.tracks.subtitle)
          if (t.id != 'auto' && t.id != 'no')
            '${t.id}:${t.codec ?? '?'}'
                '${t.title == null ? '' : ' "${t.title}"'}'
                '${t.language == null ? '' : ' ${t.language}'}'
      ].join(', ');
      if (list != lastTracks) {
        lastTracks = list;
        debugPrint('Captions[$tag]: tracks [${list.isEmpty ? 'none' : list}]');
      }
    }
    final current = player.state.track.subtitle;
    if (logTracks && current.id != lastChoice) {
      lastChoice = current.id;
      debugPrint('Captions[$tag]: showing ${current.id}'
          '${current.codec == null ? '' : ' (${current.codec})'}'
          '${desktopCaptionsWanted[player] == true ? ', picked by the viewer' : ''}');
    }
    if (desktopCaptionsWanted[player] == true) return;
    if (current.id == 'no') return;
    final listed =
        player.state.tracks.subtitle.where((t) => t.id == current.id);
    var captions =
        isClosedCaptionTrack(current) || listed.any(isClosedCaptionTrack);
    var codec = current.codec;
    if (!captions && (current.codec == null || current.id == 'auto')) {
      try {
        codec = (await native.getProperty('current-tracks/sub/codec')).trim();
      } catch (_) {
        codec = null;
      }
      captions = isClosedCaptionCodec(codec);

      if (!captions &&
          current.id == 'auto' &&
          (codec == null || codec.isEmpty) &&
          autoLooks < 10) {
        autoLooks++;
        lookAgain?.cancel();
        lookAgain = Timer(
            const Duration(milliseconds: 500), () => unawaited(captionsOff()));
      }
    }
    if (!captions) return;
    if (logTracks) {
      debugPrint('Captions[$tag]: turned off ${current.id} (${codec ?? '?'}): '
          'not picked by the viewer');
    }
    unawaited(player.setSubtitleTrack(SubtitleTrack.no()));
  }

  player.stream.track.listen((_) => unawaited(captionsOff()));
  player.stream.tracks.listen((_) {
    autoLooks = 0;
    unawaited(captionsOff());
  });
  player.stream.error.listen((e) {
    debugPrint('DesktopPlayer[$tag]: $e');

    if (e.startsWith('Failed to open')) {
      unawaited(StreamOpenCheck.afterFailedOpen(player, tag));
    }
  });
  String? lastWarning;
  var lastWarningAt = DateTime(0);
  String? lastError;
  var lastErrorAt = DateTime(0);
  player.stream.log.listen((log) {
    if (log.level == 'error' || log.level == 'fatal') {

      final text = log.text.trim();
      final now = DateTime.now();
      if (text == lastError &&
          now.difference(lastErrorAt) < const Duration(seconds: 1)) {
        return;
      }
      lastError = text;
      lastErrorAt = now;
      debugPrint('DesktopPlayer[$tag] mpv ${log.prefix}: $text');
    } else if (log.level == 'warn' &&
        (isHlsTroubleLog(log.prefix, log.text) ||
            (isAppleTv && isVideoOutputLog(log.prefix)))) {

      final text = log.text.trim();
      final now = DateTime.now();
      if (text == lastWarning &&
          now.difference(lastWarningAt) < const Duration(seconds: 5)) {
        return;
      }
      lastWarning = text;
      lastWarningAt = now;
      debugPrint('DesktopPlayer[$tag] mpv ${log.prefix}: $text');
    }
  });
}

String desktopLavfOptions({required bool apple}) => [
      'reconnect=1',
      'reconnect_at_eof=1',
      'reconnect_streamed=1',
      'reconnect_delay_max=5',
      'rw_timeout=30000000',
      if (apple) 'http_multiple=0',
    ].join(',');

bool isVideoOutputLog(String prefix) {
  final p = prefix.toLowerCase();
  return p.startsWith('vo') ||
      p.contains('vulkan') ||
      p.contains('placebo') ||
      p.contains('moltenvk') ||
      p.contains('hwdec');
}

bool isHlsTroubleLog(String prefix, String text) {
  if (!prefix.contains('demuxer') && !prefix.contains('lavf')) return false;
  final t = text.toLowerCase();
  return t.contains('playlist') ||
      t.contains('segment') ||
      t.contains('keepalive') ||
      t.contains('eof');
}

bool _drawingLogged = false;

Future<void> _appleTvFastDrawing(NativePlayer native) async {
  final before = <String>[];
  if (!_drawingLogged) {
    for (final k in ['mpv-version', ...appleTvFastDrawing.keys]) {
      try {
        before.add('$k=${(await native.getProperty(k)).trim()}');
      } catch (_) {}
    }
  }
  for (final e in appleTvFastDrawing.entries) {
    try {
      await native.setProperty(e.key, e.value);
    } catch (_) {}
  }
  if (_drawingLogged) return;
  _drawingLogged = true;
  debugPrint("RenderSize: Apple TV players draw with mpv's fast settings "
      '(was ${before.join(' ')})');
}

final desktopCaptionsWanted = Expando<bool>('desktopCaptionsWanted');

bool isClosedCaptionTrack(SubtitleTrack? t) => isClosedCaptionCodec(t?.codec);

bool isClosedCaptionCodec(String? codec) {
  final c = codec?.toLowerCase() ?? '';
  return c.contains('608') || c.contains('708') || c == 'cc_dec';
}

Future<void> setDesktopSubtitle(Player player, SubtitleTrack? track) {
  desktopCaptionsWanted[player] = isClosedCaptionTrack(track);
  return player.setSubtitleTrack(track ?? SubtitleTrack.no());
}

bool Function(String playlistId)? desktopPlaylistOff;

bool Function(Channel channel)? desktopChannelLocked;

Future<void> Function(Player player, Channel channel)? desktopLiveAudio;

List<String> Function(Channel channel)? aetherAudioLanguages;

final _openedChannels = Expando<Channel>('desktopOpenedChannel');

Channel? desktopChannelOf(Player player) => _openedChannels[player];

int Function(Channel channel)? desktopSubtitleDelayOf;

Future<void> _setSubtitleDelay(NativePlayer native, int ms) async {
  try {
    await native.setProperty('sub-delay', (ms / 1000).toStringAsFixed(3));
  } catch (_) {

  }
}

void desktopSubtitleDelayChanged() {
  final change = SubtitleDelay.instance.lastChange;
  if (change == null) return;
  for (final player in DesktopAudio.players) {
    final native = mpvOf(player);
    if (native == null ||
        SubtitleDelay.keyOf(desktopChannelOf(player)) != change.key) {
      continue;
    }
    unawaited(_setSubtitleDelay(native, change.ms));
  }
}

final _speedFollowers = Expando<_SpeedFollow>('desktopSpeedFollower');

class _SpeedFollow {
  _SpeedFollow(this.queue);
  final List<Channel> Function() queue;
}

void followPlaybackSpeed(Player player, {List<Channel> Function()? queue}) {
  _speedFollowers[player] = _SpeedFollow(queue ?? () => const []);
}

void stopFollowingPlaybackSpeed(Player player) {
  if (_speedFollowers[player] == null) return;
  _speedFollowers[player] = null;
  if (isAetherPlayer(player)) {
    unawaited(_aetherRate(player, PlaybackSpeed.normal));
  } else if (player.state.rate != PlaybackSpeed.normal) {
    unawaited(_applyRate(player, PlaybackSpeed.normal));
  }
}

Future<void> setDesktopPlaybackSpeed(Player player, double speed) =>
    isAetherPlayer(player)
        ? _aetherRate(player, speed, force: true)
        : _applyRate(player, speed);

final _aetherRateAsks = Expando<int>('aetherRateAsk');

Future<void> _aetherRate(Player player, double speed,
    {bool force = false, bool startsPlaying = false}) async {
  final ask = (_aetherRateAsks[player] ?? 0) + 1;
  _aetherRateAsks[player] = ask;
  final held = !player.state.playing && !startsPlaying;
  final sent = await sendRateWhenPlaying(
    speed: speed,
    current: player.state.rate,
    playing: player.state.playing,
    playingStream: player.stream.playing,
    force: force,
    startsPlaying: startsPlaying,
    stillWanted: () => _aetherRateAsks[player] == ask,
    setRate: (r) => _applyRate(player, r),
  );
  if (sent && held) {
    debugPrint('Speed: AetherEngine ${PlaybackSpeed.label(speed)} sent at '
        'play (held while paused)');
  }
}

@visibleForTesting
Future<bool> sendRateWhenPlaying({
  required double speed,
  required double current,
  required bool playing,
  required Stream<bool> playingStream,
  required bool Function() stillWanted,
  required Future<void> Function(double rate) setRate,
  bool force = false,
  bool startsPlaying = false,
}) async {
  if (speed == current && !force) return false;
  if (!playing && !startsPlaying) {
    try {
      await playingStream.firstWhere((p) => p);
    } catch (_) {

      return false;
    }
  }
  if (!stillWanted()) return false;
  await setRate(speed);
  return true;
}

Future<void> _applyRate(Player player, double speed) async {
  try {
    await player.setRate(speed);
  } catch (e) {

    debugPrint('Speed: ${PlaybackSpeed.label(speed)} not set ($e)');
  }
}

double _openSpeed(Player player, Channel title, {required bool live}) {
  final follow = _speedFollowers[player];
  return desktopOpenSpeed(title,
      follows: follow != null, live: live, queue: follow?.queue() ?? const []);
}

@visibleForTesting
double desktopOpenSpeed(Channel title,
    {required bool follows,
    required bool live,
    List<Channel> queue = const []}) {
  final speed = follows
      ? PlaybackSpeed.instance.playing(title, queue: queue)
      : PlaybackSpeed.normal;
  return live ? PlaybackSpeed.normal : speed;
}

Future<void> openDesktopStream(Player player, Channel channel,
    {Duration? start, bool play = true}) async {

  if (play && (MusicPlayer.supported || MusicPlayer.serverOnly)) {
    unawaited(MusicPlayer.instance.pauseForVideo());
  }

  final native = mpvOf(player);
  _openedChannels[player] = channel;

  if (StreamDrm.of(channel.httpHeaders) != null) {
    debugPrint('DesktopPlayer: ${channel.name} is DRM-protected '
        '(not opened: Android only)');
    await player.stop();
    forgetDesktopStream(player);
    return;
  }
  if (!Channel.isArchiveId(channel.rawId) &&
      !Channel.isHubLiveId(channel.rawId) &&
      !Channel.isRecordingId(channel.rawId) &&
      (desktopPlaylistOff?.call(channel.playlistId) ?? false)) {
    debugPrint('DesktopPlayer: ${channel.name} is in a playlist off for '
        'this profile (not opened)');
    await player.stop();
    forgetDesktopStream(player);
    return;
  }
  if (desktopChannelLocked?.call(channel) ?? false) {
    debugPrint('GroupLock: ${channel.name} is in a locked group '
        '(not opened)');
    await player.stop();
    forgetDesktopStream(player);
    return;
  }

  final picked = await ConnectionCheck.instance
      .pick(channel, replacingPlaylist: _streamAccounts[player]);
  if (picked != null) channel = picked;
  final downloaded = Channel.isRecordingId(channel.rawId);
  var url = channel.url;
  if (downloaded) {
    url = await RecordingService.instance.playbackUrl(channel) ?? url;
    if (_streamAccounts.remove(player) != null) _reportStreams();
  } else {
    await RecordingService.instance.yieldConnection(channel);
    _streamAccounts[player] = channel.playlistId;
    _reportStreams();
  }
  final live = channel.isLive && !channel.transientPlayback;
  final formatted = live ? LiveStreamFormat.urlFor(url) : url;

  final headers = PlaylistUserAgent.instance.channelHeaders(channel);

  final openUrl = downloaded
      ? formatted
      : await PlaylistDnsRelay.instance.urlFor(channel, formatted);

  final speed =
      _openSpeed(player, _openedChannels[player] ?? channel, live: live);
  if (native == null) {
    await _openAether(player, channel, openUrl, headers,
        live: live, start: start, play: play);

    unawaited(_aetherRate(player, speed,
        force: speed != PlaybackSpeed.normal, startsPlaying: play));
    return;
  }

  if (player.state.rate != speed) await _applyRate(player, speed);

  final title = _openedChannels[player];
  await _setSubtitleDelay(
      native, title == null ? 0 : desktopSubtitleDelayOf?.call(title) ?? 0);
  final ms = live ? VodBuffering.liveBufferMs : 0;
  await native.setProperty('cache-pause-initial', ms > 0 ? 'yes' : 'no');
  if (ms > 0) {
    await native.setProperty(
        'cache-pause-wait', (ms / 1000).toStringAsFixed(1));
  }

  MpvRebuffers.begin(player, channel.id);

  StreamOpenCheck.noteOpened(
      player, formatted, headers, kDesktopStreamUserAgent);
  await player.open(
      Media(openUrl,
          start: start, httpHeaders: headers.isEmpty ? null : headers),
      play: play);
  MpvLiveCushion.opened(player,
      live: live, gradual: VodBuffering.liveBufferMs < 0, name: channel.name);

  if (!live && speed != PlaybackSpeed.normal) {
    await native.setProperty('speed', '$speed');
  }
  if (live) unawaited(desktopLiveAudio?.call(player, channel));
}

Future<void> _openAether(Player player, Channel channel, String openUrl,
    Map<String, String> streamHeaders,
    {required bool live, Duration? start, required bool play}) async {
  final headers = PlaylistUserAgent.withAgent(
      StreamDrm.withoutDrm(streamHeaders), kDesktopStreamUserAgent);
  final minutes = LiveTimeshift.minutes;

  final aether = player.platform;
  if (aether is AetherPlayer) {
    aether.beginRebuffers(channel.id);
    RebufferCount.attach(player, aether.rebuffers);
  }
  await player.open(
      Media(openUrl, start: start, httpHeaders: headers, extras: {
        'aether': {
          'live': live,
          if (live && minutes > 0) 'dvrSeconds': minutes * 60,
          'audioDelaySeconds': DesktopAudio.delayMs / 1000.0,
          'audioLanguages':
              aetherAudioLanguages?.call(channel) ?? const <String>[],
        },
      }),
      play: play);
}

bool desktopSoftwareVideo = false;

String? get desktopSoftwareHwdec =>
    !desktopSoftwareVideo ? null : (Platform.isLinux ? 'auto-copy' : 'no');

VideoController desktopVideoController(Player player, {String tag = 'player'}) {

  if (isAetherPlayer(player)) return VideoController(player);
  final controller = VideoController(player,
      configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: !desktopSoftwareVideo,
          hwdec: desktopSoftwareHwdec));

  AppleTvRenderSize.attach(player, controller, tag);
  return controller;
}
