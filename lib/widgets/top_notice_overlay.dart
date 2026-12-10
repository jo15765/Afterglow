import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/refined_finish.dart';

/// One message for [TopNoticeOverlay].
class TopNoticeMessage {
  const TopNoticeMessage(this.id, this.text, this.duration);
  final int id;
  final String text;
  final Duration duration;
}

/// A short message that rolls down from the top of the screen: the
/// player's Sources and Tuliprox messages. A snackbar at the bottom covered
/// the player bar, its options row and the Sources list (owner, 2026-11-23).
class TopNotice {
  TopNotice._();

  static final ValueNotifier<TopNoticeMessage?> current = ValueNotifier(null);
  static int _next = 0;

  /// Shows [text] for [duration]; a newer message replaces it.
  static void show(String text,
      {Duration duration = const Duration(seconds: 5)}) {
    current.value = TopNoticeMessage(++_next, text, duration);
  }

  /// Takes [text] down at once when it is still the message showing (a
  /// newer one stays): "Opening the usenet file…" once the file opened.
  static void hide(String text) {
    if (current.value?.text == text) current.value = null;
  }
}

/// App-wide, like the goal card: never takes focus or touches, so the
/// remote keeps working on whatever is under it.
class TopNoticeOverlay extends StatefulWidget {
  const TopNoticeOverlay({super.key});

  @override
  State<TopNoticeOverlay> createState() => _TopNoticeOverlayState();
}

class _TopNoticeOverlayState extends State<TopNoticeOverlay> {
  TopNoticeMessage? _shown;
  bool _visible = false;
  Timer? _hide;

  static const _slide = Duration(milliseconds: 260);

  @override
  void initState() {
    super.initState();
    TopNotice.current.addListener(_onMessage);
  }

  @override
  void dispose() {
    TopNotice.current.removeListener(_onMessage);
    _hide?.cancel();
    super.dispose();
  }

  void _onMessage() {
    final m = TopNotice.current.value;
    if (!mounted) return;
    if (m == null) {
      // Taken down ([TopNotice.hide]): it rolls up now, not when its time
      // runs out. "Opening the usenet file…" stayed its full 90 s over the
      // player and the TV home after the file opened in 2 s (di5cord20,
      // LOG-3D38NK, 2026-12-05).
      _hide?.cancel();
      final shown = _shown;
      if (shown == null) return;
      if (!_visible) {
        setState(() => _shown = null); // not down yet: never shows
        return;
      }
      setState(() => _visible = false); // rolls up
      // Then leaves the tree: AnimatedSlide's onEnd does it, but a slide-in
      // that never got drawn has nothing to animate back.
      _hide = Timer(_slide + const Duration(milliseconds: 40), () {
        if (mounted && !_visible && _shown?.id == shown.id) {
          setState(() => _shown = null);
        }
      });
      return;
    }
    _hide?.cancel();
    final rollIn = _shown == null;
    setState(() {
      _shown = m;
      _visible = !rollIn;
    });
    if (rollIn) {
      // Built above the screen first, then slides down.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _shown?.id == m.id) setState(() => _visible = true);
      });
    }
    _hide = Timer(m.duration, () {
      if (mounted && _shown?.id == m.id) setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = _shown;
    if (m == null) return const SizedBox.shrink();
    final accent = Theme.of(context).colorScheme.primary;
    // Always on its own dark pill: Transparent popups is for reminders and
    // goal alerts (its help says so). Without a fill this notice's text ran
    // into the page under it: "Couldn't play ..." over V-Musik's search
    // field on a phone (owner's screenshot, 2026-12-06).
    return IgnorePointer(
      child: ExcludeFocus(
        child: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: AnimatedSlide(
                offset: _visible ? Offset.zero : const Offset(0, -1.6),
                duration: _slide,
                curve: Curves.easeOutCubic,
                onEnd: () {
                  // Gone from the tree once rolled back up: nothing left
                  // to repaint.
                  if (!_visible && mounted) setState(() => _shown = null);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Semantics(
                    liveRegion: true,
                    child: Material(
                      key: const ValueKey('top-notice'),
                      color: RefinedFinish.surface(
                          context, const Color(0xFA15171C)),
                      elevation: 12,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: BorderSide(color: accent.withValues(alpha: 0.55)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        child: Text(m.text,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                height: 1.35)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
