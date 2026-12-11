import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../l10n/l10n.dart';
import '../services/aether/aether_player.dart';
import '../services/rebuffer_count.dart';
import '../services/stream_meter.dart';
import '../services/subtitle_tracks.dart';
import '../utils/data_overlay_options.dart';
import '../utils/refined_finish.dart';
import 'data_pool_card.dart';
import 'desktop_data_pool_card.dart' show DesktopStreamStats;

class DataPoolOverlay {
  DataPoolOverlay._();

  static Widget positioned(
          {required String corner,
          required double top,
          required double bottom,
          required Widget child}) =>
      AnimatedPositioned(
        duration: const Duration(milliseconds: 200),
        top: DataOverlayOptions.isTop(corner) ? top : null,
        bottom: DataOverlayOptions.isTop(corner) ? null : bottom,
        left: DataOverlayOptions.isLeft(corner) ? 16 : null,
        right: DataOverlayOptions.isLeft(corner) ? null : 16,
        child: IgnorePointer(child: ExcludeFocus(child: child)),
      );

  static String rate(double bitsPerSecond) => bitsPerSecond >= 1e6
      ? '${(bitsPerSecond / 1e6).toStringAsFixed(1)} Mbps'
      : '${(bitsPerSecond / 1000).round()} kbps';

  static String amount(int bytes) {
    if (bytes >= 1e9) return '${(bytes / 1e9).toStringAsFixed(2)} GB';
    final mb = bytes / 1e6;
    return '${mb.toStringAsFixed(mb < 100 ? 1 : 0)} MB';
  }

  static String? videoCodec(String? codecs, String? mime) {
    final c = (codecs ?? '').toLowerCase();
    if (c.startsWith('dvh') || c.startsWith('dva')) return 'Dolby Vision';
    if (c.isNotEmpty) return DataPoolCard.codecName(codecs);
    final m = (mime ?? '').toLowerCase().replaceFirst('video/', '');
    return switch (m) {
      '' => null,
      'avc' => 'H.264',
      'hevc' => 'H.265',
      'dolby-vision' => 'Dolby Vision',
      'av01' => 'AV1',
      'x-vnd.on2.vp9' => 'VP9',
      'mpeg2' => 'MPEG-2',
      'mp4v-es' => 'MPEG-4',
      _ => m.toUpperCase(),
    };
  }
}

class DataPoolOverlayPanel extends StatelessWidget {
  const DataPoolOverlayPanel(
      {super.key,
      required this.reading,
      required this.items,
      required this.transparency,
      this.size = 100,
      this.fontSize});

  final int size;

  final double? fontSize;

  final StreamReading? reading;
  final Set<String> items;

  final int transparency;

  List<(String, String, bool)> _lines(StreamReading r) {
    final lines = <(String, String, bool)>[];
    for (final id in DataOverlayOptions.items) {
      if (!items.contains(id)) continue;
      switch (id) {
        case DataOverlayOptions.download:
          final bps = r.downloadBps;
          lines.add((
            tr('Download speed'),
            bps == null
                ? tr('Measuring…')
                : [
                    DataPoolOverlay.rate(bps),
                    if ((r.connections ?? 0) > 1)
                      tr('{count} connections', {'count': '${r.connections}'}),
                    if (r.idle) tr('buffer full'),
                  ].join(' · '),
            r.slow,
          ));
        case DataOverlayOptions.need:
          final need = r.needBps;
          lines.add((
            tr('Stream needs'),
            need == null
                ? tr('Measuring…')
                : '${DataPoolOverlay.rate(need)} ${switch (r.needSource) {
                    StreamNeedSource.file => tr('(file average)'),
                    StreamNeedSource.declared => tr('(declared)'),
                    _ => tr('(measured)'),
                  }}',
            false,
          ));
        case DataOverlayOptions.data:
          final total = r.totalBytes;
          lines.add((
            tr('Data used'),
            total == null ? tr('Measuring…') : DataPoolOverlay.amount(total),
            false,
          ));
        case DataOverlayOptions.buffer:
          final ms = r.bufferedMs;
          if (ms != null) {
            lines.add((
              tr('Buffered'),
              tr('{seconds} s', {'seconds': (ms / 1000).toStringAsFixed(1)}),
              false,
            ));
          }
        case DataOverlayOptions.rebuffers:
          if (r.rebuffers case final n?) {
            lines.add((
              tr('Rebuffers'),
              DataPoolCard.rebuffersName(n, r.rebufferMs),
              false,
            ));
          }
        case DataOverlayOptions.video:
          if (r.video case final v?) lines.add((tr('Video'), v, false));
        case DataOverlayOptions.audio:
          if (r.audio case final a?) lines.add((tr('Audio'), a, false));
        case DataOverlayOptions.dropped:
          if (r.dropped case final d?) {
            lines.add((tr('Dropped frames'), '$d', false));
          }
        case DataOverlayOptions.reconnects:
          if (r.reconnects case final n?) {
            lines.add((tr('Reconnects'), '$n', false));
          }
      }
    }
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final r = reading;
    if (r == null || items.isEmpty) return const SizedBox.shrink();
    final lines = _lines(r);
    if (lines.isEmpty) return const SizedBox.shrink();
    final scale = this.size / 100;
    final size = (fontSize ??
            (MediaQuery.sizeOf(context).shortestSide < 500 ? 12.0 : 14.0)) *
        scale;
    final alpha = (100 - transparency) / 100;

    final shadows = alpha < 0.5
        ? const [Shadow(blurRadius: 3), Shadow(blurRadius: 1)]
        : null;
    TextStyle style(Color color, {bool bold = false}) => TextStyle(
          color: color,
          fontSize: size,
          height: 1.3,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          fontFeatures: const [FontFeature.tabularFigures()],
          shadows: GlassBlur.shadows(shadows),
        );
    final accent = Theme.of(context).colorScheme.primary;
    return RepaintBoundary(
      child: Container(
        padding:
            EdgeInsets.symmetric(horizontal: 10 * scale, vertical: 6 * scale),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: alpha),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            for (final (label, value, warn) in lines)
              TableRow(children: [
                Padding(
                  padding: EdgeInsets.only(right: 12 * scale),
                  child: Text(label, style: style(accent)),
                ),
                Text(value,
                    style: style(warn ? Colors.amber.shade400 : Colors.white,
                        bold: warn)),
              ]),
          ],
        ),
      ),
    );
  }
}

