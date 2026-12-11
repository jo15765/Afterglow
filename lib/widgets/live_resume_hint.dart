import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/channel.dart';
import '../screens/player_screen.dart';
import '../services/playback_service.dart';
import '../services/external_player.dart';
import '../l10n/l10n.dart';

class LiveResumeHint extends StatefulWidget {
  const LiveResumeHint({super.key, required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  static final ValueNotifier<int> hiddenBy = ValueNotifier(0);

  static final ValueNotifier<bool> pillEnabled = ValueNotifier(true);

  static bool get pillAllowed => pillEnabled.value && hiddenBy.value == 0;

  static VoidCallback hideWhileMounted() {
    hiddenBy.value++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      hiddenBy.value--;
    };
  }

  @override
  State<LiveResumeHint> createState() => _LiveResumeHintState();
}

void rebuildResumeHintSafely(State state, VoidCallback rebuild) {
  final phase = SchedulerBinding.instance.schedulerPhase;
  if (phase == SchedulerPhase.idle ||
      phase == SchedulerPhase.postFrameCallbacks) {
    rebuild();
  } else {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (state.mounted) rebuild();
    });
  }
}

class _LiveResumeHintState extends State<LiveResumeHint> {

  static const _holdDuration = Duration(milliseconds: 1200);

  Timer? _holdTimer;

  late final PlaybackService _playback;

  @override
  void initState() {
    super.initState();
    _playback = context.read<PlaybackService>();
    _playback.addListener(_onPlaybackChanged);
    LiveResumeHint.hiddenBy.addListener(_onHiddenChanged);
    LiveResumeHint.pillEnabled.addListener(_onHiddenChanged);

    FocusManager.instance.addEarlyKeyEventHandler(_handleGlobalKey);
  }

  void _onPlaybackChanged() {
    if (mounted) setState(() {});
  }

  void _onHiddenChanged() =>
      rebuildResumeHintSafely(this, () => setState(() {}));

  @override
  void dispose() {
    _playback.removeListener(_onPlaybackChanged);
    LiveResumeHint.hiddenBy.removeListener(_onHiddenChanged);
    LiveResumeHint.pillEnabled.removeListener(_onHiddenChanged);
    FocusManager.instance.removeEarlyKeyEventHandler(_handleGlobalKey);
    _holdTimer?.cancel();
    super.dispose();
  }

  Channel? get _resumableChannel =>
      _playback.currentChannel ?? _playback.pendingResumeChannel;

  bool get _canResume {
    final channel = _resumableChannel;
    if (channel == null ||

        (!channel.isLive && _playback.catchup == null)) {
      return false;
    }
    if (_playback.currentChannel == null) {

      return true;
    }
    return _playback.controller != null && !_playback.isFullscreenActive;
  }

  bool get _textFieldFocused =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  KeyEventResult _handleGlobalKey(KeyEvent event) {
    if (!_canResume || _textFieldFocused) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent) {
      _holdTimer?.cancel();
      _holdTimer = Timer(_holdDuration, _resume);
      return KeyEventResult.ignored;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (event is KeyUpEvent) {
      _holdTimer?.cancel();
      _holdTimer = null;
      return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  void _resume() {
    _holdTimer = null;

    if (!mounted || !_canResume || _textFieldFocused) return;
    final channel = _resumableChannel;
    if (channel == null) return;
    unawaited(_open(channel));
  }

  Future<void> _open(Channel channel) async {
    if (await ExternalPlayer.instance.handOff(channel)) return;
    widget.navigatorKey.currentState?.push(
      PlayerPageRoute(builder: (_) => PlayerScreen(channel: channel)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final channel = _resumableChannel;
    final show = _canResume && channel != null && LiveResumeHint.pillAllowed;

    if (!show) {
      return const Positioned(
          bottom: 24, left: 0, right: 0, child: SizedBox.shrink());
    }

    final size = MediaQuery.sizeOf(context);
    final phonePortrait = size.width < 600 && size.height > size.width;
    return Positioned(
      bottom: phonePortrait ? 104 : 24,
      left: 0,
      right: 0,
      child: Center(
        child: SafeArea(
          top: false,

          child: Material(
            type: MaterialType.transparency,
            child: GestureDetector(
              onTap: _resume,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: Theme.of(context).colorScheme.primary, width: 1.5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.circle, color: Colors.redAccent, size: 10),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            channel.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600),
                          ),

                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                tr('Hold '),
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 11),
                              ),
                              const Icon(Icons.keyboard_arrow_right,
                                  color: Colors.white70, size: 14),
                              Text(
                                tr(' to resume'),
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 11),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
