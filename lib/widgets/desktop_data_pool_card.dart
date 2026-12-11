import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/media_file_info.dart';
import '../services/aether/aether_player.dart';
import '../services/desktop_audio.dart';
import '../services/rebuffer_count.dart';
import 'data_pool_card.dart';
import '../utils/desktop_platform.dart' show isAppleTv;

class DesktopDataPoolCard extends StatefulWidget {
  const DesktopDataPoolCard(
      {super.key, required this.player, required this.channel, this.since});

  final Player player;
  final Channel channel;

  final DateTime? since;

  @override
  State<DesktopDataPoolCard> createState() => _DesktopDataPoolCardState();
}

class DesktopStreamStats {
  const DesktopStreamStats(this.values);

  static const names = [
    'video-params/w',
    'video-params/h',
    'video-params/gamma',
    'video-format',
    'container-fps',
    'estimated-vf-fps',
    'video-bitrate',
    'audio-bitrate',
    'audio-codec-name',
    'audio-params/channel-count',
    'audio-params/samplerate',
    'demuxer-cache-duration',
    'frame-drop-count',
    'decoder-frame-drop-count',
    'file-format',
    'hwdec-current',
    'file-size',

    'current-ao',
    'audio-out-params/channel-count',
  ];

  final Map<String, String> values;

  String operator [](String name) => values[name] ?? '';

  int? integer(String name) => int.tryParse(this[name]);
  double? decimal(String name) => double.tryParse(this[name]);

  static Future<DesktopStreamStats> read(Player player) async {
    final native = player.platform;
    final values = <String, String>{};
    if (native is NativePlayer) {
      for (final name in names) {
        try {
          values[name] = (await native.getProperty(name)).trim();
        } catch (_) {

        }
      }
    } else if (native is AetherPlayer) {
      values.addAll(aetherValues(player, native));
    }
    return DesktopStreamStats(values);
  }

  static Map<String, String> aetherValues(Player player, AetherPlayer aether) {
    final info = aether.info.value;
    final tele = aether.telemetry.value;
    final state = player.state;
    final audio = state.track.audio;
    final ahead = state.buffer - state.position;
    String mbps(double? v) => v == null ? '' : '${(v * 1000000).round()}';
    String n(num? v) => v == null ? '' : '$v';
    final decoder = info?.videoDecoder ?? '';
    return {
      'video-params/w': n(info?.width),
      'video-params/h': n(info?.height),
      'video-params/gamma': switch (info?.format) {
        null => '',
        'hlg' => 'hlg',
        'hdr10' || 'hdr10Plus' || 'dolbyVision' => 'pq',
        _ => 'bt.1886',
      },
      'vesper-dynamic-range': info?.dynamicRangeLabel ?? '',
      'video-format': info?.codec ?? '',
      'container-fps': n(info?.fps),

      'video-bitrate': tele?.averageMbps != null
          ? mbps(tele!.averageMbps)
          : n(info?.bitrate),
      'cache-speed': tele?.networkMbps == null
          ? ''
          : '${(tele!.networkMbps! * 1000000 / 8).round()}',
      'frame-drop-count': n(tele?.droppedFrames),

      'audio-codec-name': _aetherAudioCodec(aether, audio),
      'audio-params/channel-count':
          n(aether.bridgedChannels ?? audio.channelscount),
      'demuxer-cache-duration': tele?.bufferSeconds != null
          ? tele!.bufferSeconds!.toStringAsFixed(1)
          : ahead.isNegative
              ? ''
              : (ahead.inMilliseconds / 1000).toStringAsFixed(1),
      'file-format': info?.container ?? '',
      'hwdec-current': decoder.isEmpty
          ? ''
          : decoder.contains('HW') || decoder.contains('VideoToolbox')
              ? 'videotoolbox'
              : 'no',
      'current-ao': switch (aether.audioPath) {
        final path? => 'AetherEngine · $path',
        null =>
          'AetherEngine${info == null || info.audioDelivery.isEmpty ? '' : ' (${info.audioDelivery})'}',
      },
    };
  }

  static String _aetherAudioCodec(AetherPlayer aether, AudioTrack audio) {
    final codec = audio.codec ?? '';
    final c = codec.toLowerCase();
    if (aether.atmosReaches(audio.id)) {
      if (c.contains('truehd')) return 'truehd-atmos';
      if (c.contains('eac3') || c.contains('ec-3')) return 'eac3-joc';
    } else if (aether.bridgedChannels != null) {
      return 'eac3';
    }
    return codec;
  }

  String get container {
    final f = this['file-format'].toLowerCase();
    if (f.contains('hls') || f.contains('applehttp')) return 'HLS';
    if (f.contains('dash')) return 'DASH';
    if (f.contains('mpegts')) return 'MPEG-TS';
    if (f.contains('matroska')) return 'MKV';
    if (f.contains('mp4') || f.contains('mov')) return 'MP4';
    return f.isEmpty ? tr('Direct stream') : f.split(',').first.toUpperCase();
  }

  String? get hdr => this['vesper-dynamic-range'].isNotEmpty

      ? this['vesper-dynamic-range']
      : switch (this['video-params/gamma'].toLowerCase()) {
          '' => null,
          'pq' => 'HDR10',
          'hlg' => 'HLG',
          _ => 'SDR',
        };