class AndroidDataPoolOverlay extends StatefulWidget {
  const AndroidDataPoolOverlay(
      {super.key,
      required this.controller,
      required this.items,
      required this.transparency,
      this.size = 100,
      this.fontSize,
      this.onDemand = false,
      this.fileSizeBytes});

  final VideoPlayerHdrController controller;
  final Set<String> items;
  final int transparency;
  final int size;

  final double? fontSize;

  final bool onDemand;
  final int? fileSizeBytes;

  static StreamReading read(
      StreamMeter meter, Map<Object?, Object?> m, VideoPlayerHdrValue value,
      {bool onDemand = false, int? fileSizeBytes}) {
    int? n(String key) => (m[key] as num?)?.toInt();
    final now = n('nowMs'), bytes = n('bytes');
    final buffered = n('bufferedMs');
    if (now != null && bytes != null) {
      meter.addBytes(now, bytes,
          bufferedMs: buffered,
          playing: value.isPlaying && !value.isBuffering,
          speed: (m['speed'] as num?)?.toDouble() ?? 1);
    }
    double? need;
    StreamNeedSource? source;
    final size = n('fileSizeBytes') ?? fileSizeBytes;
    final duration = value.duration;
    final declared = n('bitrate');
    if (onDemand &&
        size != null &&
        size > 0 &&
        duration > const Duration(seconds: 30)) {
      need = size * 8 * 1000 / duration.inMilliseconds;
      source = StreamNeedSource.file;
    } else if (meter.mediaBps case final measured?) {
      need = measured;
      source = StreamNeedSource.measured;
    } else if (declared != null && declared > 0) {
      need = declared.toDouble();
      source = StreamNeedSource.declared;
    }
    final w = n('width'), h = n('height');
    final declaredFps = (m['frameRate'] as num?)?.toDouble();
    final fps = declaredFps != null && declaredFps > 0
        ? declaredFps
        : (m['ptsFps'] as num?)?.toDouble();
    final videoParts = [
      if (w != null && h != null && w > 0 && h > 0) '$w×$h',
      if (fps != null && fps > 0)
        '${fps.toStringAsFixed(fps == fps.roundToDouble() ? 0 : 2)} fps',
      DataPoolOverlay.videoCodec(m['codecs'] as String?, m['mime'] as String?),
    ].whereType<String>().toList();
    final audioCodecs = m['audioCodecs'] as String?;
    final audioParts = [
      DataPoolCard.codecName(DataPoolCard.isAtmos(audioCodecs)
          ? audioCodecs
          : (m['audioMime'] as String?) ?? audioCodecs),
      DataPoolCard.channelsName(n('audioChannels')),
    ].whereType<String>().toList();
    final conns = n('readAheadConnections');
    return StreamReading(
      downloadBps: meter.downloadBps(),
      averageBps: meter.downloadBps(seconds: 30),
      meteredMs: meter.spanMs,
      totalBytes: bytes,
      needBps: need,
      needSource: source,

      idle: onDemand && m['loading'] == false,
      connections: m['readAheadOn'] == true ? conns : null,
      bufferedMs: buffered,
      video: videoParts.isEmpty ? null : videoParts.join(' · '),
      audio: audioParts.isEmpty ? null : audioParts.join(' · '),
      dropped: n('dropped'),
      reconnects: (n('reconnects') ?? 0) + (n('loadErrors') ?? 0),

      rebuffers: n('rebuffers'),
      rebufferMs: n('rebufferMs'),
    );
  }

