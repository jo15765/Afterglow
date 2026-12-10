import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/video_fit.dart';
import 'package:nox_iptv/widgets/fitted_picture_box.dart';

/// The full-screen player's picture box on computers / iPhone
/// (DesktopPlayerScreen._video): under the player's tight, screen-sized
/// parent every picture mode must keep its own size. Before, the box grew
/// back to the whole screen and the picture was stretched in every mode.
void main() {
  const screen = Size(1920, 1080);
  const key = Key('picture');

  /// The player's layout: a full-screen Stack (tight), a clip, the pane's
  /// size, the box for [fit] of a [ratio] picture.
  Future<Rect> place(WidgetTester tester, VideoFit fit, double ratio,
      {bool plain = false}) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(fit: StackFit.expand, children: [
        ClipRect(
          child: LayoutBuilder(builder: (context, c) {
            final box = fit.sizeIn(c.biggest, ratio);
            const picture = SizedBox(key: key);
            // [plain]: the OverflowBox as it was, for the before / after.
            return plain
                ? OverflowBox(
                    maxWidth: double.infinity,
                    maxHeight: double.infinity,
                    child: SizedBox.fromSize(size: box, child: picture))
                : FittedPictureBox(size: box, child: picture);
          }),
        ),
      ]),
    ));
    return tester.getRect(find.byKey(key));
  }

  testWidgets('before: a fitted 4:3 picture was stretched to the screen',
      (tester) async {
    expect(await place(tester, VideoFit.fit, 4 / 3, plain: true),
        Offset.zero & screen);
  });

  testWidgets('Fit: a 4:3 picture keeps its shape, bars left and right',
      (tester) async {
    expect(await place(tester, VideoFit.fit, 4 / 3),
        const Rect.fromLTWH(240, 0, 1440, 1080));
  });

  testWidgets('Fit: a 2.39 film keeps its shape, bars above and below',
      (tester) async {
    final r = await place(tester, VideoFit.fit, 2.39);
    expect(r.width, 1920);
    expect(r.height, closeTo(1920 / 2.39, 0.01));
    expect(r.center.dx, closeTo(960, 0.01));
    expect(r.center.dy, closeTo(540, 0.01));
  });

  testWidgets('Stretched fills the screen', (tester) async {
    expect(await place(tester, VideoFit.stretch, 4 / 3), Offset.zero & screen);
  });

  testWidgets('Crop and the zooms spill past the edges, centred',
      (tester) async {
    final crop = await place(tester, VideoFit.crop, 4 / 3);
    expect(crop, const Rect.fromLTWH(0, -180, 1920, 1440));
    for (final fit in [VideoFit.zoom, VideoFit.cinema]) {
      final r = await place(tester, fit, 16 / 9);
      expect(r.width, greaterThan(1920), reason: fit.name);
      expect(r.center.dx, closeTo(960, 0.01), reason: fit.name);
      expect(r.center.dy, closeTo(540, 0.01), reason: fit.name);
    }
  });

  testWidgets('Fit height / Fit width follow their side', (tester) async {
    final height = await place(tester, VideoFit.fitHeight, 4 / 3);
    expect(height.height, 1080);
    expect(height.width, 1440);
    final width = await place(tester, VideoFit.fitWidth, 4 / 3);
    expect(width.width, 1920);
    expect(width.height, 1440);
  });

  testWidgets('a 16:9 picture on a 16:9 screen fills it in Fit',
      (tester) async {
    expect(await place(tester, VideoFit.fit, 16 / 9), Offset.zero & screen);
  });
}
