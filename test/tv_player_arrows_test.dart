import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/tv_player_arrows.dart';

TvPictureArrow _at(
  LogicalKeyboardKey key, {
  bool bar = false,
  bool options = false,
  bool live = true,
  bool catchup = false,
}) =>
    tvPictureArrow(
      key: key,
      barShown: bar,
      optionsShown: options,
      live: live,
      catchup: catchup,
    );

void main() {
  const down = LogicalKeyboardKey.arrowDown;
  const up = LogicalKeyboardKey.arrowUp;
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight;

  test('GitHub #37: Down with the bar up goes into the bar, not a zap', () {
    expect(_at(down, bar: true), TvPictureArrow.focusBar);
    expect(_at(up, bar: true), TvPictureArrow.focusBar);
    expect(_at(left, bar: true), TvPictureArrow.focusBar);
    expect(_at(right, bar: true), TvPictureArrow.focusBar);
  });

  test('the options row up takes the arrows', () {
    expect(_at(down, options: true), TvPictureArrow.focusOptions);
    expect(_at(up, options: true), TvPictureArrow.focusOptions);
  });

  test('nothing on screen (or the zap info bar alone): the usual keys', () {
    for (final key in [up, down, left, right]) {
      expect(_at(key), TvPictureArrow.normal);
    }
  });

  test('catch-up: Up / Down into the bar, Left / Right keep their meaning', () {
    expect(_at(down, bar: true, catchup: true), TvPictureArrow.focusBar);
    expect(_at(left, bar: true, catchup: true), TvPictureArrow.normal);
    expect(_at(right, bar: true, catchup: true), TvPictureArrow.normal);
  });

  test('movies keep their own arrows', () {
    expect(_at(left, bar: true, live: false), TvPictureArrow.normal);
    expect(_at(down, bar: true, live: false), TvPictureArrow.normal);
  });

  test('other keys are never taken', () {
    expect(_at(LogicalKeyboardKey.select, bar: true), TvPictureArrow.normal);
    expect(
      _at(LogicalKeyboardKey.channelDown, bar: true),
      TvPictureArrow.normal,
    );
  });
}
