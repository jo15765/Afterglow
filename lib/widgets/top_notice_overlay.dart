import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/refined_finish.dart';

class TopNoticeMessage {
  const TopNoticeMessage(this.id, this.text, this.duration);
  final int id;
  final String text;
  final Duration duration;
}

class TopNotice {
  TopNotice._();

  static final ValueNotifier<TopNoticeMessage?> current = ValueNotifier(null);
  static int _next = 0;

  static void show(String text,
      {Duration duration = const Duration(seconds: 5)}) {
    current.value = TopNoticeMessage(++_next, text, duration);
  }

  static void hide(String text) {
    if (current.value?.text == text) current.value = null;
  }
}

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

      _hide?.cancel();
      final shown = _shown;
      if (shown == null) return;
      if (!_visible) {
        setState(() => _shown = null);
        return;
      }
      setState(() => _visible = false);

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
