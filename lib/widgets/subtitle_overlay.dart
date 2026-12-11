import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../services/app_preferences.dart';
import '../services/playback_service.dart';
import '../services/storage_service.dart';
import '../services/subtitle_tracks.dart';

class SubtitleOverlay extends StatefulWidget {
  const SubtitleOverlay({super.key, required this.controller});

  final VideoPlayerHdrController controller;

  @override
  State<SubtitleOverlay> createState() => _SubtitleOverlayState();
}

class _SubtitleOverlayState extends State<SubtitleOverlay> {
  StreamSubscription<SubtitleCueEvent>? _sub;
  String _cue = '';
  List<SubtitleImage> _images = const [];
  bool _closedCaptions = false;
  Timer? _pendingClear;

  static const _blankGrace = Duration(seconds: 1);

  int get _playerId => SubtitleTracks.playerIdOf(widget.controller);

  @override
  void initState() {
    super.initState();
    _sub = SubtitleTracks.cues.listen(_onCue);
    SubtitleTracks.externalFor.addListener(_onExternalChanged);
    _applySeriesChoice();
  }

  @override
  void didUpdateWidget(SubtitleOverlay old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      _pendingClear?.cancel();
      _pendingClear = null;
      _cue = '';
      _images = const [];
      _closedCaptions = false;
      _applySeriesChoice();
    }
  }

  void _onExternalChanged() {
    if (SubtitleTracks.externalFor.value != _playerId) return;
    _clear();
  }

  void _clear() {
    _pendingClear?.cancel();
    _pendingClear = null;
    if (mounted) {
      setState(() {
        _cue = '';
        _images = const [];
        _closedCaptions = false;
      });
    }
  }

  void _onCue(SubtitleCueEvent event) {
    if (!mounted || event.playerId != _playerId) return;
    if (event.reset || !event.enabled) {
      _clear();
      return;
    }
    if (SubtitleTracks.externalFor.value == _playerId) return;
    if (event.images.isNotEmpty || _images.isNotEmpty) {

      _pendingClear?.cancel();
      _pendingClear = null;
      setState(() {
        _images = event.images;
        _cue = '';
      });
      if (event.images.isNotEmpty) return;
    }
    final text = event.text.replaceAll(_tags, '').trim();
    if (text.isEmpty &&
        event.closedCaptions &&
        _cue.isNotEmpty &&
        _closedCaptions) {

      _pendingClear ??= Timer(_blankGrace, _clear);
      return;
    }
    _pendingClear?.cancel();
    _pendingClear = null;
    if (text != _cue || event.closedCaptions != _closedCaptions) {
      setState(() {
        _cue = text;
        _closedCaptions = event.closedCaptions;
      });
    }
  }

  void _applySeriesChoice() {
    final playback = context.read<PlaybackService>();
    final channel = playback.currentChannel;
    final controller = widget.controller;
    if (channel == null) return;
    final storage = context.read<StorageService>();
    final viewer = storage.getActiveViewerId();
    bool current() =>
        mounted &&
        widget.controller == controller &&
        playback.controller == controller &&
        storage.getActiveViewerId() == viewer;
    unawaited(() async {
      await playback.initFuture;
      if (!current()) return;
      await SubtitleTracks.applyForSeries(storage, channel, controller,
          isCurrent: current);
    }()
        .catchError((Object _) {}));
  }

  @override
  void dispose() {
    _sub?.cancel();
    _pendingClear?.cancel();
    SubtitleTracks.externalFor.removeListener(_onExternalChanged);
    super.dispose();
  }

  static final _tags = RegExp(r'<[^>]+>|\{\\[^}]*\}');

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int?>(
      valueListenable: SubtitleTracks.externalFor,
      builder: (context, external, _) {
        if (external != _playerId) {
          if (_images.isNotEmpty) return _pictures(context);
          return _box(context, _cue);
        }
        return ValueListenableBuilder<VideoPlayerHdrValue>(
          valueListenable: widget.controller,
          builder: (context, value, _) => _box(context, value.caption.text),
        );
      },
    );
  }

  Widget _pictures(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final scale = context.watch<AppPreferences>().subtitleScale;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final image in _images)
          Align(
            alignment: Alignment(image.centre * 2 - 1, 0),
            child: Image.memory(
              image.png,
              width: (width * (image.size ?? image.width / 1920) * scale)
                  .clamp(1.0, width),
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
            ),
          ),
      ],
    );
  }

  Widget _box(BuildContext context, String raw) {
    final text = raw.replaceAll(_tags, '').trim();
    if (text.isEmpty) return const SizedBox.shrink();
    final size = MediaQuery.sizeOf(context);
    final prefs = context.watch<AppPreferences>();
    final scale = prefs.subtitleScale;

    final look = prefs.subtitleStyle;
    final caption = Text(
      text,
      textAlign: TextAlign.center,

      softWrap: !_closedCaptions,
      style: look.apply(TextStyle(
        fontSize: (size.shortestSide / 22).clamp(16.0, 30.0) * scale,
        fontWeight: FontWeight.w600,
        height: 1.25,
      )),
    );
    return Center(
      child: Container(
        constraints: BoxConstraints(
            maxWidth: size.width * (_closedCaptions ? 0.9 : 0.8)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: look.boxColour,
          borderRadius: BorderRadius.circular(6),
        ),

        child: _closedCaptions
            ? FittedBox(fit: BoxFit.scaleDown, child: caption)
            : caption,
      ),
    );
  }
}
