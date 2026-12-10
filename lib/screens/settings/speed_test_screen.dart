// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/channel.dart';
import '../../services/desktop_mini_player.dart';
import '../../services/desktop_stream_setup.dart' show kDesktopStreamUserAgent;
import '../../services/playback_service.dart';
import '../../services/player_user_agent.dart';
import '../../services/playlist_user_agent.dart';
import '../../services/recording_service.dart';
import '../../services/speed_test.dart';
import '../../utils/desktop_platform.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/hold_to_activate.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_dialog_option.dart';

/// Settings > Help > Speed test ([SpeedTest]): the internet, then the
/// provider on one of the viewer's live channels (the one played last, or
/// another from the history).
class SpeedTestScreen extends StatefulWidget {
  const SpeedTestScreen({super.key, this.debugResults});

  /// Tests: open on these results, as after a finished test.
  @visibleForTesting
  final ({InternetResult internet, ProviderResult provider})? debugResults;

  /// The live channels the test can use: the history's, newest first.
  static List<Channel> channelsToTest(Iterable<Channel> history) {
    final seen = <String>{};
    return [
      for (final c in history)
        if (c.isLive &&
            !c.transientPlayback &&
            !Channel.isRecordingId(c.rawId) &&
            c.url.isNotEmpty &&
            seen.add(c.id))
          c,
    ].take(10).toList();
  }

  @override
  State<SpeedTestScreen> createState() => _SpeedTestScreenState();
}

enum _Phase { idle, internet, provider, done }

class _SpeedTestScreenState extends State<SpeedTestScreen> {
  final _startNode = FocusNode();

  /// The results take the remote (Down) so a short screen can scroll to them.
  final _resultsNode = FocusNode();
  _Phase _phase = _Phase.idle;
  SpeedTest? _test;
  List<Channel> _choices = const [];
  Channel? _channel;
  SpeedProgress? _progress;
  InternetResult? _internet;
  bool _internetFailed = false;

  /// Minutes Cloudflare asked to wait (429), when it refused the test.
  int? _waitMinutes;
  ProviderResult? _provider;
  bool _recordingSkip = false;

  bool get _running => _phase == _Phase.internet || _phase == _Phase.provider;

