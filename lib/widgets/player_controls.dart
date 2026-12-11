import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';
import 'player_options_order.dart';
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../models/channel.dart';
import '../models/epg_program.dart';
import '../services/app_preferences.dart';
import '../services/epg_service.dart';
import '../services/display_match.dart';
import '../services/playback_service.dart';
import '../services/playlist_manager.dart';
import '../services/addon_service.dart';
import '../services/storage_service.dart';
import '../services/subtitle_delay.dart';
import '../services/subtitle_tracks.dart';
import '../utils/subtitle_style.dart';
import '../services/audio_track_preferences.dart';
import '../services/catchup_session.dart';
import '../services/tuliprox.dart';
import '../services/vod_buffering.dart';
import '../utils/time_format.dart';
import '../utils/video_quality.dart';
import 'audio_delay_adjuster.dart';
import 'subtitle_delay_adjuster.dart';
import 'data_pool_card.dart';
import 'epg_guide.dart';
import 'guide_updating_cue.dart';
import 'gold_tag.dart';
import 'hold_to_activate.dart';
import 'live_buffer_picker.dart';
import 'native_video_hole.dart';
import 'rec_cue.dart';
import 'player_bar_title.dart';
import 'tv_menu_tile.dart';
import '../l10n/l10n.dart';
import 'radio_screen.dart';
import '../utils/app_store.dart';
import '../utils/scrub_steps.dart';
import '../utils/skip_step.dart';
import 'skip_step_picker.dart';
import 'sleep_timer_picker.dart';
import 'player_pill.dart';
import '../services/live_timeshift.dart';
import '../services/playback_speed.dart';
import '../utils/video_fit.dart';
import 'speed_picker.dart';

class VideoPlayerPane extends StatelessWidget {
  const VideoPlayerPane(
      {super.key,
      this.showEpgBar = true,
      this.showControls = true,
      this.fit = VideoFit.fit,
      this.showBadges = false,
      this.fullScreen = false,
      this.switchButtonFocusNode});

  final bool fullScreen;

  final bool showBadges;

  final VideoFit fit;

  final bool showEpgBar;

  final bool showControls;

  final FocusNode? switchButtonFocusNode;

  Widget _fit(double ratio, Widget child) => LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final h = c.maxHeight;
          if (!w.isFinite || !h.isFinite || h == 0) return child;
          final size = fit.sizeIn(Size(w, h), ratio);
          return OverflowBox(
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: SizedBox.fromSize(size: size, child: child),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final playback = context.watch<PlaybackService>();
    final channel = playback.currentChannel;
    final controller = playback.controller;

    if (controller == null && playback.switching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (channel == null || controller == null) {

      return Center(
          child: Padding(
        padding: const EdgeInsets.all(16),
        child: Text(playback.error ?? tr('Select a channel to start watching'),
            textAlign: TextAlign.center),
      ));
    }

    if (playback.error != null) {

      final channelLink =
          context.watch<PlaylistManager>().channelLinkFor(channel);
      final linkedChannel = channelLink == null
          ? null
          : context.read<PlaylistManager>().resolveChannelLink(channelLink);

      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 1000),
          padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(friendlyPlaybackError(playback.error!),
                  textAlign: TextAlign.center),
              if (linkedChannel != null) ...[
                const SizedBox(height: 16),
                _SwitchToLinkedChannelButton(
                  focusNode: switchButtonFocusNode,
                  label: tr('Switch to {p}: {name}', {
                    'p': context
                        .read<PlaylistManager>()
                        .playlistNameFor(linkedChannel.playlistId),
                    'name': linkedChannel.name
                  }),
                  onPressed: () =>
                      context.read<PlaybackService>().play(linkedChannel),
                ),
              ],
              const SizedBox(height: 12),

              Text(tr('Technical details'),
                  style: const TextStyle(fontSize: 12, color: Colors.white70)),
              const SizedBox(height: 4),
              Text(
                playback.error!,
                textAlign: TextAlign.center,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Colors.white54),
              ),
            ],
          ),
        ),
      );
    }

    return FutureBuilder<void>(
      future: playback.initFuture,
      builder: (context, snapshot) {
        if (!controller.value.isInitialized) {
          return const Center(child: CircularProgressIndicator());
        }

        return Column(
          children: [

            if (showEpgBar) EpgGuide(channelId: channel.epgId),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [

                  _fit(
                    controller.value.aspectRatio == 0
                        ? 16 / 9
                        : controller.value.aspectRatio,
                    AspectRatio(
                      aspectRatio: controller.value.aspectRatio == 0
                          ? 16 / 9
                          : controller.value.aspectRatio,

                      child: PlaybackService.drawsNativeSurface(controller)
                          ? NativeVideoHole(
                              // ignore: invalid_use_of_visible_for_testing_member
                              playerId: controller.playerId,
                              key: ObjectKey(controller))
                          : VideoPlayerHdr(controller,
                              key: ObjectKey(controller)),
                    ),
                  ),

                  Positioned.fill(
                    child: RadioLayer(
                      controller: controller,
                      channel: playback.liveChannel ?? channel,
                      full: fullScreen,
                      showGuide: playback.catchup == null,
                    ),
                  ),
                  if (playback.reconnectStatus != null)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 28, vertical: 22),
                        decoration: RefinedFinish.decorate(
                            context,
                            BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              borderRadius: BorderRadius.circular(16),
                            )),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                                width: 28,
                                height: 28,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2)),
                            const SizedBox(height: 16),
                            Text(playback.reconnectStatus!,
                                textAlign: TextAlign.center),
                          ],
                        ),
                      ),
                    ),
                  if (showBadges)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IgnorePointer(
                          child: _QualityBadge(controller: controller)),
                    ),
                  if (showControls)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: PlayerControls(
                        controller: controller,
                        title: channel.name,

                        channelId: channel.epgId,
                        isLive: channel.isLive,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SwitchToLinkedChannelButton extends StatefulWidget {
  const _SwitchToLinkedChannelButton(
      {required this.label, required this.onPressed, this.focusNode});

  final String label;
  final VoidCallback onPressed;
  final FocusNode? focusNode;

  @override
  State<_SwitchToLinkedChannelButton> createState() =>
      _SwitchToLinkedChannelButtonState();
}

class _SwitchToLinkedChannelButtonState
    extends State<_SwitchToLinkedChannelButton> {
  FocusNode? _ownedFocusNode;
  FocusNode get _focusNode =>
      widget.focusNode ??
      (_ownedFocusNode ??= FocusNode(debugLabel: 'switch-to-linked-channel'));

  @override
  void initState() {
    super.initState();
    if (widget.focusNode != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => widget.focusNode!.requestFocus());
    }
  }

  @override
  void dispose() {
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      focusNode: _focusNode,
      icon: const Icon(Icons.swap_horiz),
      label: Text(widget.label),
      onPressed: widget.onPressed,
    );
  }
}

String friendlyPlaybackError(String raw) {

  final reason = tuliproxReasonOf(raw);
  final said = reason == null ? null : tuliproxFallbackMessage(reason);
  if (said != null) return said;

  if (raw.contains('[UNSUPPORTED_VIDEO: video/dolby-vision')) {
    return tr(
        "This is a Dolby Vision video, and this device can't play this kind of Dolby Vision. Pick a version without DV (HDR10 or SDR) if your source has one.");
  }

  if (raw.contains('[RESTART_LOOP')) {
    return tr(
        'This stream kept dropping and restarting, so playback was stopped. Try the channel again in a moment, or pick another one.');
  }

  if (raw.contains('ERROR_CODE_DRM_')) {
    return tr(
        "This channel is protected (DRM) and couldn't be unlocked. The keys in your playlist may be out of date, or this device can't play this kind of protection.");
  }
  if (isDecoderPlaybackError(raw)) {
    return tr(
        'This device\'s video decoder couldn\'t play this stream — likely 4K HDR (HEVC 10-bit). If your provider offers an HD (non-4K) version of this channel or title, try that. If another app plays this stream on this device, please report it with a photo of the technical details below.');
  }

  final reply = RegExp(r'\[SOURCE_REPLY:(\w+)[^\]]*\] ?(.*)').firstMatch(raw);
  if (reply != null) {

    if (reply[1] == 'empty') {
      return tr(
          'The server sent an empty answer instead of the video. This channel may only play in its own country.');
    }
    if (reply[1] == 'binary') {
      return tr(
          'This file\'s format can\'t be played here. Try another stream (an MKV or MP4 one).');
    }
    final said = reply[2]?.trim() ?? '';
    return [
      tr('Your source sent a message instead of the video:'),
      if (said.isNotEmpty) '"$said"',
      appStoreBuild
          ? tr(
              'Check your source (plan limits, active downloads), or pick another stream.')
          : tr(
              'Check your source or debrid account (plan limits, active downloads), or pick another stream.'),
    ].join('\n');
  }
  final status = httpStatusFromPlaybackError(raw);
  if (status != null) {
    final hint = status >= 500
        ? tr('The provider\'s server had a problem. Try again in a moment.')
        : status == 401 || status == 403
            ? tr(
                'The provider refused the stream: check that your account is active and not already in use on another device.')
            : status == 404 || status == 410
                ? tr(
                    'The provider has no stream at this address: the channel or title may have been removed.')
                : tr('The provider rejected the request.');
    return '${tr('Server error {code}', {'code': '$status'})}\n$hint';
  }
  if (_isDnsLookupFailure(raw)) {
    return tr(
        'Couldn\'t find the provider\'s server address. Check your internet connection or DNS settings, or try again later.');
  }
  if (raw.contains('ERROR_CODE_IO_NETWORK_CONNECTION_FAILED') ||
      raw.contains('ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT')) {
    return tr(
        'Couldn\'t reach the provider\'s server. Check your internet connection, or the server may be down.');
  }

  final code = RegExp(r'\[(ERROR_CODE_\w+)\]').firstMatch(raw)?.group(1);
  return tr('Playback error:\n{raw}', {'raw': code ?? tr('unknown error')});
}

