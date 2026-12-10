// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';

import '../services/apple_tv_video_plane.dart';
import 'radio_screen.dart';
import '../utils/video_fit.dart';

/// Where the guide's player shows on Apple TV (full screen, the guide's
/// preview, Home's and Sports Trak's mini players): asks for the native
/// video plane for [player] and, once mpv draws there, leaves a clear hole
/// the plane shows through ([AppleTvVideoPlane]). Until then, and wherever
/// the plane can't be used (not Apple TV, a failed start), [child] (the
/// texture `Video`) shows as before.
class PlaneVideo extends StatefulWidget {
  const PlaneVideo({
    super.key,
    required this.player,
    required this.child,
    this.fit,
    this.ratio,
    this.radius = 0,
    this.why = 'preview',
  });

  final Player player;
  final Widget child;

  /// Full screen's picture mode; null = fitted (every preview).
  final VideoFit? fit;

  /// The picture's shape (media_kit's video rect), for [fit].
  final double? Function()? ratio;

  /// The plane's corner radius (window points).
  final double radius;

  /// For Send log: which place.
  final String why;

  @override
  State<PlaneVideo> createState() => PlaneVideoState();
}

class PlaneVideoState extends State<PlaneVideo> {
  final _key = GlobalKey();
  bool _tickerOn = true;
  bool _registered = false;

  Player get player => widget.player;
  VideoFit? get fit => widget.fit;
  double? Function()? get ratio => widget.ratio;
  double get radius => widget.radius;
  String get why => widget.why;

  RenderBox? get box => _key.currentContext?.findRenderObject() as RenderBox?;

  /// Painted this frame (a route covered by an opaque one has its tickers
  /// off, like a hidden Visibility).
  bool get visible => mounted && _tickerOn;

  @override
  void initState() {
    super.initState();
    if (AppleTvVideoPlane.available) {
      _registered = true;
      AppleTvVideoPlane.registerHole(this);
      _want();
    }
  }

  @override
  void didUpdateWidget(PlaneVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.player, widget.player)) _want();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerOn = TickerMode.valuesOf(context).enabled;
    if (_registered) SchedulerBinding.instance.scheduleFrame();
  }

  void _want() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppleTvVideoPlane.want(widget.player, why: widget.why);
    });
  }

  @override
  void dispose() {
    if (_registered) AppleTvVideoPlane.unregisterHole(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.passthrough,
        children: [
          _picture(),
          // Radio channels (sound, no video track): logo, name and guide
          // instead of the last picture of the channel before.
          Positioned.fill(
              child: DesktopRadioLayer(
                  player: widget.player, full: widget.fit != null)),
        ],
      );

  Widget _picture() {
    if (!_registered) return widget.child;
    return ValueListenableBuilder<Player?>(
      valueListenable: AppleTvVideoPlane.showing,
      builder: (context, showing, _) {
        final on = identical(showing, widget.player);
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(offstage: on, child: widget.child),
            // Own repaint boundary: the clear must be its own small picture,
            // drawn onto the frame after what's behind it (inside a bigger
            // cached picture it would only clear that picture's pixels).
            if (on) RepaintBoundary(child: _PlaneHole(key: _key)),
          ],
        );
      },
    );
  }
}

class _PlaneHole extends LeafRenderObjectWidget {
  const _PlaneHole({super.key});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPlaneHole();
}

class _RenderPlaneHole extends RenderBox {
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