  @override
  void initState() {
    super.initState();
    _choices = SpeedTestScreen.channelsToTest(
        context.read<PlaybackService>().recentlyPlayed);
    _channel = _choices.firstOrNull;
    final shown = widget.debugResults;
    if (shown != null) {
      _internet = shown.internet;
      _provider = shown.provider;
      _phase = _Phase.done;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _test?.cancel();
    _startNode.dispose();
    _resultsNode.dispose();
    super.dispose();
  }

  /// One-connection accounts: what plays would fight the test (and the
  /// internet part would share the line with it).
  Future<void> _stopPlayback() async {
    if (usesMediaKit) {
      final mini = DesktopMiniPlayer.instance;
      if (mini.channel.value != null) mini.clear();
      return;
    }
    final playback = context.read<PlaybackService>();
    if (playback.isPlayingSomething) await playback.stop();
  }

  /// What the player sends: the channel's headers, its playlist's
  /// User-Agent when it names none ([PlaylistUserAgent]), else the player's.
  Map<String, String> _headersFor(Channel c) => PlaylistUserAgent.withAgent({
        for (final e in PlaylistUserAgent.instance.channelHeaders(c).entries)
          // The app's own reserved headers (DRM keys) never leave it.
          if (!e.key.toLowerCase().startsWith('x-vespertv')) e.key: e.value,
      }, usesMediaKit ? kDesktopStreamUserAgent : PlayerUserAgent.value);

  Future<void> _start() async {
    if (_running) {
      _test?.cancel();
      return;
    }
    final test = SpeedTest();
    _test = test;
    setState(() {
      _phase = _Phase.internet;
      _progress = null;
      _internet = null;
      _internetFailed = false;
      _waitMinutes = null;
      _provider = null;
      _recordingSkip = false;
    });
    await _stopPlayback();
    void progress(SpeedProgress p) {
      if (mounted && _test == test) setState(() => _progress = p);
    }

    final internet = await test.internet(onProgress: progress);
    if (!mounted || test.cancelled) return _finish(test);
    final refused = test.refused;
    setState(() {
      _internet = internet;
      _internetFailed = internet == null;
      if (internet == null && refused != null) {
        _waitMinutes = ((refused.retryAfterSec ?? 3600) / 60).ceil();
      }
    });
    final channel = _channel;
    if (channel != null) {
      final recording = RecordingService.instance.items
          .any((r) => r.state == RecState.recording);
      if (recording) {
        setState(() => _recordingSkip = true);
      } else {
        setState(() {
          _phase = _Phase.provider;
          _progress = null;
        });
        // A server ending the stream that just played (Tuliprox's release,
        // a provider's connection count) can take a moment.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        if (!mounted || test.cancelled) return _finish(test);
        final result = await test.provider(channel,
            headers: _headersFor(channel), onProgress: progress);
        if (!mounted) return;
        if (!test.cancelled) setState(() => _provider = result);
      }
    }
    _finish(test);
  }

  void _finish(SpeedTest test) {
    if (!mounted || _test != test) return;
    test.cancel();
    setState(() {
      _phase = _Phase.done;
      _progress = null;
    });
    _startNode.requestFocus();
  }

  Future<void> _pickChannel() async {
    if (_running || _choices.length < 2) return;
    final picked = await showGlassMenu<Channel>(
      context: context,
      builder: (dialogContext) => SwallowHeldActivate(
          child: GlassMenuDialog(
        title: Text(tr('Choose the channel to test')),
        children: [
          for (final c in _choices)
            TvDialogOption(
              autofocus: c.id == _channel?.id,
              onPressed: () => Navigator.of(dialogContext).pop(c),
              child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
        ],
      )),
    );
    if (picked != null && mounted) setState(() => _channel = picked);
  }

  static String _mbps(double v) =>
      v >= 100 ? v.round().toString() : v.toStringAsFixed(1);

  double get _overall {
    final p = _progress;
    final hasProvider = _channel != null;
    final internetShare = hasProvider ? 0.5 : 1.0;
    if (_phase == _Phase.provider) {
      return internetShare + (1 - internetShare) * (p?.fraction ?? 0);
    }
    if (p == null) return 0;
    final f =
        p.stage == SpeedStage.ping ? p.fraction * 0.1 : 0.1 + p.fraction * 0.9;
    return f * internetShare;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Owner's 1104 photo: stacked, the provider's card fell below the
    // floating panel and nothing below the buttons could take the remote.
    // Side by side on a TV / computer / tablet; stacked on a phone.
    final wide = MediaQuery.sizeOf(context).width >= 700;
    Widget pair(Widget a, Widget? b) {
      if (b == null) return a;
      if (!wide) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [a, const SizedBox(height: 10), b],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: a),
            const SizedBox(width: 12),
            Expanded(child: b)
          ],
        ),
      );
    }

    final hasInternet = _internet != null || _internetFailed;
    final hasProvider = _provider != null || _recordingSkip;
    final summary = _summary();
    return withTvThemeIfNeeded(
      context,
      (context) => SettingsScaffold(
        title: tr('Speed test'),
        body: ListView(
          // Sized to its rows: a floating panel hugs them.
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            // Results (or the test running) take the explanation's place:
            // on a TV everything then fits the floating panel.
            if (!_running && !hasInternet && !hasProvider) ...[
              Text(
                tr('See how fast this device\'s internet is, and how fast your provider sends one of your channels.'),
                style: text.bodyMedium,
              ),
              const SizedBox(height: 6),
              Text(
                tr('Whatever is playing stops during the test. The internet part uses Cloudflare\'s free speed test: about 10 seconds, up to 300 MB on a fast line.'),
                style: text.bodySmall,
              ),
              const SizedBox(height: 12),
            ],
            pair(
              ModeButton(
                focusNode: _startNode,
                icon: _running ? Icons.stop : Icons.speed,
                label: _running
                    ? tr('Stop')
                    : _phase == _Phase.done
                        ? tr('Test again')
                        : tr('Start the test'),
                selected: false,
                onTap: _start,
              ),
              _channel == null
                  ? null
                  : ModeButton(
                      icon: Icons.live_tv_outlined,
                      label: tr('Channel: {name}', {'name': _channel!.name}),
                      selected: false,
                      onTap: _pickChannel,
                    ),
            ),
            if (_channel == null) ...[
              const SizedBox(height: 10),
              Text(tr('Play a live channel once to test your provider too.'),
                  style: text.bodySmall),
            ],
            if (_running) ...[
              const SizedBox(height: 16),
              Text(
                _phase == _Phase.provider
                    ? tr('Testing {name}...', {'name': _channel?.name ?? ''})
                    : tr('Testing the internet...'),
                style: text.bodyMedium,
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _overall),
              if (_progress?.mbps != null) ...[
                const SizedBox(height: 8),
                Text(tr('{n} Mbit/s', {'n': _mbps(_progress!.mbps!)}),
                    style: text.headlineSmall),
              ],
            ],
            if (hasInternet || hasProvider) ...[
              const SizedBox(height: 14),
              Focus(
                focusNode: _resultsNode,
                onFocusChange: (focused) {
                  setState(() {});
                  if (focused) {
                    final box = _resultsNode.context;
                    if (box != null) {
                      Scrollable.ensureVisible(box,
                          alignmentPolicy:
                              ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
                    }
                  }
                },
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        width: 2,
                        color: _resultsNode.hasFocus
                            ? Theme.of(context).colorScheme.primary
                            : Colors.transparent),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        pair(
                          hasInternet
                              ? _internetCard(context)
                              : const SizedBox.shrink(),
                          hasProvider ? _providerCard(context) : null,
                        ),
                        if (summary != null) ...[
                          const SizedBox(height: 12),
                          Text(summary,
                              style: text.bodyMedium
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, String title, List<Widget> lines) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: text.titleSmall),
          const SizedBox(height: 6),
          ...lines,
        ],
      ),
    );
  }

  Widget _internetCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final r = _internet;
    if (r == null) {
      return _card(context, tr('Internet'), [
        Text(
            _waitMinutes != null
                ? tr(
                    'Cloudflare\'s speed test is pausing this connection after too many tests. Try again in {n} min.',
                    {
                        'n': '$_waitMinutes'
                      })
                : tr(
                    'Couldn\'t reach the speed test server. Check the internet connection.'),
            style: text.bodyMedium),
      ]);
    }
    final tier = switch (r.tier) {
      InternetTier.uhd => tr('Enough for 4K'),
      InternetTier.hd => tr('Enough for HD, not 4K'),
      InternetTier.sd => tr('Enough for SD only'),
      InternetTier.slow => tr('Too slow for most channels'),
    };
    return _card(context, tr('Internet'), [
      Text(tr('{n} Mbit/s', {'n': _mbps(r.mbps)}), style: text.headlineSmall),
      if (r.pingMs != null)
        Text(tr('Ping {n} ms', {'n': '${r.pingMs}'}), style: text.bodySmall),
      const SizedBox(height: 4),
      Text(tier, style: text.bodyMedium),
    ]);
  }

  Widget _providerCard(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final title = _channel == null
        ? tr('Your provider')
        : '${tr('Your provider')} · ${_channel!.name}';
    final r = _provider;
    if (r == null) {
      return _card(context, title, [
        Text(tr('Skipped: a recording is using your provider connection.'),
            style: text.bodyMedium),
      ]);
    }
    final verdict = switch (r.verdict) {
      ProviderVerdict.keepsUp =>
        tr('Keeps up: this channel comes in faster than it plays.'),
      ProviderVerdict.barely =>
        tr('Just keeps up: a busy moment could make it buffer.'),
      ProviderVerdict.tooSlow => tr(
          'Too slow: this channel comes in slower than it plays, so it will buffer.'),
      ProviderVerdict.unknown => tr(
          'Came in at {n} Mbit/s. Afterglow TV can\'t tell what this channel needs (not MPEG-TS or HLS).',
          {'n': _mbps(r.receivedMbps)}),
      ProviderVerdict.failed => switch (r.failure) {
          ProviderFailure.refused => tr(
              'The provider refused the channel (HTTP {code}). If your subscription allows one connection, make sure nothing else is playing on it.',
              {'code': '${r.status ?? ''}'}),
          ProviderFailure.noData =>
            tr('The provider answered but sent no picture.'),
          _ => tr('The provider didn\'t answer.'),
        },
    };
    final colour = switch (r.verdict) {
      ProviderVerdict.keepsUp => Colors.green.shade400,
      ProviderVerdict.barely => Colors.amber.shade600,
      ProviderVerdict.tooSlow || ProviderVerdict.failed => scheme.error,
      ProviderVerdict.unknown => null,
    };
    return _card(context, title, [
      Text(verdict, style: text.bodyMedium?.copyWith(color: colour)),
      if (r.needMbps != null) ...[
        const SizedBox(height: 4),
        Text(
            tr('Needs {need} Mbit/s, came in at {got} Mbit/s', {
              'need': _mbps(r.needMbps!),
              'got': _mbps(r.receivedMbps),
            }),
            style: text.bodySmall),
      ],
      if (r.firstByteMs != null && r.failure == null)
        Text(
            tr('Started in {s} s',
                {'s': (r.firstByteMs! / 1000).toStringAsFixed(1)}),
            style: text.bodySmall),
    ]);
  }

  /// Which side is the slow one, when both parts ran.
  String? _summary() {
    if (_phase != _Phase.done) return null;
    final internet = _internet;
    final provider = _provider;
    if (internet == null || provider == null) return null;
    final need = provider.needMbps;
    switch (provider.verdict) {
      case ProviderVerdict.keepsUp:
        return tr(
            'All good: your internet and your provider keep up with this channel.');
      case ProviderVerdict.barely:
      case ProviderVerdict.tooSlow:
        if (need == null) return null;
        if (internet.mbps >= need * 2.5) {
          return tr(
              'Your internet is fast enough: the slow part is your provider (or the way to its server).');
        }
        if (internet.mbps < need * 1.3) {
          return tr('Your internet is too slow for this channel.');
        }
        return null;
      case ProviderVerdict.unknown:
      case ProviderVerdict.failed:
        return null;
    }
  }
}