bool _isDnsLookupFailure(String raw) {
  final lower = raw.toLowerCase();
  return lower.contains('unknownhostexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('unable to resolve host') ||
      lower.contains('no address associated with hostname') ||
      lower.contains('getaddrinfo failed') ||
      lower.contains('eai_noname') ||
      lower.contains('name or service not known') ||
      lower.contains('nodename nor servname');
}

double playerMenuAlpha(double base, int transparency) {
  const d = AppPreferences.defaultPlayerMenuTransparency;
  final t = transparency.clamp(0, 100);
  if (t <= d) return base + (1 - base) * (d - t) / d;
  return base * (100 - t) / (100 - d);
}

Color playerMenuColor(Color c, int transparency) =>
    c.withValues(alpha: playerMenuAlpha(c.a, transparency));

int playerBarTransparency(BuildContext context) {
  try {
    return context.select<AppPreferences, int>((p) => p.playerBarTransparency);
  } on ProviderNotFoundException {
    return AppPreferences.defaultPlayerMenuTransparency;
  }
}

int playerOptionsTransparency(BuildContext context) {
  try {
    return context
        .select<AppPreferences, int>((p) => p.playerOptionsTransparency);
  } on ProviderNotFoundException {
    return AppPreferences.defaultPlayerMenuTransparency;
  }
}

void _seekOn(PlaybackService? playback, VideoPlayerHdrController controller,
    Duration to) {
  if (playback != null && playback.controller == controller) {
    unawaited(playback.seekPlayer(controller, to));
  } else {
    unawaited(controller.seekTo(to));
  }
}

class PlayerControls extends StatelessWidget {
  const PlayerControls({
    super.key,
    required this.controller,
    required this.title,
    required this.channelId,
    required this.isLive,
    this.isFavorite,
    this.onToggleFavorite,
    this.onPrevious,
    this.onNext,
    this.onActivity,
    this.linkedChannel,
    this.channel,
    this.showMore = false,
    this.onToggleMore,
    this.onOpenMultiview,
    this.onStreamInfo,
    this.onToggleDataOverlay,
    this.dataOverlayShown = true,
    this.onGameStats,
    this.onPlayOnTv,
    this.playFocusNode,
    this.showActions = true,
    this.optionsRow = false,
    this.leadingOptions = const [],
    this.trailingOptions = const [],
    this.insetForSystemBars = false,
    this.touchLayout = false,
    this.active = true,
    this.liveInfoBar = false,
    this.infoBarButtons = false,
    this.onSchedule,
  });

  final bool liveInfoBar;

  final bool infoBarButtons;

  final VoidCallback? onSchedule;

  final bool active;

  ValueListenable<VideoPlayerHdrValue> get _value =>
      active ? controller : _Still(controller.value);

  final bool touchLayout;

  final bool insetForSystemBars;

  final VideoPlayerHdrController controller;
  final String title;

  final String channelId;

  final bool isLive;

  final bool? isFavorite;
  final VoidCallback? onToggleFavorite;

  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  final VoidCallback? onActivity;

  final Channel? linkedChannel;

  final Channel? channel;

  final bool showMore;

  final VoidCallback? onToggleMore;

  final VoidCallback? onOpenMultiview;

  final VoidCallback? onStreamInfo;

  final VoidCallback? onToggleDataOverlay;
  final bool dataOverlayShown;

  final VoidCallback? onGameStats;

  final VoidCallback? onPlayOnTv;

  final FocusNode? playFocusNode;

  final bool showActions;

  final bool optionsRow;

  final List<PlayerOption> leadingOptions;
  final List<PlayerOption> trailingOptions;

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = d.inHours;
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  List<Widget> _actionButtons(
          BuildContext context, PlaybackService? playback) =>
      [for (final (_, tile) in _actionTiles(context, playback)) tile];

  List<(String, Widget)> _actionTiles(
      BuildContext context, PlaybackService? playback) {
    int? audioDelay;
    try {
      audioDelay = context.watch<AppPreferences>().audioDelayMs;
    } on ProviderNotFoundException {
      audioDelay = null;
    }
    return [
      if (isLive && channel != null)
        (
          'recall',
          LabeledIconButton(
            icon: Icons.history,
            label: tr('Recall — go back to a recent channel'),
            shortLabel: tr('Recent'),
            onPressed: () {
              onActivity?.call();
              showRecallPicker(context, channel!);
            },
          )
        ),

      if (isLive && channel != null && channel!.hasCatchup)
        (
          'start_over',
          LabeledIconButton(
            icon: Icons.restart_alt,
            label: tr('Watch from the start'),
            shortLabel: tr('Start over'),
            onPressed: () {
              onActivity?.call();
              final now =
                  context.read<EpgService>().getCurrentProgram(channel!.epgId);
              if (now != null) {
                playback?.playCatchup(channel!, now.start);
              }
            },
          )
        ),

      if (isLive && channel != null)
        (
          'reload',
          LabeledIconButton(
            icon: Icons.refresh,
            label: tr('Reload channel'),
            shortLabel: tr('Reload'),
            onPressed: () {
              onActivity?.call();
              context.read<PlaybackService>().reloadCurrentChannel();
            },
          )
        ),

      (
        'audio',
        _AudioTrackButton(
            key: ValueKey(Object.hash('audio', controller, channel?.id)),
            controller: controller)
      ),
      (
        'subtitles',
        _SubtitleButton(
            key: ValueKey(Object.hash('subs', controller, channel?.id)),
            controller: controller)
      ),

      (
        'audio_sync',
        LabeledIconButton(
          icon: Icons.av_timer,
          label: tr('Audio sync'),
          detail: audioDelay == null || audioDelay == 0
              ? null
              : '${audioDelay > 0 ? '+' : '-'}${audioDelay.abs()} ms',
          onPressed: () {
            onActivity?.call();
            showAudioDelayAdjuster(context);
          },
        )
      ),

      if (channel != null)
        (
          'subtitle_sync',
          _SubtitleSyncButton(
              key: ValueKey(Object.hash('subsync', controller, channel?.id)),
              controller: controller,
              channel: channel!,
              onActivity: onActivity)
        ),

      if (!isLive || playback?.catchup != null || LiveTimeshift.minutes > 0)
        (
          'skip_step',
          LabeledIconButton(
            icon: Icons.fast_forward_outlined,
            label: tr('Skip buttons'),
            shortLabel: tr('Skip'),
            onPressed: () {
              onActivity?.call();
              showSkipStepPicker(context);
            },
          )
        ),

      if (playback != null &&
          playback.controller == controller &&
          PlaybackSpeed.offeredFor(playback.currentChannel))
        (
          'speed',
          LabeledIconButton(
            icon: Icons.slow_motion_video,
            label: tr('Speed'),
            detail: PlaybackSpeed.label(playback.speed),
            onPressed: () async {
              onActivity?.call();
              final picked = await showSpeedPicker(context, playback.speed);
              if (picked != null) await playback.setSpeed(picked);
            },
          )
        ),

      (
        'sleep',
        SleepTimerLabel(
          builder: (context, left) => LabeledIconButton(
            icon: left == null ? Icons.bedtime_outlined : Icons.bedtime,
            label: tr('Sleep timer'),
            shortLabel: sleepTimerTileLabel(left),
            onPressed: () {
              onActivity?.call();
              final live = channel;
              showSleepTimerPicker(context,
                  programmeEnd: isLive && live != null
                      ? context
                          .read<EpgService>()
                          .getCurrentProgram(live.epgId)
                          ?.stop
                      : null);
            },
          ),
        )
      ),

      if (isLive && channel != null)
        (
          'buffer',
          _LiveBufferButton(
            controller: controller,
            channel: channel!,
            ownsPlayer: playback?.controller == controller,
            onActivity: onActivity,
          )
        ),
      if (linkedChannel != null)
        ('linked', _LinkedChannelButton(linkedChannel: linkedChannel!)),
      if (onOpenMultiview != null)
        (
          'multiview',
          LabeledIconButton(
            icon: Icons.grid_view,
            label: tr('Open in Multiview'),
            shortLabel: tr('Multiview'),
            onPressed: () {
              onActivity?.call();
              onOpenMultiview!();
            },
          )
        ),
    ];
  }

  Widget _buildOptionsRow(BuildContext context) {
    PlaybackService? playback;
    try {
      playback = context.watch<PlaybackService>();
    } on ProviderNotFoundException {
      playback = null;
    }
    final inset = insetForSystemBars
        ? MediaQuery.viewPaddingOf(context)
        : EdgeInsets.zero;
    Widget option(PlayerOption o) => LabeledIconButton(
        icon: o.icon,
        label: o.label,
        detail: o.detail,
        onPressed: () {
          onActivity?.call();
          o.onPressed();
        });
    return PlayerOptionsPill(
      inset: inset,
      live: isLive,
      catchup: playback?.catchup != null,
      title: _OptionsTitle(
          controller: controller,
          channel: channel,
          title: title,
          isLive: isLive),
      sound: _AudioSummary(
          key: ValueKey(Object.hash('sound', controller, channel?.id)),
          controller: controller),

      tiles: [
        ReorderableOptionTiles(
          active: active,
          onActivity: onActivity,
          tiles: [
            for (final o in leadingOptions) (o.id ?? o.label, option(o)),
            ..._actionTiles(context, playback),
            for (final o in trailingOptions) (o.id ?? o.label, option(o)),
          ],
        ),
      ],
    );
  }

  static const double liveInfoBarHeight = 112;

  Widget _buildLiveInfoBar(BuildContext context) {
    PlaybackService? playback;
    try {
      playback = context.watch<PlaybackService>();
    } on ProviderNotFoundException {
      playback = null;
    }
    final live = channel;
    final accent = Theme.of(context).colorScheme.primary;
    return LiveInfoBar(
      title: title,
      epgId: channelId,
      channel: live,
      inset: insetForSystemBars
          ? MediaQuery.viewPaddingOf(context)
          : EdgeInsets.zero,
      buttons: infoBarButtons,
      isFavorite: isFavorite,
      onToggleFavorite: onToggleFavorite,
      onSchedule: onSchedule,
      onActivity: onActivity,
      badges: [
        if (playback != null && playback.controller == controller)
          TimeshiftBehindTag(playback: playback),
        _QualityBadge(controller: controller, gold: true),
        _AudioChannelBadge(controller: controller, gold: true),
      ],
      timeline:
          playback != null && live != null && playback.controller == controller
              ? _LiveTimeline(
                  channel: live,
                  epgId: channelId,
                  playback: playback,
                  onActivity: onActivity,
                  fill: accent,
                  timeStyle: LiveInfoBar.timeStyle)
              : const SizedBox.shrink(),
      playPause: _withTimeshift(
        playback,
        ValueListenableBuilder<VideoPlayerHdrValue>(
          valueListenable: _value,
          builder: (context, value, _) => LiveInfoBar.playPauseButton(
            playing: value.isPlaying,
            focusNode: playFocusNode,

            onPressed: () {
              onActivity?.call();
              if (playback != null && playback.controller == controller) {
                playback.togglePlayPause();
              } else if (value.isPlaying) {
                controller.pause();
              } else {
                controller.play();
              }
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _speedTag(PlaybackService? playback) => [
        if (playback != null &&
            playback.controller == controller &&
            playback.speed != PlaybackSpeed.normal) ...[
          const SizedBox(width: 4),
          GoldTag(label: PlaybackSpeed.label(playback.speed)),
        ],
      ];

  Widget _withTimeshift(PlaybackService? playback, Widget playPause) {
    if (playback == null || playback.controller != controller) {
      return playPause;
    }
    return ValueListenableBuilder<TimeshiftState?>(
      valueListenable: playback.timeshift,
      builder: (context, ts, _) {
        if (ts == null || !ts.on) return playPause;
        void nudge(int sign) {
          onActivity?.call();
          playback.timeshiftNudge(SkipStep.tap * sign);
        }

        return Row(mainAxisSize: MainAxisSize.min, children: [
          LiveInfoBar.roundButton(
            label: tr('Back {seconds} s', {'seconds': '${SkipStep.seconds}'}),
            onPressed: () => nudge(-1),
            child:
                const SkipIcon(forward: false, size: 24, color: Colors.white),
          ),
          const SizedBox(width: 8),
          playPause,
          const SizedBox(width: 8),
          LiveInfoBar.roundButton(
            label: tr('Ahead {seconds} s', {'seconds': '${SkipStep.seconds}'}),
            onPressed: () => nudge(1),
            child: const SkipIcon(forward: true, size: 24, color: Colors.white),
          ),
          if (!ts.atLive) ...[
            const SizedBox(width: 8),
            LiveInfoBar.textButton(
              label: tr('LIVE'),
              icon: Icons.fast_forward,
              onPressed: () {
                onActivity?.call();
                playback.timeshiftToLive();
              },
            ),
          ],
        ]);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (optionsRow) return _buildOptionsRow(context);
    if (liveInfoBar) return _buildLiveInfoBar(context);
    if (touchLayout) return _buildTouchBar(context);
    final inset = insetForSystemBars
        ? MediaQuery.viewPaddingOf(context)
        : EdgeInsets.zero;
    return Container(
      color: RefinedFinish.surface(context,
          playerMenuColor(Colors.black54, playerBarTransparency(context))),
      padding: EdgeInsets.fromLTRB(
          12 + inset.left, 6, 12 + inset.right, 6 + inset.bottom),
      child: ValueListenableBuilder<VideoPlayerHdrValue>(
        valueListenable: _value,
        builder: (context, value, _) {
          final position = value.position;
          final duration = value.duration;

          final showSeek = !isLive && duration.inMilliseconds > 0;

          PlaybackService? playback;
          try {
            playback = context.watch<PlaybackService>();
          } on ProviderNotFoundException {
            playback = null;
          }

          final session = playback?.catchup;
          final catchup = session != null &&
                  channel != null &&
                  session.channel.id == channel!.id
              ? session
              : null;
          final ownsPlayer =
              playback != null && playback.controller == controller;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [

              if (isLive && catchup == null && ownsPlayer && channel != null)
                _LiveTimeline(
                  channel: channel!,
                  epgId: channelId,
                  playback: playback,
                  onActivity: onActivity,
                ),
              if (showSeek)
                ScrubBar(
                  onSeek: (to) => _seekOn(playback, controller, to),
                  position: position,
                  duration: duration,
                  onActivity: onActivity,
                ),

              LayoutBuilder(builder: (context, box) {
                final twoLines = insetForSystemBars && box.maxWidth < 600;
                final titleCell = Expanded(
                  child: catchup == null
                      ? PlayerBarTitle(title: title)
                      : Row(children: [
                          GoldTag(
                              label: tr('Catch-up').toUpperCase(),
                              margin: const EdgeInsets.only(right: 6)),
                          Expanded(
                              child: PlayerBarTitle(
                                  title: _catchupTitle(
                                      context, catchup, position))),
                        ]),
                );
                final buttons = ConstrainedBox(
                  constraints: BoxConstraints(
                      maxWidth: twoLines ? box.maxWidth : box.maxWidth * 0.6),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Theme(
                      data: Theme.of(context)
                          .copyWith(visualDensity: VisualDensity.compact),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (onToggleFavorite != null)
                            RingIconButton(
                              icon: isFavorite == true
                                  ? Icons.star
                                  : Icons.star_border,
                              color: isFavorite == true
                                  ? Colors.amber
                                  : Colors.white,
                              tooltip: isFavorite == true
                                  ? tr('Remove from favorites')
                                  : tr('Add to favorites'),
                              onPressed: onToggleFavorite,
                            ),

                          if (onPrevious != null)
                            RingIconButton(
                              icon: Icons.skip_previous,
                              tooltip: tr('Previous episode'),
                              onPressed: onPrevious,
                            ),
                          if (catchup != null)
                            ..._catchupLeading(context, playback!, catchup),

                          if (!showSeek &&
                              isLive &&
                              ownsPlayer &&
                              catchup == null)
                            TimeshiftSkipButton(
                                playback: playback!,
                                forward: false,
                                onActivity: onActivity),
                          if (showSeek)
                            SkipHoldButton(
                              forward: false,
                              onSeek: (amount) {
                                onActivity?.call();
                                final target = position - amount;
                                _seekOn(
                                    playback,
                                    controller,
                                    target < Duration.zero
                                        ? Duration.zero
                                        : target);
                              },
                            ),
                          RingIconButton(
                            tooltip: value.isPlaying ? tr('Pause') : tr('Play'),
                            focusNode: playFocusNode,
                            icon: value.isPlaying
                                ? Icons.pause
                                : Icons.play_arrow,

                            onPressed: () => ownsPlayer
                                ? playback!.togglePlayPause()
                                : value.isPlaying
                                    ? controller.pause()
                                    : controller.play(),
                          ),
                          if (showSeek)
                            SkipHoldButton(
                              forward: true,
                              onSeek: (amount) {
                                onActivity?.call();
                                final target = position + amount;
                                _seekOn(playback, controller,
                                    target > duration ? duration : target);
                              },
                            ),
                          if (!showSeek &&
                              isLive &&
                              ownsPlayer &&
                              catchup == null) ...[
                            TimeshiftSkipButton(
                                playback: playback!,
                                forward: true,
                                onActivity: onActivity),
                            TimeshiftToLiveButton(
                                playback: playback, onActivity: onActivity),
                          ],
                          if (onNext != null)
                            RingIconButton(
                              icon: Icons.skip_next,
                              tooltip: tr('Next episode'),
                              onPressed: onNext,
                            ),
                          if (catchup != null)
                            ..._catchupTrailing(context, playback!, catchup),

                          if (onToggleMore != null && showActions)
                            ..._actionButtons(context, playback),
                        ],
                      ),
                    ),
                  ),
                );
                final side = Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (channel != null && isLive) RecPill(channel: channel),
                      _QualityBadge(controller: controller),
                      const SizedBox(width: 4),
                      _AudioChannelBadge(controller: controller),
                      ..._speedTag(playback),
                      const SizedBox(width: 8),
                      if (catchup != null)
                        Flexible(
                          child: _CatchupClock(
                              session: catchup, position: position),
                        )
                      else if (showSeek)
                        Flexible(
                          child: Text(
                            '${_formatDuration(position)} / ${_formatDuration(duration)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 12),
                          ),
                        )
                      else if (isLive)
                        Flexible(
                            child: _LiveRemainingLabel(channelId: channelId)),
                    ],
                  ),
                );
                if (!twoLines) return Row(children: [titleCell, buttons, side]);
                return Column(mainAxisSize: MainAxisSize.min, children: [
                  Row(children: [titleCell, side]),
                  const SizedBox(height: 2),
                  buttons,
                ]);
              }),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTouchBar(BuildContext context) {
    final inset = insetForSystemBars
        ? MediaQuery.viewPaddingOf(context)
        : EdgeInsets.zero;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            playerMenuColor(Colors.black.withValues(alpha: 0.8),
                playerBarTransparency(context)),
            Colors.transparent
          ],
        ),
      ),
      padding: EdgeInsets.fromLTRB(
          12 + inset.left, 28, 8 + inset.right, 4 + inset.bottom),
      child: ValueListenableBuilder<VideoPlayerHdrValue>(
        valueListenable: _value,
        builder: (context, value, _) {
          final position = value.position;
          final duration = value.duration;
          final showSeek = !isLive && duration.inMilliseconds > 0;
          PlaybackService? playback;
          try {
            playback = context.watch<PlaybackService>();
          } on ProviderNotFoundException {
            playback = null;
          }
          final session = playback?.catchup;
          final catchup = session != null &&
                  channel != null &&
                  session.channel.id == channel!.id
              ? session
              : null;
          final ownsPlayer =
              playback != null && playback.controller == controller;
          const time = TextStyle(color: Colors.white70, fontSize: 13);
          final info = Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (catchup != null) ...[
                GoldTag(label: tr('Catch-up').toUpperCase()),
                Text(_catchupTitle(context, catchup, position),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13)),
              ],
              if (channel != null && isLive) RecPill(channel: channel),
              _QualityBadge(controller: controller),
              _AudioChannelBadge(controller: controller),
              ..._speedTag(playback),
              if (catchup != null)
                _CatchupClock(session: catchup, position: position)
              else if (isLive)
                _LiveRemainingLabel(channelId: channelId),
            ],
          );
          final buttons = PlayerPill(
            visible: active,
            slots: _pillSlots(context, playback, catchup),
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isLive && catchup == null && ownsPlayer && channel != null)
                _LiveTimeline(
                  channel: channel!,
                  epgId: channelId,
                  playback: playback,
                  onActivity: onActivity,
                ),
              if (showSeek)
                Row(children: [
                  Text(_formatDuration(position), style: time),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ScrubBar(
                      onSeek: (to) => _seekOn(playback, controller, to),
                      position: position,
                      duration: duration,
                      onActivity: onActivity,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(_formatDuration(duration), style: time),
                ]),
              PlayerPillRow(info: info, pill: buttons, narrowTopGap: 4),
            ],
          );
        },
      ),
    );
  }

  String _catchupTitle(
      BuildContext context, CatchupSession s, Duration position) {
    final on = CatchupSession.programmeAt(
        context.read<EpgService>().getPrograms(s.live.epgId),
        s.playhead(position));
    return on == null ? title : '${on.title} · $title';
  }

  ({List<EpgProgram> list, DateTime at}) _catchupPlace(
      BuildContext context, CatchupSession s) {
    final list = context.read<EpgService>().getPrograms(s.live.epgId);
    return (list: list, at: s.playhead(controller.value.position));
  }

  void _catchupPrevious(
      BuildContext context, PlaybackService playback, CatchupSession s) {
    onActivity?.call();
    final place = _catchupPlace(context, s);
    final before = CatchupSession.programmeBefore(place.list, place.at);
    if (before != null) playback.playCatchup(s.live, before.start);
  }

  void _catchupStartOver(
      BuildContext context, PlaybackService playback, CatchupSession s) {
    onActivity?.call();
    final place = _catchupPlace(context, s);
    final on = CatchupSession.programmeAt(place.list, place.at);
    if (on != null) playback.playCatchup(s.live, on.start);
  }

  void _catchupNext(
      BuildContext context, PlaybackService playback, CatchupSession s) {
    onActivity?.call();
    final place = _catchupPlace(context, s);
    final after = CatchupSession.programmeAfter(place.list, place.at);

    if (after == null) {
      playback.backToLive();
    } else {
      playback.playCatchup(s.live, after.start);
    }
  }

  void _catchupLive(PlaybackService playback) {
    onActivity?.call();
    playback.backToLive();
  }

  List<Widget> _catchupLeading(
          BuildContext context, PlaybackService playback, CatchupSession s) =>
      [
        RingIconButton(
          icon: Icons.skip_previous,
          tooltip: tr('Previous programme'),
          onPressed: () => _catchupPrevious(context, playback, s),
        ),
        RingIconButton(
          icon: Icons.restart_alt,
          tooltip: tr('Watch from the start'),
          onPressed: () => _catchupStartOver(context, playback, s),
        ),
      ];

  List<Widget> _catchupTrailing(
          BuildContext context, PlaybackService playback, CatchupSession s) =>
      [
        RingIconButton(
          icon: Icons.skip_next,
          tooltip: tr('Next programme'),
          onPressed: () => _catchupNext(context, playback, s),
        ),
        BackToLiveButton(onPressed: () => _catchupLive(playback)),
      ];

  List<Widget> _pillSlots(BuildContext context, PlaybackService? playback,
      CatchupSession? catchup) {

    final tiles = <String, Widget>{
      if (onToggleMore != null && showActions)
        for (final (id, tile) in _actionTiles(context, playback)) id: tile,
    };
    final audio = [
      for (final id in const [
        'audio',
        'subtitles',
        'audio_sync',
        'subtitle_sync'
      ])
        if (tiles.remove(id) case final tile?) tile,
    ];
    final favourite = onToggleFavorite == null
        ? null
        : PlayerPill.slot(
            icon: isFavorite == true ? Icons.star : Icons.star_border,
            iconColor: isFavorite == true ? Colors.amber : null,
            label: tr('Favourite'),
            semanticLabel: isFavorite == true
                ? tr('Remove from favorites')
                : tr('Add to favorites'),
            onTap: () {
              onActivity?.call();
              onToggleFavorite!();
            });
    final info = onStreamInfo == null
        ? null
        : LabeledIconButton(
            icon: Icons.analytics_outlined,
            label: tr('Stream info'),
            shortLabel: tr('Info'),
            onPressed: () {
              onActivity?.call();
              onStreamInfo!();
            });
    final first = <Widget>[];
    final more = <Widget>[];
    if (catchup != null && playback != null) {

      tiles.remove('start_over');
      first.addAll([
        PlayerPill.slot(
            icon: Icons.fiber_manual_record,
            iconColor: Colors.redAccent,
            label: tr('LIVE'),
            onTap: () => _catchupLive(playback)),
        LabeledIconButton(
            icon: Icons.skip_previous,
            label: tr('Previous programme'),
            shortLabel: tr('Previous'),
            onPressed: () => _catchupPrevious(context, playback, catchup)),
        LabeledIconButton(
            icon: Icons.skip_next,
            label: tr('Next programme'),
            shortLabel: tr('Next'),
            onPressed: () => _catchupNext(context, playback, catchup)),
      ]);
      more.addAll([
        LabeledIconButton(
            icon: Icons.restart_alt,
            label: tr('Watch from the start'),
            shortLabel: tr('Start over'),
            onPressed: () => _catchupStartOver(context, playback, catchup)),
        if (favourite != null) favourite,
        if (info != null) info,
      ]);
    } else {
      if (favourite != null) first.add(favourite);
      if (isLive) {
        if (tiles.remove('recall') case final recall?) first.add(recall);
      } else if (onNext != null) {
        first.add(LabeledIconButton(
            icon: Icons.skip_next,
            label: tr('Next episode'),
            onPressed: () {
              onActivity?.call();
              onNext!();
            }));
      }
      if (onPrevious != null) {
        more.add(LabeledIconButton(
            icon: Icons.skip_previous,
            label: tr('Previous episode'),
            onPressed: () {
              onActivity?.call();
              onPrevious!();
            }));
      }
    }
    first.add(PlayerPillPage(
        id: 'audio',
        icon: Icons.multitrack_audio,
        label: tr('Audio & subtitles'),
        slots: audio));
    if (catchup == null && info != null) first.add(info);

    if (onGameStats != null) {
      more.add(LabeledIconButton(
          icon: Icons.scoreboard_outlined,
          label: tr('Game stats'),
          onPressed: () {
            onActivity?.call();
            onGameStats!();
          }));
    }
    if (onPlayOnTv != null) {
      more.add(PlayerPill.slot(
          icon: Icons.cast,
          label: tr('Play on TV'),
          onTap: () {
            onActivity?.call();
            onPlayOnTv!();
          }));
    }
    more.addAll(tiles.values);
    if (onToggleDataOverlay != null) {
      more.add(PlayerPill.slot(
          icon: Icons.speed,
          label: dataOverlayShown ? tr('Hide overlay') : tr('Show overlay'),
          selected: dataOverlayShown,
          onTap: () {
            onActivity?.call();
            onToggleDataOverlay!();
          }));
    }
    first.add(PlayerPillPage(
        id: 'more', icon: Icons.more_horiz, label: tr('More'), slots: more));
    return first;
  }
}

