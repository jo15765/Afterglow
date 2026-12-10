// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../services/aether/aether_player.dart';
import '../utils/video_fit.dart';

/// The AetherEngine player's picture (dev-notes/aether-engine.md): the
/// engine draws into its own view behind the transparent Flutter view
/// (VesperAetherPlugin's plane); this leaves a clear hole sized for the
/// picture mode ([VideoFit.sizeIn], like the texture `Video`) and tells the
/// plugin where it is after every frame that moved it. Hidden while a page
/// covers it (its route's tickers off) or when it goes.
class AetherVideo extends StatefulWidget {
  const AetherVideo(
      {super.key,
      required this.player,
      required this.fit,
      this.why = 'full screen'});

  final AetherPlayer player;
  final VideoFit fit;

  /// For Send log: which place.
  final String why;

  @override
  State<AetherVideo> createState() => _AetherVideoState();
}

class _AetherVideoState extends State<AetherVideo> {
  final _key = GlobalKey();
  bool _tickerOn = true;
  Rect? _sent;
  bool _shown = false;

  static final List<_AetherVideoState> _all = [];
  static bool _hooked = false;

  @override
  void initState() {
    super.initState();
    _all.add(this);
    if (!_hooked) {
      _hooked = true;
      SchedulerBinding.instance.addPersistentFrameCallback(_afterFrame);
    }
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerOn = TickerMode.valuesOf(context).enabled;
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  void didUpdateWidget(AetherVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player, widget.player)) {
      if (_shown) unawaited(AetherChannel.hide(oldWidget.player.id));
      _shown = false;
      _sent = null;
    }
  }

  @override
  void dispose() {
    _all.remove(this);
    if (_shown) unawaited(AetherChannel.hide(widget.player.id));
    super.dispose();
  }

  /// After each frame: every hole sends its place when it changed, or hides
  /// when it isn't painted.
  static void _afterFrame(Duration _) {
    for (final hole in List.of(_all)) {
      hole._place();
    }
  }

  void _place() {
    if (!mounted || widget.player.disposed) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (!_tickerOn || box == null || !box.attached || !box.hasSize) {
      if (_shown) {
        _shown = false;
        _sent = null;
        unawaited(AetherChannel.hide(widget.player.id));
      }
      return;
    }
    // Window points, through every transform above (Apple TV draws the app
    // scaled up, TvCanvas).
    final rect = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    if (_shown && rect == _sent) return;
    if (_sent?.size != rect.size || !_shown) {
      debugPrint('AetherVideo: at ${rect.width.round()}x${rect.height.round()} '
          '${rect.left.round()},${rect.top.round()} (${widget.why}, '
          '${widget.fit.name})');
    }
    _sent = rect;
    _shown = true;
    unawaited(AetherChannel.frame(widget.player.id, rect));
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, c) => ValueListenableBuilder<AetherVideoInfo?>(
          valueListenable: widget.player.info,
          builder: (context, info, _) {
            final pane = c.biggest;
            final ratio = info?.ratio;
            final known = ratio != null &&
                ratio > 0 &&
                pane.width.isFinite &&
                pane.height.isFinite &&
                pane.height > 0;
            final size = known ? widget.fit.sizeIn(pane, ratio) : pane;
            // Loose both ways: the parent's tight size as a minimum would
            // stretch a fitted (smaller) box back to the whole pane.
            return OverflowBox(
              minWidth: 0,
              minHeight: 0,
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: SizedBox.fromSize(
                size: size,
                // Own repaint boundary: the clear must be its own small
                // picture, drawn after what's behind it.
                child: RepaintBoundary(child: _Hole(key: _key)),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Hole extends LeafRenderObjectWidget {
  const _Hole({super.key});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHole();
}

class _RenderHole extends RenderBox {
  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    context.canvas
        .drawRect(offset & size, Paint()..blendMode = BlendMode.clear);
  }
}