  String? get decoder {
    final hw = this['hwdec-current'];
    if (this['video-format'].isEmpty) return null;
    return hw.isEmpty || hw == 'no'
        ? tr('Software')
        : tr('Hardware ({api})', {'api': hw});
  }
}

class _DesktopDataPoolCardState extends State<DesktopDataPoolCard> {
  DesktopStreamStats? _stats;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final stats = await DesktopStreamStats.read(widget.player);
    if (mounted) setState(() => _stats = stats);
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    const row = DataPoolFrame.row;
    if (s == null) return const DataPoolFrame(read: false, left: [], right: []);
    final notReported = tr('Not reported by the stream');
    final player = widget.player;
    final w = s.integer('video-params/w'), h = s.integer('video-params/h');
    final declaredFps = s.decimal('container-fps');
    final measuredFps = s.decimal('estimated-vf-fps');
    final videoParts = [
      if (w != null && h != null) '$w×$h',
      if (declaredFps != null && declaredFps > 0)
        '${declaredFps.toStringAsFixed(2)} fps'
      else if (measuredFps != null && measuredFps > 0)
        '${measuredFps.toStringAsFixed(2)} fps ${tr('(measured)')}',
      DataPoolCard.codecName(s['video-format']),
    ].whereType<String>().where((p) => p.isNotEmpty).toList();
    final sampleRate = s.integer('audio-params/samplerate');
    final audioParts = [
      DataPoolCard.codecName(s['audio-codec-name']),
      DataPoolCard.channelsName(s.integer('audio-params/channel-count')),
      if (sampleRate != null && sampleRate > 0)
        '${(sampleRate / 1000).toStringAsFixed(sampleRate % 1000 == 0 ? 0 : 1)} kHz',
      DataPoolCard.rateName(s.integer('audio-bitrate')),
    ].whereType<String>().where((p) => p.isNotEmpty).toList();
    final heights = {
      for (final t in player.state.tracks.video)
        if ((t.h ?? 0) > 0) t.h!
    }.toList()
      ..sort((a, b) => b.compareTo(a));
    final audioTracks = DesktopAudio.tracksOf(player);
    final languages = {
      for (final t in audioTracks)
        if ((t.language ?? '').isNotEmpty && t.language != 'und')
          t.language!.toUpperCase()
    };
    final dropped = (s.integer('frame-drop-count') ?? 0) +
        (s.integer('decoder-frame-drop-count') ?? 0);
    final cache = s.decimal('demuxer-cache-duration');
    final onDemand = !widget.channel.isLive;
    final fileSize =
        onDemand ? MediaFileInfo.formatSize(s.integer('file-size')) : null;
    final https = widget.channel.url.toLowerCase().startsWith('https');
    final since = widget.since;
    return DataPoolFrame(
      read: true,
      left: [
        row(tr('Video'),
            videoParts.isEmpty ? notReported : videoParts.join(' · ')),
        row(
            tr('Stream bitrate'),
            DataPoolCard.rateName(s.integer('video-bitrate')) == null
                ? notReported
                : '${DataPoolCard.rateName(s.integer('video-bitrate'))} '
                    '${tr('(measured)')}'),
        if (s['frame-drop-count'].isNotEmpty ||
            s['decoder-frame-drop-count'].isNotEmpty)
          row(tr('Dropped frames'), '$dropped'),
        if (w != null && h != null && w > 0 && h > 0)
          row(tr('Picture'),
              '$w×$h · ${DataPoolCard.aspectName(Size(w.toDouble(), h.toDouble()))}'),
        if (s.hdr != null) row(tr('Video HDR'), s.hdr!),
        if (s.decoder != null) row(tr('Decoder'), s.decoder!),
        row(
            tr('Quality variants'),
            heights.length > 1
                ? heights.map((h) => '${h}p').join(' · ')
                : tr('One (not adaptive)')),
      ],
      right: [
        row(tr('Audio'),
            audioParts.isEmpty ? notReported : audioParts.join(' · ')),

        if (isAppleTv && s.integer('audio-out-params/channel-count') != null)
          row(
              tr('Sound out'),
              [
                DataPoolCard.channelsName(
                    s.integer('audio-out-params/channel-count')),
                if (s['current-ao'].isNotEmpty) s['current-ao'],
              ].whereType<String>().join(' · ')),
        if (audioTracks.length > 1)
          row(
              tr('Audio tracks'),
              languages.isEmpty
                  ? '${audioTracks.length}'
                  : '${audioTracks.length} · ${languages.join(', ')}'),
        if (onDemand)
          row(tr('File size'), fileSize ?? tr('File size unavailable')),
        row(tr('Stream'), '${s.container} · ${https ? 'HTTPS' : 'HTTP'}'),
        row(
            tr('Buffered'),
            cache == null
                ? notReported
                : tr('{seconds} s', {'seconds': cache.toStringAsFixed(1)})),

        if (RebufferCount.of(player) case final r?)
          row(tr('Rebuffers'), DataPoolCard.rebuffersName(r.count, r.stallMs)),
        row(
            tr('State'),
            player.state.buffering
                ? tr('Buffering…')
                : player.state.playing
                    ? tr('Playing for {time}', {
                        'time': DataPoolCard.clockName(onDemand || since == null
                            ? player.state.position
                            : DateTime.now().difference(since))
                      })
                    : tr('Paused')),
      ],
    );
  }
}