class PlayerTouchTransport extends StatelessWidget {
  const PlayerTouchTransport({
    super.key,
    required this.controller,
    required this.isLive,
    this.onActivity,
  });

  final VideoPlayerHdrController controller;
  final bool isLive;
  final VoidCallback? onActivity;

  static Widget _disc(Widget child) => DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.35),
        ),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    PlaybackService? playback;
    try {
      playback = context.watch<PlaybackService>();
    } on ProviderNotFoundException {
      playback = null;
    }
    final ownsPlayer = playback != null && playback.controller == controller;
    return ValueListenableBuilder<VideoPlayerHdrValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final position = value.position;
        final duration = value.duration;
        final showSeek = !isLive && duration.inMilliseconds > 0;
        final shift = isLive && ownsPlayer;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (shift)
              TimeshiftSkipButton(
                  playback: playback!,
                  forward: false,
                  iconSize: 34,
                  disc: true,
                  gapAfter: 40,
                  onActivity: onActivity),
            if (showSeek) ...[
              _disc(SkipHoldButton(
                forward: false,
                iconSize: 34,
                onSeek: (amount) {
                  onActivity?.call();
                  final target = position - amount;
                  _seekOn(playback, controller,
                      target < Duration.zero ? Duration.zero : target);
                },
              )),
              const SizedBox(width: 40),
            ],
            _disc(IconButton(
              iconSize: 48,
              padding: const EdgeInsets.all(14),
              color: Colors.white,
              tooltip: value.isPlaying ? tr('Pause') : tr('Play'),
              icon: Icon(value.isPlaying ? Icons.pause : Icons.play_arrow),

              onPressed: () {
                onActivity?.call();
                if (ownsPlayer) {
                  playback!.togglePlayPause();
                } else if (value.isPlaying) {
                  controller.pause();
                } else {
                  controller.play();
                }
              },
            )),
            if (showSeek) ...[
              const SizedBox(width: 40),
              _disc(SkipHoldButton(
                forward: true,
                iconSize: 34,
                onSeek: (amount) {
                  onActivity?.call();
                  final target = position + amount;
                  _seekOn(playback, controller,
                      target > duration ? duration : target);
                },
              )),
            ],
            if (shift)
              TimeshiftSkipButton(
                  playback: playback!,
                  forward: true,
                  iconSize: 34,
                  disc: true,
                  gapBefore: 40,
                  onActivity: onActivity),
          ],
        );
      },
    );
  }
}

