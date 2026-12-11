import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/playlist_profile.dart';
import 'catchup_format.dart';
import 'catchup_resume.dart';
import 'epg_service.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'catchup_session.dart';
import 'desktop_stream_setup.dart';

class DesktopCatchup {
  DesktopCatchup(this.player,
      {required this.profileFor,
      required this.guide,
      required this.keepPlaying,
      required this.onLive,
      this.format,
      DateTime Function()? clock})
      : clock = clock ?? DateTime.now;

  factory DesktopCatchup.forApp(Player player,
          {required PlaylistManager playlists,
          required EpgService epg,
          required StorageService storage,
          required Future<void> Function(Channel live) onLive}) =>
      DesktopCatchup(player,
          profileFor: (id) =>
              playlists.profiles.where((p) => p.id == id).firstOrNull,
          guide: (live) => epg.getPrograms(live.epgId),
          keepPlaying: storage.getCatchupKeepPlaying,
          format: CatchupFormat(storage),
          onLive: onLive);

  final CatchupFormat? format;

  final Player player;
  final PlaylistProfile? Function(String playlistId) profileFor;
  final List<EpgProgram> Function(Channel live) guide;
  final bool Function() keepPlaying;

  Future<void> Function(Channel live) onLive;
  final DateTime Function() clock;

  CatchupSession? session;
  StreamSubscription<bool>? _completed;
  StreamSubscription<Duration>? _position;
  StreamSubscription<String>? _error;
  StreamSubscription<PlayerLog>? _log;
  Timer? _slowStart;
  void Function()? _standDown;
  int _gen = 0;

  DateTime? _lastNote;
  DateTime? _sessionSince;
  static const _noteEvery = Duration(seconds: 5);

  @visibleForTesting
  static bool openFailed(PlayerLog log) {
    final text = log.text.trim();
    final error = log.level == 'error' || log.level == 'fatal';
    return (error &&
            log.prefix == 'lavf' &&
            text.contains('avformat_open_input')) ||
        (error && log.prefix == 'cplayer' && text.startsWith('Failed to')) ||

        ((error || log.level == 'warn') &&
            log.prefix == 'ffmpeg/demuxer' &&
            text.startsWith('hls: Error when loading first segment'));
  }

  bool get active => session != null;

  DateTime? get playhead => session?.playhead(player.state.position);

  EpgProgram? get programme {
    final s = session, at = playhead;
    if (s == null || at == null) return null;
    return CatchupSession.programmeAt(guide(s.live), at);
  }

  static CatchupSession? plan(Channel live, DateTime at,
      {required DateTime now,
      required PlaylistProfile? profile,
      required List<EpgProgram> programmes,
      required bool stopAtProgrammeEnd,
      String ext = 'm3u8'}) {
    if (!live.hasCatchup || now.difference(at) < CatchupSession.liveEdge) {
      return null;
    }
    final oldest = CatchupSession.oldest(live, now);
    final from = at.isBefore(oldest) ? oldest : at;
    final start = CatchupSession.floorToMinute(from);
    final span = CatchupSession.spanFrom(start, now);
    final url = CatchupSession.linkFor(live, profile,
        start: start, span: span, now: now, ext: ext);
    if (url == null) {
      debugPrint('DesktopCatchup: no link for ${live.name} '
          '(${live.catchupKind})');
      return null;
    }
    return CatchupSession(
        live: live,
        requestStart: start,
        channel: CatchupSession.channelFor(live, start, url),
        startOffset: from.difference(start),
        until: stopAtProgrammeEnd
            ? CatchupSession.programmeAt(programmes, from)?.stop
            : null);
  }

  Future<bool> play(Channel live, DateTime at,
      {bool toProgrammeEnd = true}) async {
    _notePlace(leaving: true);
    final gen = ++_gen;
    final s = plan(live, at,
        now: clock(),
        profile: profileFor(live.playlistId),
        programmes: guide(live),
        stopAtProgrammeEnd: toProgrammeEnd && !keepPlaying(),
        ext: format?.extFor(live) ?? 'm3u8');
    if (s == null) {
      await _goLive(live);
      return false;
    }
    session = s;
    _lastNote = _sessionSince = clock();
    debugPrint('DesktopCatchup: ${live.name} from '
        '${s.requestStart.toIso8601String()} +${s.startOffset.inSeconds}s · '
        '${CatchupSession.linkShape(s.channel.url)}'
        '${s.until == null ? '' : ' · stops ${s.until!.toIso8601String()}'}');
    _watch(s, gen);
    await openDesktopStream(player, s.channel,
        start: s.startOffset > Duration.zero ? s.startOffset : null);
    return true;
  }