  @override
  State<AndroidDataPoolOverlay> createState() => _AndroidDataPoolOverlayState();
}

class _AndroidDataPoolOverlayState extends State<AndroidDataPoolOverlay> {
  static const _stats = MethodChannel('vespertv/stats');
  final _meter = StreamMeter();
  StreamReading? _reading;
  Timer? _timer;
  int? _playerId;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  @override
  void didUpdateWidget(AndroidDataPoolOverlay old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      _meter.reset();
      _reading = null;
      _playerId = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final c = widget.controller;
    final id = SubtitleTracks.playerIdOf(c);
    Map<Object?, Object?>? m;
    try {
      m = await _stats
          .invokeMapMethod<Object?, Object?>('getStats', {'playerId': id});
    } catch (_) {

    }
    if (!mounted || widget.controller != c || m == null) return;
    if (id != _playerId) {
      _meter.reset();
      _playerId = id;
    }
    setState(() => _reading = AndroidDataPoolOverlay.read(_meter, m!, c.value,
        onDemand: widget.onDemand, fileSizeBytes: widget.fileSizeBytes));
  }

  @override
  Widget build(BuildContext context) => DataPoolOverlayPanel(
      reading: _reading,
      items: widget.items,
      transparency: widget.transparency,
      size: widget.size,
      fontSize: widget.fontSize);
}

class DesktopDataPoolOverlay extends StatefulWidget {
  const DesktopDataPoolOverlay(
      {super.key,
      required this.player,
      required this.items,
      required this.transparency,
      this.size = 100,
      this.fontSize,
      this.onDemand = false});

  final Player player;
  final Set<String> items;
  final int transparency;
  final int size;

  final double? fontSize;
  final bool onDemand;

  static StreamReading read(StreamMeter meter, Map<String, String> v, int nowMs,
      {bool playing = false,
      double rate = 1,
      bool onDemand = false,
      RebufferCount? rebuffers}) {
    double? d(String name) => double.tryParse(v[name] ?? '');
    int? i(String name) => d(name)?.round();
    final cache = d('demuxer-cache-duration');
    final buffered = cache == null ? null : (cache * 1000).round();
    final speed = d('cache-speed');
    if (speed != null) {
      meter.addSpeed(nowMs, speed,
          bufferedMs: buffered, playing: playing, speed: rate);
    }
    double? need;
    StreamNeedSource? source;
    final size = i('file-size'), duration = d('duration');
    final stream = (d('video-bitrate') ?? 0) + (d('audio-bitrate') ?? 0);
    if (onDemand &&
        size != null &&
        size > 0 &&
        duration != null &&
        duration > 30) {
      need = size * 8 / duration;
      source = StreamNeedSource.file;
    } else if (stream > 0) {
      need = stream;
      source = StreamNeedSource.measured;
    }
    final w = i('video-params/w'), h = i('video-params/h');
    final declaredFps = d('container-fps');
    final fps = declaredFps != null && declaredFps > 0
        ? declaredFps
        : d('estimated-vf-fps');
    final videoParts = [
      if (w != null && h != null && w > 0 && h > 0) '$w×$h',
      if (fps != null && fps > 0)
        '${fps.toStringAsFixed(fps == fps.roundToDouble() ? 0 : 2)} fps',
      DataPoolCard.codecName(v['video-format']),
    ].whereType<String>().where((p) => p.isNotEmpty).toList();
    final audioParts = [
      DataPoolCard.codecName(v['audio-codec-name']),
      DataPoolCard.channelsName(i('audio-params/channel-count')),
    ].whereType<String>().where((p) => p.isNotEmpty).toList();
    final drops = v.containsKey('frame-drop-count') ||
            v.containsKey('decoder-frame-drop-count')
        ? (i('frame-drop-count') ?? 0) + (i('decoder-frame-drop-count') ?? 0)
        : null;
    return StreamReading(
      downloadBps: meter.downloadBps(),
      averageBps: meter.downloadBps(seconds: 30),
      meteredMs: meter.spanMs,
      totalBytes: meter.totalBytes,
      needBps: need,
      needSource: source,
      idle: onDemand && v['demuxer-cache-idle'] == 'yes',
      bufferedMs: buffered,
      video: videoParts.isEmpty ? null : videoParts.join(' · '),
      audio: audioParts.isEmpty ? null : audioParts.join(' · '),
      dropped: drops,
      rebuffers: rebuffers?.count,
      rebufferMs: rebuffers?.stallMs,
    );
  }