class _InfoBarButton extends StatefulWidget {
  const _InfoBarButton({
    required this.onPressed,
    required this.label,
    required this.child,
    this.focusNode,
    this.round = false,
  });

  final VoidCallback onPressed;
  final String label;
  final Widget child;
  final FocusNode? focusNode;
  final bool round;

  @override
  State<_InfoBarButton> createState() => _InfoBarButtonState();
}

class _InfoBarButtonState extends State<_InfoBarButton> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter &&
        key != LogicalKeyboardKey.gameButtonA) {
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event is KeyDownEvent) widget.onPressed();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final focused = _focused;

    final quiet = FocusLook.of(context);
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: _onKey,
      onFocusChange: (f) => setState(() => _focused = f),
      child: Semantics(
        button: true,
        label: widget.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            width: widget.round ? 38 : null,
            height: widget.round ? 38 : 34,
            padding: widget.round
                ? null
                : const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: widget.round ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: widget.round ? null : BorderRadius.circular(10),
              color: focused
                  ? (quiet
                      ? FocusLook.tint
                      : Color.lerp(Colors.black, accent, 0.25))
                  : Colors.transparent,
              border: Border.all(
                  color: focused
                      ? (quiet ? FocusLook.outline : accent)
                      : widget.round
                          ? Colors.transparent
                          : Colors.white38,
                  width: focused ? 2 : 1.2),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class BackToLiveButton extends StatelessWidget {
  const BackToLiveButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.amber,
            side: const BorderSide(color: Colors.amber, width: 1.4),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            visualDensity: VisualDensity.compact,
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith((states) =>
                states.contains(WidgetState.focused)
                    ? Colors.amber.withValues(alpha: 0.28)
                    : null),
          ),
          icon: const Icon(Icons.fast_forward, size: 18),
          label: Text(tr('LIVE'),
              style: const TextStyle(fontWeight: FontWeight.bold)),
          onPressed: onPressed,
        ),
      );
}

class _CatchupClock extends StatelessWidget {
  const _CatchupClock({required this.session, required this.position});

  final CatchupSession session;
  final Duration position;

  @override
  Widget build(BuildContext context) {
    context.select<AppPreferences, bool>((p) => p.use24h);
    final at = session.playhead(position);
    final behind = DateTime.now().difference(at);
    final h = behind.inHours;
    final m = behind.inMinutes % 60;
    final lag = h > 0 ? '$h:${m.toString().padLeft(2, '0')}' : '$m min';
    return Text(
      '${TimeFormat.hm.format(at.toLocal())} · '
      '${tr('{time} behind live', {'time': lag})}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white70, fontSize: 12),
    );
  }
}

Future<void> showRecallPicker(BuildContext context, Channel current) async {
  final playback = context.read<PlaybackService>();
  final seen = <String>{current.id};
  final history = <Channel>[];
  for (final c in playback.recentlyPlayed) {
    if (!c.isLive) continue;
    if (!seen.add(c.id)) continue;
    history.add(c);
    if (history.length >= 4) break;
  }

  await showModalBottomSheet<void>(
    context: context,

    backgroundColor: Colors.transparent,
    barrierColor: Colors.transparent,
    builder: (sheetContext) => _RecallPickerSheet(channels: history),
  );
}

class _RecallPickerSheet extends StatelessWidget {
  const _RecallPickerSheet({required this.channels});

  final List<Channel> channels;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        decoration: RefinedFinish.decorate(
            context,
            BoxDecoration(
              color: Colors.black.withValues(alpha: 0.62),
              borderRadius: const BorderRadius.all(Radius.circular(12)),
            )),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                tr('Recall — recently watched'),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold),
              ),
            ),
            if (channels.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  tr('No other live channels watched yet this session.'),
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              )
            else
              ...channels.map((c) => TvMenuTile(
                    icon: Icons.tv,
                    title: c.name,
                    onTap: () {
                      Navigator.of(context).pop();
                      context.read<PlaybackService>().play(c);
                    },
                  )),
          ],
        ),
      ),
    );
  }
}

class _LiveRemainingLabel extends StatelessWidget {
  const _LiveRemainingLabel({required this.channelId, this.style});

  final String channelId;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final epg = context.watch<EpgService>();
    final programme = epg.getCurrentProgram(channelId);
    if (programme == null) return const SizedBox.shrink();
    final remaining = programme.stop.difference(DateTime.now());
    if (remaining.isNegative) return const SizedBox.shrink();
    final minutes = remaining.inMinutes;
    return Text(
      minutes < 1
          ? tr('Ending now')
          : tr('{minutes} min left', {'minutes': minutes}),
      style: style ?? const TextStyle(color: Colors.white70, fontSize: 12),
    );
  }
}

class _QualityBadge extends StatefulWidget {
  const _QualityBadge({required this.controller, this.gold = false});

  final VideoPlayerHdrController controller;

  final bool gold;

  @override
  State<_QualityBadge> createState() => _QualityBadgeState();
}

class _QualityBadgeState extends State<_QualityBadge> {
  String? _label;

  int? _frameRate;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void didUpdateWidget(_QualityBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _label = null;
      _frameRate = null;
      _refresh();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!widget.controller.isVideoTrackSupportAvailable()) return;
    try {
      final tracks = await widget.controller.getVideoTracks();
      VideoTrack? selected;
      for (final track in tracks) {
        if (track.isSelected) {
          selected = track;
          break;
        }
      }
      final height = selected?.height;
      if (!mounted || height == null) return;
      final label =
          qualityLabelForTrack(height: height, width: selected?.width);
      var frameRate = selected?.frameRate?.round();

      if (frameRate == null || frameRate <= 0) {
        frameRate =
            (await DisplayMatch.frameRateOf(widget.controller))?.round();
        if (!mounted) return;
      }
      if (label != _label || frameRate != _frameRate) {
        setState(() {
          _label = label;
          _frameRate = frameRate;
        });
      }
    } catch (_) {

    }
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    if (label == null) return const SizedBox.shrink();
    if (widget.gold) {
      return Row(mainAxisSize: MainAxisSize.min, children: [
        _goldTag(label),
        if (_frameRate case final fps?) _goldTag('$fps FPS'),
      ]);
    }
    final scheme = Theme.of(context).colorScheme;

    final glowColor = Color.lerp(scheme.primary, scheme.secondary, 0.5)!;
    final frameRate = _frameRate;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _InfoPill(label, glowColor: glowColor),
        if (frameRate != null) ...[
          const SizedBox(width: 4),
          _InfoPill('$frameRate FPS', glowColor: glowColor),
        ],
      ],
    );
  }
}

Widget _goldTag(String label) =>
    GoldTag(label: label, fontSize: 12, margin: const EdgeInsets.only(left: 8));

class _InfoPill extends StatelessWidget {
  const _InfoPill(this.text, {required this.glowColor});

  final String text;
  final Color glowColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: glowColor, width: 1),
        boxShadow: GlassBlur.shadows([
          BoxShadow(
            color: glowColor.withValues(alpha: 0.6),
            blurRadius: 10,
            spreadRadius: 0.5,
          ),
        ]),
      ),
      child: Text(
        text,
        style: TextStyle(
            color: glowColor,
            fontSize: 11,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.5),
      ),
    );
  }
}

class _AudioChannelBadge extends StatefulWidget {
  const _AudioChannelBadge({required this.controller, this.gold = false});

  final VideoPlayerHdrController controller;

  final bool gold;

  @override
  State<_AudioChannelBadge> createState() => _AudioChannelBadgeState();
}

class _AudioChannelBadgeState extends State<_AudioChannelBadge> {
  String? _label;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void didUpdateWidget(_AudioChannelBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _label = null;
      _refresh();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  static String? _channelLabel(int channels) {
    return switch (channels) {
      <= 2 => null,
      6 => '5.1',
      8 => '7.1',
      _ => '${channels}ch',
    };
  }

  Future<void> _refresh() async {
    if (!widget.controller.isAudioTrackSupportAvailable()) return;
    try {
      final tracks = await widget.controller.getAudioTracks();
      VideoAudioTrack? selected;
      for (final track in tracks) {
        if (track.isSelected) {
          selected = track;
          break;
        }
      }
      final channels = selected?.channelCount;
      if (!mounted) return;

      final label = DataPoolCard.isAtmos(selected?.codec)
          ? 'ATMOS'
          : channels == null
              ? null
              : _channelLabel(channels);
      if (label != _label) setState(() => _label = label);
    } catch (_) {

    }
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    if (label == null) return const SizedBox.shrink();
    if (widget.gold) return _goldTag(label);
    final scheme = Theme.of(context).colorScheme;
    final glowColor = Color.lerp(scheme.primary, scheme.secondary, 0.5)!;
    return _InfoPill(label, glowColor: glowColor);
  }
}

class _AudioTrackButton extends StatefulWidget {
  const _AudioTrackButton({super.key, required this.controller});

