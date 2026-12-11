import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../models/catchup.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/playlist_profile.dart';
import 'catchup_url.dart';
import 'playlist_user_agent.dart';
import 'subtitle_tracks.dart';

class CatchupSession {
  CatchupSession(
      {required this.live,
      required this.requestStart,
      required this.channel,
      this.startOffset = Duration.zero,
      this.until});

  final Channel live;

  final DateTime requestStart;

  final Channel channel;

  final Duration startOffset;

  final DateTime? until;

  bool endReached = false;

  static const endGrace = Duration(minutes: 2);

  bool pastEnd(DateTime t) {
    final end = until;
    return end != null && !t.isBefore(end.add(endGrace));
  }

  static const liveEdge = Duration(seconds: 90);

  static const maxSpan = Duration(hours: 6);

  static const minUsefulPlay = Duration(seconds: 5);

  DateTime playhead(Duration position) => requestStart.add(position);

  static EpgProgram? programmeAt(List<EpgProgram> programmes, DateTime t) {
    for (final p in programmes) {
      if (!t.isBefore(p.start) && t.isBefore(p.stop)) return p;
    }
    return null;
  }

  static EpgProgram? programmeBefore(List<EpgProgram> programmes, DateTime t) {
    EpgProgram? best;
    final current = programmeAt(programmes, t);
    final limit = current?.start ?? t;
    for (final p in programmes) {
      if (!p.start.isBefore(limit)) break;
      best = p;
    }
    return best;
  }

  static EpgProgram? programmeAfter(List<EpgProgram> programmes, DateTime t) {
    final current = programmeAt(programmes, t);
    final limit = current?.stop ?? t;
    for (final p in programmes) {
      if (!p.start.isBefore(limit)) return p;
    }
    return null;
  }

  static DateTime floorToMinute(DateTime t) {
    final u = t.toUtc();
    return DateTime.utc(u.year, u.month, u.day, u.hour, u.minute);
  }

  static DateTime oldest(Channel live, DateTime now) =>
      now.subtract(Duration(days: live.catchupDays));

  static Duration spanFrom(DateTime start, DateTime now) {
    var span = now.difference(start);
    if (span > maxSpan) span = maxSpan;
    final minutes = (span.inSeconds / 60).ceil();
    return Duration(minutes: minutes < 1 ? 1 : minutes);
  }

  static Channel channelFor(Channel live, DateTime start, String url) {
    final raw = '${Channel.catchupPrefix}${live.rawId}_'
        '${start.millisecondsSinceEpoch ~/ 1000}';
    return Channel(
      id: '${live.playlistId}::$raw',
      rawId: raw,
      playlistId: live.playlistId,
      name: live.name,
      group: live.group,
      url: url,
      logoUrl: live.logoUrl,
      httpHeaders: PlaylistUserAgent.ownAgentHeaders(live),
      epgIdOverride: live.epgId,
      transientPlayback: true,
    );
  }

  static String? linkFor(Channel live, PlaylistProfile? profile,
      {required DateTime start,
      required Duration span,
      required DateTime now,
      String ext = 'm3u8'}) {
    final kind = live.catchupKind;
    if (kind == null) return null;
    final xtream = profile != null && profile.isXtream;
    final offsetMinutes = profile?.serverTimeOffsetMinutes;
    return catchupUrl(
      kind: kind,
      liveUrl: live.url,
      catchupSource: live.catchupSource,
      streamId: live.streamId,
      start: start,
      span: span,
      now: now,
      serverOffset:
          offsetMinutes == null ? null : Duration(minutes: offsetMinutes),

      xtreamServer:
          xtream && kind == CatchupKind.xc ? _originOf(live.url) : null,
      user: xtream ? profile.xtreamUsername : null,
      pass: xtream ? profile.xtreamPassword : null,
      ext: ext,
    );
  }

  static String linkShape(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '?';
    final segs = uri.pathSegments;

    final ts = segs.indexOf('timeshift');
    final span = ts < 0 ? -1 : ts + 3;
    final parts = [
      for (var i = 0; i < segs.length; i++) _shapeOf(segs[i], i == span),
    ];
    final query = uri.queryParameters.keys.toList()..sort();
    return '${uri.scheme}://*/${parts.join('/')}'
        '${query.isEmpty ? '' : '?${query.join('&')}'}';
  }

  static String _shapeOf(String seg, bool span) {
    if (span && RegExp(r'^\d+$').hasMatch(seg)) return seg;
    final dot = seg.lastIndexOf('.');
    final stem = dot > 0 ? seg.substring(0, dot) : seg;
    final ext = dot > 0 ? seg.substring(dot) : '';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}:\d{2}-\d{2}$').hasMatch(stem) ||
        const {'timeshift', 'streaming', 'timeshift.php', 'live'}
            .contains(seg) ||
        RegExp(r'^(index|video|mono|timeshift_abs)[-\d]*$').hasMatch(stem)) {
      return seg;
    }
    return '*$ext';
  }

  static String? _originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    return uri.origin;
  }

  static const _stats = MethodChannel('vespertv/stats');

  static Future<void> markFinite(VideoPlayerHdrController c) async {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return;
    try {
      await _stats.invokeMethod<void>('setFiniteMode',
          {'playerId': SubtitleTracks.playerIdOf(c), 'on': true});
    } catch (e) {
      debugPrint('Catchup: finite mode not set: $e');
    }
  }
}