  void _watch(CatchupSession s, int gen) {
    _completed?.cancel();
    _position?.cancel();
    _stopFormatWatch();
    final opened = clock();

    final f = format;
    if (f != null && CatchupFormat.isHls(s)) {
      void asTs(String why) {
        if (gen != _gen || session != s) return;
        _stopFormatWatch();
        f.learnTs(s.live.playlistId, why);
        debugPrint('DesktopCatchup: $why, asking again as .ts');
        unawaited(play(s.live, s.playhead(s.startOffset),
            toProgrammeEnd: s.until != null));
      }

      _error =
          player.stream.error.listen((e) => asTs('.m3u8 failed to open ($e)'));
      _log = player.stream.log.listen((log) {
        if (openFailed(log)) asTs('.m3u8 failed to open (${log.text})');
      });

      Duration? firstPosition;
      var playing = false;
      final picture = player.stream.width.listen((w) {
        if ((w ?? 0) > 0) playing = true;
      });
      final moving = player.stream.position.listen((p) {
        final first = firstPosition ??= p;
        if ((p - first).abs() > const Duration(milliseconds: 500)) {
          playing = true;
        }
      });
      _slowStart = Timer(CatchupFormat.hlsPatience, () {
        picture.cancel();
        moving.cancel();
        if (playing || (player.state.width ?? 0) > 0) {

          _log?.cancel();
          _log = null;
          return;
        }
        asTs('.m3u8 gave no picture in '
            '${CatchupFormat.hlsPatience.inSeconds} s');
      });
      _standDown = () {
        picture.cancel();
        moving.cancel();
      };
    }
    _completed = player.stream.completed.listen((done) {
      if (!done || gen != _gen || session != s) return;

      final played = clock().difference(opened);
      final at = s.playhead(player.state.position);
      if (played < CatchupSession.minUsefulPlay ||
          clock().difference(at) < CatchupSession.liveEdge) {
        unawaited(_goLive(s.live));
        return;
      }

      unawaited(play(s.live, at, toProgrammeEnd: s.until != null));
    });
    _position = player.stream.position.listen((position) {
      if (gen != _gen || session != s) return;
      final now = clock();
      if (_lastNote == null || now.difference(_lastNote!) >= _noteEvery) {
        _lastNote = now;
        _notePlace(position: position);
      }
      if (s.endReached) return;
      if (s.pastEnd(s.playhead(position))) {
        s.endReached = true;
        debugPrint('DesktopCatchup: programme ended, paused');
        unawaited(player.pause());
      }
    });
  }

  void resume() {
    final s = session;
    if (s != null && s.endReached) {
      s.endReached = false;

      session = CatchupSession(
          live: s.live,
          requestStart: s.requestStart,
          channel: s.channel,
          startOffset: s.startOffset)
        ..endReached = false;
      _watch(session!, _gen);
    }
    unawaited(player.play());
  }

  Future<void> seekTo(DateTime t) async {
    final s = session;
    if (s == null) return;
    final inRequest = t.difference(s.requestStart);
    final duration = player.state.duration;
    if (inRequest >= Duration.zero &&
        duration > Duration.zero &&
        inRequest <= duration) {
      await player.seek(inRequest);
      return;
    }
    await play(s.live, t, toProgrammeEnd: s.until != null);
  }

  Future<void> seekBy(Duration amount) async {
    final at = playhead;
    if (at != null) await seekTo(at.add(amount));
  }

  Future<void> backToLive() async {
    final s = session;
    if (s != null) await _goLive(s.live);
  }

  Future<void> _goLive(Channel live) async {
    _notePlace(leaving: true);
    _gen++;
    _completed?.cancel();
    _position?.cancel();
    _stopFormatWatch();
    session = null;
    debugPrint('DesktopCatchup: back to live ${live.name}');
    await onLive(live);
  }

  void dispose() {
    _notePlace(leaving: true);
    _gen++;
    _completed?.cancel();
    _position?.cancel();
    _stopFormatWatch();
    session = null;
  }

  void _notePlace({Duration? position, bool leaving = false}) {
    final s = session, since = _sessionSince;
    if (s == null || since == null || clock().difference(since) < _noteEvery) {
      return;
    }
    try {
      final at = s.playhead(position ?? player.state.position);
      CatchupResume.noteSession(s, guide(s.live), at, leaving: leaving);
    } catch (e) {
      debugPrint('DesktopCatchup: place not noted ($e)');
    }
  }

  void _stopFormatWatch() {
    _error?.cancel();
    _error = null;
    _log?.cancel();
    _log = null;
    _slowStart?.cancel();
    _slowStart = null;
    _standDown?.call();
    _standDown = null;
  }
}