  final VideoPlayerHdrController controller;

  @override
  State<_AudioTrackButton> createState() => _AudioTrackButtonState();
}

class _AudioTrackButtonState extends State<_AudioTrackButton> {
  List<VideoAudioTrack>? _tracks;
  Timer? _retry;
  int _tries = 0;

  @override
  void initState() {
    super.initState();
    _loadTracks();
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  Future<void> _loadTracks() async {
    if (!widget.controller.isAudioTrackSupportAvailable()) return;
    try {
      final tracks = await widget.controller.getAudioTracks();
      if (mounted) setState(() => _tracks = tracks);

      if (_tries == 5 && mounted) {
        final channel = context.read<PlaybackService>().currentChannel;
        final url = channel?.url.toLowerCase() ?? '';
        debugPrint('AudioTracks: ${channel?.name} n=${tracks.length} '
            'm3u8=${url.contains('.m3u8')} ts=${url.contains('.ts')} '
            '${tracks.map((t) => '[${t.language}|${t.label}|${t.codec}|'
                '${t.channelCount}ch${t.isSelected ? '*' : ''}]').join(' ')}');
      }
    } catch (_) {

    }

    if (!mounted || ++_tries > 5) return;
    _retry = Timer(const Duration(seconds: 3), _loadTracks);
  }

  static const _noLanguage = noTrackLanguage;

  String _trackLabel(VideoAudioTrack track, int index) {
    final name = audioTrackName(track.label, track.language);
    return [
      name.isNotEmpty ? name : tr('Audio {n}', {'n': index + 1}),
      DataPoolCard.codecName(track.codec),
      DataPoolCard.channelsName(track.channelCount),
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
  }

  Future<void> _openPicker() async {

    List<VideoAudioTrack> tracks;
    try {
      tracks = await widget.controller.getAudioTracks();
    } catch (_) {
      return;
    }
    if (!mounted || tracks.length < 2) return;
    setState(() => _tracks = tracks);

    final chosen = await showModalBottomSheet<VideoAudioTrack>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      isScrollControlled: true,

      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.8),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    tr('Audio Track'),
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16),
                  ),
                ),

                for (final (i, track) in tracks.indexed)
                  TvMenuTile(
                    autofocus: track.isSelected,
                    leading: Icon(
                      track.isSelected
                          ? Icons.check_circle
                          : Icons.circle_outlined,
                      color: track.isSelected ? Colors.amber : Colors.white54,
                    ),
                    title: _trackLabel(track, i),
                    onTap: () => Navigator.of(sheetContext).pop(track),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (chosen != null && mounted) {
      final storage = context.read<StorageService>();
      final playback = context.read<PlaybackService>();
      final channel = playback.currentChannel;
      final controller = widget.controller;
      final viewer = storage.getActiveViewerId();
      await controller.selectAudioTrack(chosen.id);
      if (channel != null &&
          storage.getActiveViewerId() == viewer &&
          playback.controller == controller &&
          playback.currentChannel == channel) {
        await AudioTrackPreferences.remember(storage, channel, chosen);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _tracks;
    if (tracks == null || tracks.length < 2) return const SizedBox.shrink();
    return LabeledIconButton(
      icon: Icons.multitrack_audio,
      label: tr('Audio track'),
      shortLabel: tr('Audio'),
      onPressed: _openPicker,
    );
  }
}

class _SubtitleButton extends StatefulWidget {
  const _SubtitleButton({super.key, required this.controller});

  final VideoPlayerHdrController controller;

  @override
  State<_SubtitleButton> createState() => _SubtitleButtonState();
}

class _SubtitleButtonState extends State<_SubtitleButton> {
  List<SubtitleTrack> _tracks = const [];
  Timer? _retry;
  int _tries = 0;

  int get _playerId => SubtitleTracks.playerIdOf(widget.controller);

  Channel? get _channel => context.read<PlaybackService>().currentChannel;

  AddonService get _addons => AddonService(context.read<StorageService>());

  bool get _canSearchOnline {
    final c = _channel;
    return c != null &&
        (c.subtitles.isNotEmpty ||
            (AddonService.supports(c) && _addons.anyEnabled));
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final tracks = await SubtitleTracks.list(_playerId);
      if (!mounted) return;
      setState(() => _tracks = tracks);
    } catch (_) {

    }
    if (!mounted || ++_tries > 5) return;
    _retry = Timer(const Duration(seconds: 3), _load);
  }

  String _trackLabel(SubtitleTrack t) {
    if (t.closedCaptions) {
      return tr('Closed captions (CC) — if the channel broadcasts them');
    }
    final label = t.label?.trim() ?? '';
    final name = languageName(t.language);
    final base = label.isNotEmpty
        ? label
        : name.isNotEmpty
            ? name
            : tr('Track {id}', {'id': t.track + 1});
    return t.forced && !base.toLowerCase().contains('forced')
        ? '$base · ${tr('Forced')}'
        : base;
  }

  Widget _option(BuildContext sheetContext,
      {required bool selected,
      required String title,
      String? subtitle,
      IconData? icon,
      required Object result}) {
    return TvMenuTile(
      autofocus: selected,
      leading: Icon(
        icon ?? (selected ? Icons.check_circle : Icons.circle_outlined),
        color: selected ? Colors.amber : Colors.white54,
      ),
      title: title,
      subtitle: subtitle,
      onTap: () => Navigator.of(sheetContext).pop(result),
    );
  }

  Future<T?> _sheet<T>(
      String title, List<Widget> Function(BuildContext) items) {
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.8),

          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    title,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 16),
                  ),
                ),
                ...items(sheetContext),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openPicker() async {
    final id = _playerId;
    var tracks = const <SubtitleTrack>[];
    try {
      tracks = await SubtitleTracks.list(id);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _tracks = tracks);
    final online = _canSearchOnline;
    if (tracks.isEmpty && !online) return;
    final external = SubtitleTracks.externalFor.value == id
        ? SubtitleTracks.externalLabel[id]
        : null;
    final anySelected = external != null || tracks.any((t) => t.selected);
    final remembered = online
        ? context.read<StorageService>().getOnlineSubtitleLangs()
        : const <String>[];

    final chosen = await _sheet<Object>(
      tr('Subtitles'),
      (sheet) => [
        _option(sheet,
            selected: false,
            icon: Icons.translate,
            title: tr('Preferred subtitle language'),
            subtitle: _preferredName(),
            result: 'preferred'),
        _option(sheet, selected: !anySelected, title: tr('Off'), result: 'off'),
        if (external != null)
          _option(sheet,
              selected: true,
              title: external,
              subtitle: tr('Online'),
              result: 'keep'),
        for (final t in tracks)
          _option(sheet,
              selected: external == null && t.selected,
              title: _trackLabel(t),
              result: t),

        if (online)
          for (final lang in remembered)
            if (external != _langLabel(lang))
              _option(sheet,
                  selected: false,
                  icon: Icons.cloud_outlined,
                  title: _langLabel(lang),
                  subtitle: tr('Online'),
                  result: (lang: lang)),
        if (online)
          _option(sheet,
              selected: false,
              icon: Icons.cloud_download_outlined,
              title: tr('Search online subtitles'),
              subtitle: tr(
                  'From your add-ons (Settings > Playlists & sources > Online subtitles)'),
              result: 'online'),
        if (_channel case final channel?)
          _option(sheet,
              selected: false,
              icon: Icons.subtitles_outlined,
              title: tr('Subtitle sync'),
              subtitle: SubtitleDelay.label(SubtitleDelay.instance
                  .of(context.read<StorageService>(), channel)),
              result: 'sync'),
        _option(sheet,
            selected: false,
            icon: Icons.format_size,
            title: tr('Subtitle size'),
            subtitle: tr(AppPreferences.subtitleSizeName(
                context.read<AppPreferences>().subtitleScale)),
            result: 'size'),
        _option(sheet,
            selected: false,
            icon: Icons.format_color_text,
            title: tr('Subtitle style'),
            subtitle: context.read<AppPreferences>().subtitleStyle.summary,
            result: 'style'),
      ],
    );
    if (chosen == null || chosen == 'keep' || !mounted) return;
    if (chosen == 'sync') {
      if (_channel case final channel?) {
        return showSubtitleDelayAdjuster(context, channel);
      }
      return;
    }
    if (chosen == 'size') return _pickSize();
    if (chosen == 'style') return _pickStyle();
    if (chosen == 'preferred') return _pickPreferred();
    if (chosen == 'online') return _searchOnline();
    if (chosen is ({String lang})) return _applyOnlineLang(chosen.lang);
    final track = chosen is SubtitleTrack ? chosen : null;

    unawaited(SubtitleTracks.rememberForSeries(
        context.read<StorageService>(), _channel,
        kind: track == null ? null : 'embedded',
        lang: track?.language,
        label: track?.label,
        forced: track?.forced ?? false));
    try {
      await SubtitleTracks.clearExternal(widget.controller);
      await SubtitleTracks.select(id, track);
    } catch (_) {

    }
  }

  String _preferredName() {
    final code = context.read<StorageService>().getPreferredSubtitleLanguage();
    return code == 'off' ? tr('Off') : languageName(code);
  }

  Future<void> _pickPreferred() async {
    final storage = context.read<StorageService>();
    final current = storage.getPreferredSubtitleLanguage();
    final picked = await _sheet<String>(
      tr('Preferred subtitle language'),
      (sheet) => [
        for (final code in ['off', ...trackLanguages])
          _option(sheet,
              selected: code == current,
              title: code == 'off' ? tr('Off') : languageName(code),
              result: code),
      ],
    );
    final channel = _channel;
    if (picked == null || channel == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final language = {'language': languageName(picked)};
    await storage.setPreferredSubtitleLanguage(picked);
    await SubtitleTracks.forgetForSeries(storage, channel);
    if (!mounted) return;
    if (picked != 'off') {
      messenger.showSnackBar(SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(tr('Looking for {language} subtitles…', language))));
    }
    final applied = await SubtitleTracks.applyForSeries(
        storage, channel, widget.controller,
        isCurrent: () =>
            mounted &&
            context.read<PlaybackService>().controller == widget.controller);
    if (!mounted) return;
    if (!applied && picked != 'off') {
      messenger.showSnackBar(SnackBar(
          content:
              Text(tr('No {language} subtitles for this title.', language))));
    }
  }

  Future<void> _pickStyle() async {
    final prefs = context.read<AppPreferences>();
    final style = prefs.subtitleStyle;
    Widget heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white60,
                fontSize: 13,
                fontWeight: FontWeight.w600)));
    final picked = await _sheet<(String, String)>(
      tr('Subtitle style'),
      (sheet) => [
        heading(tr('Subtitle background')),
        for (final (id, name) in SubtitleStyle.backgrounds)
          _option(sheet,
              selected: id == style.background,
              title: tr(name),
              result: ('background', id)),
        heading(tr('Subtitle colour')),
        for (final (id, name) in SubtitleStyle.colours)
          _option(sheet,
              selected: id == style.colour,
              title: tr(name),
              result: ('colour', id)),
        heading(tr('Subtitle font')),
        for (final (id, name) in SubtitleStyle.fonts)
          _option(sheet,
              selected: id == style.font,
              title: tr(name),
              result: ('font', id)),
      ],
    );
    switch (picked) {
      case ('background', final id):
        prefs.setSubtitleBackground(id);
      case ('colour', final id):
        prefs.setSubtitleColour(id);
      case ('font', final id):
        prefs.setSubtitleFont(id);
    }
  }

  Future<void> _pickSize() async {
    final prefs = context.read<AppPreferences>();
    final current = AppPreferences.subtitleSizeName(prefs.subtitleScale);
    final scale = await _sheet<double>(
      tr('Subtitle size'),
      (sheet) => [
        for (final (value, name) in AppPreferences.subtitleSizes)
          _option(sheet,
              selected: name == current, title: tr(name), result: value),
      ],
    );
    if (scale != null) prefs.setSubtitleScale(scale);
  }

  Future<void> _searchOnline() async {
    final channel = _channel;
    if (channel == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final results = _addons.search(channel);
    final chosen = await _sheet<OnlineSubtitle>(
      tr('Online subtitles'),
      (sheet) => [
        FutureBuilder<List<OnlineSubtitle>>(
          future: results,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final list = snap.data ?? const <OnlineSubtitle>[];
            if (list.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(tr('No subtitles found for this title.'),
                    style: const TextStyle(color: Colors.white70)),
              );
            }
            return Column(
              children: [
                for (var i = 0; i < list.length; i++)
                  TvMenuTile(
                    autofocus: i == 0,
                    icon: Icons.subtitles_outlined,
                    title: languageName(list[i].lang).isEmpty
                        ? list[i].lang
                        : languageName(list[i].lang),
                    subtitle: [list[i].addonName, list[i].fileName ?? '']
                        .where((x) => x.isNotEmpty)
                        .join(' · '),
                    onTap: () => Navigator.of(sheet).pop(list[i]),
                  ),
              ],
            );
          },
        ),
      ],
    );
    if (chosen == null || !mounted) return;
    await _applyOnline(chosen, messenger);
  }

  static String _langLabel(String lang) =>
      languageName(lang).isEmpty ? lang : languageName(lang);

  Future<void> _applyOnline(
      OnlineSubtitle chosen, ScaffoldMessengerState messenger) async {
    final storage = context.read<StorageService>();
    try {
      final text = await AddonService.download(chosen);
      await SubtitleTracks.useExternal(widget.controller, text);
      SubtitleTracks.externalLabel[_playerId] = _langLabel(chosen.lang);
      await storage.addOnlineSubtitleLang(chosen.lang);
      await SubtitleTracks.rememberForSeries(storage, _channel,
          kind: 'online', lang: chosen.lang);
    } catch (_) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('Couldn\'t download that subtitle. Try another.'))));
    }
  }

  Future<void> _applyOnlineLang(String lang) async {
    final channel = _channel;
    if (channel == null) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(tr('Looking for {language} subtitles…',
            {'language': _langLabel(lang)}))));
    final results = await _addons.search(channel);
    if (!mounted) return;
    final match = results.where((s) => s.lang == lang).firstOrNull;
    if (match == null) {
      messenger.showSnackBar(SnackBar(
          content: Text(tr('No {language} subtitles online for this title.',
              {'language': _langLabel(lang)}))));
      return _searchOnline();
    }
    await _applyOnline(match, messenger);
  }

  @override
  Widget build(BuildContext context) {
    if (_tracks.isEmpty && !_canSearchOnline) return const SizedBox.shrink();
    return LabeledIconButton(
      icon: Icons.subtitles,
      label: tr('Subtitles'),
      onPressed: _openPicker,
    );
  }
}

