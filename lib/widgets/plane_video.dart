// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';

import '../services/apple_tv_video_plane.dart';
import 'radio_screen.dart';
import '../utils/video_fit.dart';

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

  final VideoFit? fit;

  final double? Function()? ratio;

  final double radius;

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
