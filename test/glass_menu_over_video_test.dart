import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/refined_finish.dart';
import 'package:nox_iptv/widgets/glass_menu.dart';

/// Owner photo (Fire Stick, Multiview, 2026-11-29): "Multiview is too
/// transparent we can't see". Over moving video the menus have no frosted
/// capture (GlassBlur.live is false), so their own fill has to hide the
/// video behind the rows.
void main() {
  testWidgets('a glass menu over Multiview hides the video behind it',
      (tester) async {
    GlassBlur.videoScreenOpened();
    addTearDown(GlassBlur.videoScreenClosed);
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: RepaintBoundary(
        key: key,
        child: const ColoredBox(
          // A bright picture behind the menu.
          color: Color(0xFFFFFFFF),
          child: Center(
            child: SizedBox(
              width: 200,
              height: 120,
              child: GlassMenuSurface(child: SizedBox.expand()),
            ),
          ),
        ),
      ),
    ));
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final data = await tester.runAsync(() async {
      final image = await boundary.toImage();
      return image.toByteData(format: ui.ImageByteFormat.rawRgba);
    });
    final center = tester.getCenter(find.byType(GlassMenuSurface));
    final width = tester.getSize(find.byKey(key)).width.round();
    final i = (center.dy.round() * width + center.dx.round()) * 4;
    final luminance =
        (data!.getUint8(i) + data.getUint8(i + 1) + data.getUint8(i + 2)) / 3;
    // White behind: a fill of ~90 % dark leaves it under ~45 of 255.
    expect(luminance, lessThan(60),
        reason: 'the menu lets the picture through (luminance $luminance)');
  });
}