class _SubtitleSyncButton extends StatelessWidget {
  const _SubtitleSyncButton({
    super.key,
    required this.controller,
    required this.channel,
    this.onActivity,
  });

  final VideoPlayerHdrController controller;
  final Channel channel;
  final VoidCallback? onActivity;

  @override
  Widget build(BuildContext context) {
    StorageService? storage;
    try {
      storage = context.read<StorageService>();
    } on ProviderNotFoundException {
      storage = null;
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        SubtitleTracks.trackOn,
        SubtitleTracks.externalFor,
        SubtitleDelay.instance,
      ]),
      builder: (context, _) {
        final ms =
            storage == null ? 0 : SubtitleDelay.instance.of(storage, channel);
        if (ms == 0 &&
            !SubtitleTracks.showsSubtitles(
                SubtitleTracks.playerIdOf(controller))) {
          return const SizedBox.shrink();
        }
        return LabeledIconButton(
          icon: Icons.subtitles_outlined,
          label: tr('Subtitle sync'),
          detail: SubtitleDelay.detail(ms),
          onPressed: () {
            onActivity?.call();
            showSubtitleDelayAdjuster(context, channel);
          },
        );
      },
    );
  }
}

class _LiveBufferButton extends StatefulWidget {
  const _LiveBufferButton({
    required this.controller,
    required this.channel,
    required this.ownsPlayer,
    this.onActivity,
  });

  final VideoPlayerHdrController controller;
  final Channel channel;

  final bool ownsPlayer;
  final VoidCallback? onActivity;

  @override
  State<_LiveBufferButton> createState() => _LiveBufferButtonState();
}

class _LiveBufferButtonState extends State<_LiveBufferButton> {
  int? _ms;

  @override
  Widget build(BuildContext context) {
    int ms;
    try {
      ms = _ms ?? context.read<StorageService>().getLiveBufferMs();
    } on ProviderNotFoundException {
      ms = 0;
    }
    return LabeledIconButton(
      icon: Icons.hourglass_bottom,
      label: tr('Buffer'),
      detail: liveBufferShortName(ms),
      onPressed: () async {
        widget.onActivity?.call();
        final picked = await pickLiveBuffer(context);
        if (picked == null || !mounted) return;
        setState(() => _ms = picked);
        widget.onActivity?.call();
        if (widget.ownsPlayer) {
          await VodBuffering.configure(widget.controller, widget.channel);
        }
      },
    );
  }
}

class _LinkedChannelButton extends StatelessWidget {
  const _LinkedChannelButton({required this.linkedChannel});

  final Channel linkedChannel;

  @override
  Widget build(BuildContext context) {
    final playlistName = context
        .watch<PlaylistManager>()
        .playlistNameFor(linkedChannel.playlistId);
    return LabeledIconButton(
      icon: Icons.swap_horiz,
      label: tr('Switch to {playlistName}: {name}',
          {'playlistName': playlistName, 'name': linkedChannel.name}),
      shortLabel: playlistName,
      onPressed: () => context.read<PlaybackService>().play(linkedChannel),
    );
  }
}

class _OptionsTitle extends StatelessWidget {
  const _OptionsTitle(
      {required this.controller,
      required this.channel,
      required this.title,
      required this.isLive});

  final VideoPlayerHdrController controller;
  final Channel? channel;
  final String title;
  final bool isLive;

  @override
  Widget build(BuildContext context) {
    EpgService? epg;
    PlaybackService? playback;
    try {
      epg = context.watch<EpgService>();
    } on ProviderNotFoundException {
      epg = null;
    }
    try {
      playback = context.read<PlaybackService>();
    } on ProviderNotFoundException {
      playback = null;
    }
    final session = playback?.catchup;
    final live = session?.live ?? channel;
    final name = session != null || isLive ? (live?.name ?? title) : title;
    String? programme;
    if (session != null && epg != null) {
      programme = CatchupSession.programmeAt(
              epg.getPrograms(session.live.epgId),
              session.playhead(controller.value.position))
          ?.title;
    } else if (isLive && live != null) {
      programme = epg?.getCurrentProgram(live.epgId)?.title;
    }
    return OptionsTitleText(name: name, programme: programme);
  }
}

class _AudioSummary extends StatefulWidget {
  const _AudioSummary({super.key, required this.controller});

  final VideoPlayerHdrController controller;

  @override
  State<_AudioSummary> createState() => _AudioSummaryState();
}

class _AudioSummaryState extends State<_AudioSummary> {
  String? _text;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final c = widget.controller;
    if (!c.isAudioTrackSupportAvailable()) return;
    try {
      final tracks = await c.getAudioTracks();
      VideoAudioTrack? selected;
      for (final t in tracks) {
        if (t.isSelected) selected = t;
      }
      final language = selected?.language?.toLowerCase() ?? '';
      final text = [
        if (language.isNotEmpty &&
            !_AudioTrackButtonState._noLanguage.contains(language))
          languageName(language),

        DataPoolCard.isAtmos(selected?.codec)
            ? 'Dolby Atmos'
            : DataPoolCard.channelsName(selected?.channelCount),
      ].whereType<String>().where((s) => s.isNotEmpty).join(' • ');
      if (mounted && text != _text) setState(() => _text = text);
    } catch (_) {

    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    if (text == null || text.isEmpty) return const SizedBox.shrink();
    return Text(text,
        style: const TextStyle(color: Colors.white, fontSize: 12));
  }
}

class LiveInfoBar extends StatelessWidget {
  const LiveInfoBar({
    super.key,
    required this.title,
    required this.epgId,
    required this.channel,
    required this.badges,
    required this.timeline,
    required this.playPause,
    this.buttons = false,
    this.isFavorite,
    this.onToggleFavorite,
    this.onSchedule,
    this.onActivity,
    this.inset = EdgeInsets.zero,
  });

  final String title;

  final String epgId;
  final Channel? channel;

  final List<Widget> badges;

  final Widget timeline;

  final Widget playPause;

  final bool buttons;
  final bool? isFavorite;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onSchedule;
  final VoidCallback? onActivity;

  final EdgeInsets inset;

  static const timeStyle = TextStyle(color: Colors.white70, fontSize: 13);

  static Widget roundButton(
          {required String label,
          required VoidCallback onPressed,
          required Widget child}) =>
      _InfoBarButton(
          round: true, label: label, onPressed: onPressed, child: child);