  @override
  State<DesktopDataPoolOverlay> createState() => _DesktopDataPoolOverlayState();
}

class _DesktopDataPoolOverlayState extends State<DesktopDataPoolOverlay> {
  final _meter = StreamMeter();
  final _clock = Stopwatch()..start();
  StreamReading? _reading;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
  }

  @override
  void didUpdateWidget(DesktopDataPoolOverlay old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      _meter.reset();
      _reading = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<String> get _names => [
        'cache-speed',
        'demuxer-cache-duration',
        'demuxer-cache-idle',
        if (widget.items.contains(DataOverlayOptions.need) ||
            widget.items.contains(DataOverlayOptions.download)) ...[
          'video-bitrate',
          'audio-bitrate',
          if (widget.onDemand) ...['file-size', 'duration'],
        ],
        if (widget.items.contains(DataOverlayOptions.video)) ...[
          'video-params/w',
          'video-params/h',
          'container-fps',
          'estimated-vf-fps',
          'video-format',
        ],
        if (widget.items.contains(DataOverlayOptions.audio)) ...[
          'audio-codec-name',
          'audio-params/channel-count',
        ],
        if (widget.items.contains(DataOverlayOptions.dropped)) ...[
          'frame-drop-count',
          'decoder-frame-drop-count',
        ],
      ];

  Future<void> _poll() async {
    if (_busy) return;
    final native = widget.player.platform;

    if (native is AetherPlayer) {
      final state = widget.player.state;
      setState(() => _reading = DesktopDataPoolOverlay.read(
          _meter,
          DesktopStreamStats.aetherValues(widget.player, native),
          _clock.elapsedMilliseconds,
          playing: state.playing && !state.buffering,
          rate: state.rate,
          onDemand: widget.onDemand,
          rebuffers: RebufferCount.of(widget.player)));
      return;
    }
    if (native is! NativePlayer) return;
    _busy = true;
    final values = <String, String>{};
    try {
      for (final name in _names) {
        try {
          values[name] = (await native.getProperty(name)).trim();
        } catch (_) {

        }
      }
    } finally {
      _busy = false;
    }
    if (!mounted || widget.player.platform != native) return;
    final state = widget.player.state;
    setState(() => _reading = DesktopDataPoolOverlay.read(
        _meter, values, _clock.elapsedMilliseconds,
        playing: state.playing && !state.buffering,
        rate: state.rate,
        onDemand: widget.onDemand,
        rebuffers: RebufferCount.of(widget.player)));
  }

  @override
  Widget build(BuildContext context) => DataPoolOverlayPanel(
      reading: _reading,
      items: widget.items,
      transparency: widget.transparency,
      size: widget.size,
      fontSize: widget.fontSize);
}

class MultiviewStreamInfo extends StatelessWidget {
  const MultiviewStreamInfo(
      {super.key,
      required this.corner,
      required this.builder,
      this.bottomInset = 0});

  final String corner;
  final Widget Function(double fontSize) builder;

  final double bottomInset;

  static const barLift = 96.0;

  static double fontSizeFor(double screenHeight) =>
      ((screenHeight / 24).clamp(9.0, 14.0) * 2).round() / 2;

  static EdgeInsets paddingFor(String corner, {double bottomInset = 0}) {
    final top = DataOverlayOptions.isTop(corner);
    final left = DataOverlayOptions.isLeft(corner);
    return EdgeInsets.fromLTRB(
        6, top ? 28 : 6, 6, top ? 6 : (left ? 6 : 34) + bottomInset);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (!box.hasBoundedWidth || !box.hasBoundedHeight) {
          return const SizedBox.shrink();
        }
        final padding = paddingFor(corner, bottomInset: bottomInset);
        final room = padding.deflateSize(box.biggest);
        if (room.width < 40 || room.height < 16) {
          return const SizedBox.shrink();
        }
        final align = DataOverlayOptions.alignmentOf(corner);
        return IgnorePointer(
          child: ExcludeFocus(
            child: Padding(
              padding: padding,
              child: Align(
                alignment: align,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: room.width, maxHeight: room.height),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: align,
                    child: builder(fontSizeFor(box.maxHeight)),
                  ),
                ),
              ),
            ),
          ),
        );
      });
}