  static Widget textButton(
          {required String label,
          required IconData icon,
          required VoidCallback onPressed}) =>
      _InfoBarButton(
        label: label,
        onPressed: onPressed,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 17, color: Colors.amber),
          const SizedBox(width: 6),
          Text(label,
              style: const TextStyle(
                  color: Colors.amber,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
        ]),
      );

  static Widget playPauseButton(
          {required bool playing,
          required VoidCallback onPressed,
          FocusNode? focusNode}) =>
      _InfoBarButton(
        round: true,
        focusNode: focusNode,
        label: playing ? tr('Pause') : tr('Play'),
        onPressed: onPressed,
        child: Icon(playing ? Icons.pause : Icons.play_arrow,
            size: 24, color: Colors.white),
      );

  @override
  Widget build(BuildContext context) {
    EpgService? epg;
    try {
      epg = context.watch<EpgService>();
    } on ProviderNotFoundException {
      epg = null;
    }
    final live = channel;
    var playlist = '';
    if (live != null) {
      try {

        playlist = context.select<PlaylistManager, String>(
            (m) => m.playlistNameFor(live.playlistId).trim());
      } on ProviderNotFoundException {
        playlist = '';
      }
    }
    final shown = channel;
    final guideId = shown?.epgId ?? epgId;
    final listed = shown == null
        ? epg?.getCurrentProgram(guideId)
        : epg?.displayCurrent(guideId, shown.name);
    final program = shown != null &&
            listed != null &&
            !guideTitleFitsChannel(shown.name, listed.title, group: shown.group)
        ? null
        : listed;
    const strong = TextStyle(
        color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700);
    const dim = TextStyle(color: Colors.white70, fontSize: 13);
    final logo = live?.logoUrl;
    Widget divider() => Container(
        width: 1,
        height: 22,
        margin: const EdgeInsets.symmetric(horizontal: 14),
        color: Colors.white24);

    final line1 = LayoutBuilder(
      builder: (context, box) => Row(children: [
        const PlayerBarClock(
            style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700)),
        divider(),
        if (logo != null && logo.isNotEmpty) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 64, maxHeight: 22),
            child: CachedNetworkImage(
                imageUrl: logo,
                fit: BoxFit.contain,

                memCacheWidth: 160,
                errorWidget: (_, __, ___) => const SizedBox.shrink()),
          ),
          const SizedBox(width: 10),
        ],
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: box.maxWidth * 0.26),
          child: Text(title,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: strong),
        ),
        if (playlist.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: GoldTag(
                label: playlist,
                fontSize: 12,
                margin: const EdgeInsets.only(left: 10)),
          ),
        divider(),
        Expanded(
          child: program == null
              ? Text(
                  shown == null
                      ? noGuideDataLabel(epg?.guideLoading ?? false)
                      : bingeGuideLabel(shown.name, group: shown.group) ??
                          (epg?.guideLoading == true
                              ? noGuideDataLabel(true)
                              : shown.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: dim)
              : Text(program.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: strong),
        ),
        const SizedBox(width: 12),
        _LiveRemainingLabel(channelId: epgId, style: dim),
        if (live != null) RecPill(channel: live),
        ...badges,
      ]),
    );

    const timeStyle = LiveInfoBar.timeStyle;
    final line2 = timeline;

    Widget ghostTime(DateTime t) => Visibility(
        visible: false,
        maintainSize: true,
        maintainAnimation: true,
        maintainState: true,
        child: Text(TimeFormat.hm.format(t), style: timeStyle));
    final description =
        (program?.description ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    final line3 = Row(children: [
      if (program != null) ...[
        ghostTime(program.start),
        const SizedBox(width: 10),
      ],
      Expanded(

        child: Text(description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: dim.copyWith(height: 1.2)),
      ),
      if (!buttons && program != null) ...[
        const SizedBox(width: 10),
        ghostTime(program.stop),
      ],
      if (buttons) ...[
        const SizedBox(width: 16),
        if (onToggleFavorite != null) ...[
          _InfoBarButton(
            round: true,
            label: isFavorite == true
                ? tr('Remove from favorites')
                : tr('Add to favorites'),
            onPressed: () {
              onActivity?.call();
              onToggleFavorite!();
            },
            child: Icon(isFavorite == true ? Icons.star : Icons.star_border,
                size: 24,
                color: isFavorite == true ? Colors.amber : Colors.white),
          ),
          const SizedBox(width: 8),
        ],
        playPause,
        if (onSchedule != null) ...[
          const SizedBox(width: 12),
          _InfoBarButton(
            label: tr('Channel schedule'),
            onPressed: onSchedule!,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.event_note, size: 17, color: Colors.white),
              const SizedBox(width: 7),
              Text(tr('Channel schedule'),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
            ]),
          ),
        ],
      ],
    ]);

    return Container(
      key: const ValueKey('live-info-bar'),
      height: PlayerControls.liveInfoBarHeight + inset.bottom,

      padding: EdgeInsets.fromLTRB(
          20 + inset.left, 7, 20 + inset.right, 8 + inset.bottom),
      decoration: BoxDecoration(
        color: RefinedFinish.surface(
            context,
            playerMenuColor(
                const Color(0xD90D1014), playerBarTransparency(context))),
        border: const Border(top: BorderSide(color: Colors.white12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: 34, child: line1),
          SizedBox(height: 24, child: Center(child: line2)),
          SizedBox(height: 38, child: line3),
        ],
      ),
    );
  }
}

class PlayerOptionsPill extends StatelessWidget {
  const PlayerOptionsPill({
    super.key,
    required this.tiles,
    required this.title,
    required this.live,
    required this.catchup,
    this.sound,
    this.inset = EdgeInsets.zero,
  });

  final List<Widget> tiles;

  final Widget title;

  final bool live;
  final bool catchup;

  final Widget? sound;
  final EdgeInsets inset;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;

    final t = playerOptionsTransparency(context);
    final pillFill = Colors.black.withValues(alpha: playerMenuAlpha(0, t));
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          stops: const [0, 0.65, 1],
          colors: [
            playerMenuColor(const Color(0xCC000000), t),
            playerMenuColor(const Color(0x66000000), t),
            const Color(0x00000000),
          ],
        ),
      ),

      padding: EdgeInsets.fromLTRB(
          40 + inset.left, 14, 40 + inset.right, 4 + inset.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [

          Align(

            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [
                        Color.alphaBlend(
                            Colors.white.withValues(alpha: 0.10), pillFill),
                        Color.alphaBlend(
                            Colors.white.withValues(alpha: 0.04), pillFill),
                      ]),
                      color: const Color(0xE6000000),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: Colors.white24),
                      boxShadow: GlassBlur.shadows([
                        BoxShadow(
                            color: playerMenuColor(Colors.black54, t),
                            blurRadius: 8),
                      ]),
                    ),
                    child: _OptionTiles(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,

                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ...tiles,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 16,
                    top: -24,
                    height: 20,
                    child: Row(
                      children: [
                        Flexible(child: title),
                        if (live || catchup) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                                color: catchup ? Colors.transparent : accent,
                                border: Border.all(color: accent),
                                borderRadius: BorderRadius.circular(12)),
                            child: Text(
                                catchup
                                    ? tr('Catch-up').toUpperCase()
                                    : tr('LIVE'),
                                style: TextStyle(
                                    color: catchup ? accent : Colors.black,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6)),
                          ),
                        ],
                        const Spacer(),
                        if (sound case final sound?) sound,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class OptionsTitleText extends StatelessWidget {
  const OptionsTitleText({super.key, required this.name, this.programme});

  final String name;
  final String? programme;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: Colors.white, fontSize: 12);
    final programme = this.programme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (programme != null && programme.isNotEmpty) ...[
          Container(
              width: 1,
              height: 12,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              color: Colors.white38),
          Flexible(
            flex: 2,
            child: Text(programme,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
          ),
        ],
      ],
    );
  }
}

class PlayerOption {
  const PlayerOption(
      {required this.icon,
      required this.label,
      required this.onPressed,
      this.detail,
      this.id});

  final String? id;

  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onPressed;
}

class _OptionTiles extends InheritedWidget {
  const _OptionTiles({required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OptionTiles>() != null;

  @override
  bool updateShouldNotify(_OptionTiles oldWidget) => false;
}

class LabeledIconButton extends StatefulWidget {
  const LabeledIconButton(
      {super.key,
      required this.icon,
      required this.label,
      required this.onPressed,
      this.detail,
      this.shortLabel});

  final IconData icon;
  final String label;

  final String? shortLabel;
  final VoidCallback onPressed;

  final String? detail;

  @override
  State<LabeledIconButton> createState() => _LabeledIconButtonState();
}

class _LabeledIconButtonState extends State<LabeledIconButton> {

  final FocusNode _focusNode = FocusNode(debugLabel: 'labeled-icon-button');
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted) setState(() => _focused = _focusNode.hasFocus);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  Widget _buildTile(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;

    final quiet = FocusLook.of(context);
    return InkWell(
      focusNode: _focusNode,
      onTap: widget.onPressed,
      borderRadius: BorderRadius.circular(16),
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      child: SizedBox(
        width: 68,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: FocusLook.duration(
                  context, const Duration(milliseconds: 140)),
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _focused
                    ? (quiet ? FocusLook.tint : accent)
                    : Colors.white.withValues(alpha: 0.06),
                border: Border.all(
                    color: _focused
                        ? (quiet ? FocusLook.outline : accent)
                        : Colors.white38,
                    width: _focused && quiet ? FocusLook.outlineWidth : 1),
                boxShadow: GlassBlur.shadows(_focused && !quiet
                    ? [
                        BoxShadow(
                            color: accent.withValues(alpha: 0.45),
                            blurRadius: 8)
                      ]
                    : null),
              ),
              child: Icon(widget.icon,
                  color: _focused && !quiet ? Colors.black : Colors.white,
                  size: 18),
            ),
            const SizedBox(height: 4),
            Text(
              widget.shortLabel ?? widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: _focused ? FocusLook.focusedText(context, accent) : Colors.white,
                  fontSize: 10,
                  fontWeight: _focused ? FontWeight.w700 : FontWeight.w500),
            ),
            if (widget.detail case final detail?)
              Text(detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: accent, fontSize: 9)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {

    if (PlayerPill.inPill(context)) {
      return PlayerPill.slot(
          icon: widget.icon,
          label: widget.shortLabel ?? widget.label,
          semanticLabel: widget.label,
          detail: widget.detail,
          onTap: widget.onPressed);
    }
    if (_OptionTiles.of(context)) return _buildTile(context);

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.bottomCenter,
      children: [
        IconButton(
          focusNode: _focusNode,
          icon: Icon(widget.icon, color: Colors.white),
          tooltip: widget.label,
          onPressed: widget.onPressed,
        ),

        if (_focused)
          Positioned(
            bottom: 44,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                constraints: const BoxConstraints(maxWidth: 220),
                decoration: RefinedFinish.decorate(
                    context,
                    BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(6),
                    )),
                child: Text(
                  widget.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.w500),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class ScrubBar extends StatefulWidget {
  const ScrubBar({
    super.key,
    required this.onSeek,
    required this.position,
    required this.duration,
    this.onActivity,
  });

  final void Function(Duration to) onSeek;
  final Duration position;
  final Duration duration;
  final VoidCallback? onActivity;

  @override
  State<ScrubBar> createState() => _ScrubBarState();
}

class _ScrubBarState extends State<ScrubBar> {
  final _focus = FocusNode(debugLabel: 'scrub-bar');
  Duration? _target;
  final _steps = ScrubSteps();
  Timer? _commit;

  Duration? _landing;
  DateTime? _landingSince;

  static const _commitDelay = Duration(milliseconds: 700);
  static const _landingWait = Duration(seconds: 3);

  @override
  void dispose() {
    _commit?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _move(int sign, {required bool repeat}) {
    widget.onActivity?.call();
    final step = _steps.next(repeat: repeat);
    if (step == null) return;
    final from = _target ?? _landed ?? widget.position;
    final next = from + step * sign;
    setState(() => _target = next < Duration.zero
        ? Duration.zero
        : next > widget.duration
            ? widget.duration
            : next);
    _commit?.cancel();
    _commit = Timer(_commitDelay, _seek);
  }

  void _seek() {
    _commit?.cancel();
    final target = _target;
    if (target != null) {
      widget.onSeek(target);
      _landing = target;
      _landingSince = DateTime.now();
    }
    if (mounted) setState(() => _target = null);
    _steps.reset();
  }

  Duration? get _landed {
    final landing = _landing;
    if (landing == null) return null;
    final near = (widget.position - landing).abs() < const Duration(seconds: 2);
    if (near || DateTime.now().difference(_landingSince!) > _landingWait) {
      _landing = null;
      return null;
    }
    return landing;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _move(-1, repeat: event is KeyRepeatEvent);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _move(1, repeat: event is KeyRepeatEvent);
      return KeyEventResult.handled;
    }
    if (_target != null &&
        event is KeyDownEvent &&
        (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      _seek();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final focused = _focus.hasFocus;
    final shown = _target ?? _landed ?? widget.position;
    final max = widget.duration.inMilliseconds;
    final value = shown.inMilliseconds.clamp(0, max).toDouble();
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      onFocusChange: (has) {

        if (!has && _target != null) _seek();
        setState(() {});
      },

      child: Stack(clipBehavior: Clip.none, children: [
        ExcludeFocus(

          child: SizedBox(
            height: 24,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: focused ? 5 : 3,
                activeTrackColor: focused ? scheme.primary : null,
                thumbColor: focused ? Colors.white : null,
                thumbShape:
                    RoundSliderThumbShape(enabledThumbRadius: focused ? 9 : 6),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: value,
                max: max.toDouble(),
                onChanged: (v) =>
                    widget.onSeek(Duration(milliseconds: v.toInt())),
              ),
            ),
          ),
        ),
        if (_target != null)
          _FloatingNote(
            at: max > 0 ? value / max : 0,
            text:
                '${_clock(shown)}  (${_target! >= widget.position ? '+' : '−'}'
                '${_clock((_target! - widget.position).abs())})',
          ),
      ]),
    );
  }

  static String _clock(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }
}

class _FloatingNote extends StatelessWidget {
  const _FloatingNote({required this.at, required this.text, this.color});

  final double at;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 26,
      child: IgnorePointer(
        child: Align(
          alignment: Alignment(at.clamp(0.0, 1.0) * 2 - 1, 1),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              text,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: color ?? Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveTimeline extends StatefulWidget {
  const _LiveTimeline({
    required this.channel,
    required this.epgId,
    required this.playback,
    this.onActivity,
    this.fill,
    this.timeStyle,
  });

  final Channel channel;
  final String epgId;
  final PlaybackService playback;
  final VoidCallback? onActivity;

  final Color? fill;
  final TextStyle? timeStyle;

  @override
  State<_LiveTimeline> createState() => _LiveTimelineState();
}

class _LiveTimelineState extends State<_LiveTimeline> {
  final _focus = FocusNode(debugLabel: 'live-timeline');
  DateTime? _target;
  final _steps = ScrubSteps();
  Timer? _commit;

  @override
  void initState() {
    super.initState();
    widget.playback.timeshift.addListener(_onShift);
  }

  @override
  void didUpdateWidget(covariant _LiveTimeline old) {
    super.didUpdateWidget(old);
    if (old.playback != widget.playback) {
      old.playback.timeshift.removeListener(_onShift);
      widget.playback.timeshift.addListener(_onShift);
    }
  }

  void _onShift() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.playback.timeshift.removeListener(_onShift);
    _commit?.cancel();
    _focus.dispose();
    super.dispose();
  }

  TimeshiftState? get _shift {
    final ts = widget.playback.timeshift.value;
    return ts != null && ts.on ? ts : null;
  }

  DateTime _playingAt(DateTime now) {
    final ts = _shift;
    return ts == null || ts.atLive ? now : now.subtract(ts.away);
  }

  void _move(int sign, {required bool repeat}) {
    widget.onActivity?.call();
    final step = _steps.next(repeat: repeat);
    if (step == null) return;
    final now = DateTime.now();
    final from = _target ?? _playingAt(now);
    var next = from.add(step * sign);
    final ts = _shift;
    final oldest = widget.channel.hasCatchup
        ? CatchupSession.oldest(widget.channel, now)
        : now.subtract(ts?.reach ?? Duration.zero);
    if (next.isBefore(oldest)) next = oldest;
    if (next.isAfter(now)) next = now;
    setState(() => _target = next);
    _commit?.cancel();
    _commit = Timer(const Duration(milliseconds: 700), _go);
  }

  void _go() {
    _commit?.cancel();
    final target = _target;
    _steps.reset();
    if (mounted) setState(() => _target = null);
    if (target == null) return;
    if (_shift != null) {
      unawaited(
          widget.playback.timeshiftGoTo(DateTime.now().difference(target)));
      return;
    }
    if (DateTime.now().difference(target) < CatchupSession.liveEdge) return;
    unawaited(widget.playback.playCatchup(widget.channel, target));
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _move(-1, repeat: event is KeyRepeatEvent);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _move(1, repeat: event is KeyRepeatEvent);
      return KeyEventResult.handled;
    }
    if (_target != null &&
        event is KeyDownEvent &&
        (key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      _go();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    EpgService? epg;
    try {
      epg = context.watch<EpgService>();
    } on ProviderNotFoundException {
      epg = null;
    }
    final now = DateTime.now();
    final programme = epg?.getCurrentProgram(widget.epgId);
    if (programme == null) return const SizedBox.shrink();
    final span = programme.stop.difference(programme.start).inSeconds;
    if (span <= 0) return const SizedBox.shrink();
    double at(DateTime t) =>
        (t.difference(programme.start).inSeconds / span).clamp(0.0, 1.0);
    final scheme = Theme.of(context).colorScheme;
    final focused = _focus.hasFocus;
    final shift = _shift;
    final canScrub = widget.channel.hasCatchup || shift != null;
    final target = _target;
    final playing = _playingAt(now);
    final behind = shift != null && !shift.atLive;
    final hm = TimeFormat.hm;
    final bar = SizedBox(
      height: 18,
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        return Stack(
          alignment: Alignment.centerLeft,
          clipBehavior: Clip.none,
          children: [
            Container(
                height: focused ? 5 : 3,
                decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(3))),
            Container(
                width: w * at(now),
                height: focused ? 5 : 3,
                decoration: BoxDecoration(
                    color: focused
                        ? scheme.primary
                        : widget.fill ?? Colors.white70,
                    borderRadius: BorderRadius.circular(3))),
            if (target != null || focused || behind)
              Positioned(
                left: (w * at(target ?? playing)) - (focused ? 8 : 6),
                child: Container(
                  width: focused ? 16 : 12,
                  height: focused ? 16 : 12,
                  decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.primary, width: 2)),
                ),
              ),
          ],
        );
      }),
    );

    final timeStyle = widget.timeStyle ??
        const TextStyle(color: Colors.white70, fontSize: 12);
    final row = Stack(clipBehavior: Clip.none, children: [
      Row(children: [
        Text(hm.format(programme.start), style: timeStyle),
        const SizedBox(width: 10),
        Expanded(child: bar),
        const SizedBox(width: 10),
        Text(hm.format(programme.stop), style: timeStyle),
      ]),
      if (target != null)
        _FloatingNote(
          at: at(target),
          text: '${hm.format(target)}  '
              '(−${_ScrubBarState._clock(now.difference(target))})',
        )
      else if (focused)
        _FloatingNote(
            at: behind ? at(playing) : 1,
            text: shift != null && !widget.channel.hasCatchup
                ? tr('◀ Rewind')
                : tr('◀ Catch-up'),
            color: scheme.primary),
    ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: canScrub
          ? Focus(
              focusNode: _focus,
              onKeyEvent: _onKey,
              onFocusChange: (has) {
                if (!has && _target != null) _go();
                setState(() {});
              },
              child: row,
            )
          : ExcludeFocus(child: row),
    );
  }
}

class SkipHoldButton extends StatefulWidget {
  const SkipHoldButton(
      {super.key,
      required this.forward,
      required this.onSeek,
      this.iconSize = 28});

  final bool forward;

  final double iconSize;

  final void Function(Duration amount) onSeek;

  @override
  State<SkipHoldButton> createState() => _SkipButtonState();
}

class _SkipButtonState extends State<SkipHoldButton> {
  Timer? _holdTimer;
  int _tick = 0;
  bool _heldPastTap = false;
  bool _focused = false;

  static const _holdInterval = Duration(milliseconds: 400);

  static const _maxHoldTicks = 50;

  void _startHold() {
    _tick = 0;
    _heldPastTap = false;
    _holdTimer?.cancel();
    _holdTimer = Timer.periodic(_holdInterval, (timer) {
      _heldPastTap = true;
      _tick++;
      if (_tick >= _maxHoldTicks) {
        timer.cancel();
        _holdTimer = null;
      }

      widget.onSeek(Duration(seconds: SkipStep.seconds * (1 + _tick ~/ 3)));
    });
  }

  void _endHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (!_heldPastTap) widget.onSeek(SkipStep.tap);
  }

  void _stopHoldOnFocusLoss() {
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final isActivateKey = event.logicalKey == LogicalKeyboardKey.select ||
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.gameButtonA;
    if (!isActivateKey) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _startHold();
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      _endHold();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Focus(
      onKeyEvent: _handleKeyEvent,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (!f) _stopHoldOnFocusLoss();
      },
      child: GestureDetector(
        onTapDown: (_) => _startHold(),
        onTapUp: (_) => _endHold(),
        onTapCancel: _endHold,
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: _ringDecoration(context, _focused),

          child: SkipIcon(
              forward: widget.forward,
              color: _focused
                  ? FocusLook.focusedText(context, scheme.tertiary)
                  : Colors.white,
              size: widget.iconSize),
        ),
      ),
    );
  }
}

Decoration _ringDecoration(BuildContext context, bool focused) {
  final scheme = Theme.of(context).colorScheme;

  if (FocusLook.of(context)) {
    return BoxDecoration(
        shape: BoxShape.circle,
        color: focused ? FocusLook.tint : Colors.transparent,
        border: focused
            ? Border.all(
                color: FocusLook.outline, width: FocusLook.outlineWidth)
            : null);
  }
  return RefinedFinish.decorate(
      context,
      BoxDecoration(
        shape: BoxShape.circle,
        color: focused ? null : Colors.transparent,
        gradient: focused
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.black,
                  Color.lerp(Colors.black, scheme.primaryContainer, 0.4)!,
                  Colors.black,
                ],
                stops: const [0.0, 0.5, 1.0],
              )
            : null,
        border: focused ? Border.all(color: scheme.primary, width: 2) : null,
        boxShadow: GlassBlur.shadows(focused
            ? [
                BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.45),
                    blurRadius: 12)
              ]
            : const []),
      ),
      focused: focused);
}

class RingIconButton extends StatefulWidget {
  const RingIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = Colors.white,
    this.focusNode,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  final Color color;
  final FocusNode? focusNode;

  @override
  State<RingIconButton> createState() => _RingIconButtonState();
}

class _RingIconButtonState extends State<RingIconButton> {
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!isActivateKey(event.logicalKey)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) widget.onPressed?.call();

    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rest = widget.color;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: Focus(
          focusNode: widget.focusNode,
          onKeyEvent: _onKey,
          onFocusChange: (f) => setState(() => _focused = f),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: _ringDecoration(context, _focused),
              child: Icon(widget.icon,
                  color: _focused && rest == Colors.white
                      ? FocusLook.focusedText(context, scheme.tertiary)
                      : rest),
            ),
          ),
        ),
      ),
    );
  }
}

class _Still<T> implements ValueListenable<T> {
  const _Still(this.value);

  @override
  final T value;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class TimeshiftSkipButton extends StatelessWidget {
  const TimeshiftSkipButton({
    super.key,
    required this.playback,
    required this.forward,
    this.onActivity,
    this.iconSize = 28,
    this.disc = false,
    this.gapBefore = 0,
    this.gapAfter = 0,
  });

  final PlaybackService playback;
  final bool forward;
  final VoidCallback? onActivity;
  final double iconSize;

  final bool disc;
  final double gapBefore;
  final double gapAfter;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TimeshiftState?>(
        valueListenable: playback.timeshift,
        builder: (context, ts, _) {
          if (ts == null || !ts.on) return const SizedBox.shrink();
          Widget button = SkipHoldButton(
            forward: forward,
            iconSize: iconSize,
            onSeek: (amount) {
              onActivity?.call();
              playback.timeshiftNudge(forward ? amount : -amount);
            },
          );
          if (disc) {
            button = DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black.withValues(alpha: 0.35),
              ),
              child: button,
            );
          }
          return Row(mainAxisSize: MainAxisSize.min, children: [
            if (gapBefore > 0) SizedBox(width: gapBefore),
            button,
            if (gapAfter > 0) SizedBox(width: gapAfter),
          ]);
        },
      );
}

class TimeshiftToLiveButton extends StatelessWidget {
  const TimeshiftToLiveButton(
      {super.key, required this.playback, this.onActivity});

  final PlaybackService playback;
  final VoidCallback? onActivity;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TimeshiftState?>(
        valueListenable: playback.timeshift,
        builder: (context, ts, _) => ts == null || !ts.on || ts.atLive
            ? const SizedBox.shrink()
            : BackToLiveButton(onPressed: () {
                onActivity?.call();
                playback.timeshiftToLive();
              }),
      );
}

class TimeshiftBehindTag extends StatelessWidget {
  const TimeshiftBehindTag({super.key, required this.playback});

  final PlaybackService playback;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Duration?>(
        valueListenable: playback.timeshiftTarget,
        builder: (context, target, _) =>
            ValueListenableBuilder<TimeshiftState?>(
          valueListenable: playback.timeshift,
          builder: (context, ts, _) {
            if (ts == null || !ts.on) return const SizedBox.shrink();
            final behind = target ?? ts.away;
            if (target == null && ts.atLive) return const SizedBox.shrink();

            final landsLive = target != null &&
                target <= TimeshiftState.liveEdge &&
                target <= ts.away;
            return GoldTag(
              label: landsLive ? tr('LIVE') : LiveTimeshift.behindLabel(behind),
              fontSize: 12,
              margin: const EdgeInsets.only(left: 8),
            );
          },
        ),
      );
}
