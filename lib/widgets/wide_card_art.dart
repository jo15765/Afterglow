// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../utils/image_urls.dart';
import 'hd_network_image.dart';
import 'poster_card.dart';

class WideCardArt {
  WideCardArt.load(
    BuildContext context, {
    required String backdrop,
    String? logo,
    double width = PosterCard.wideCardWidth,
  }) {
    _backdrop = _hold(context, backdrop, ImageKind.backdrop,
        PosterCard.wideArtDecodeWidth(context, width));
    final logoUrl = logo;
    _logo = logoUrl == null || logoUrl.isEmpty
        ? null
        : _hold(context, logoUrl, ImageKind.poster,
            PosterCard.wideLogoDecodeWidth(context, width));
    ready = _whenReady();
    unawaited(ready.then((ok) => _result = ok));
  }

  static const warmAfter = Duration(milliseconds: 300);

  static const logoGrace = Duration(seconds: 1);

  @visibleForTesting
  static Future<bool> Function(String url)? debugLoad;

  late final _Hold _backdrop;
  _Hold? _logo;

  late final Future<bool> ready;
  bool? _result;

  bool? get result => _result;

  Future<bool> _whenReady() async {
    if (!await _backdrop.loaded) return false;
    final logo = _logo;
    if (logo != null) {
      await logo.loaded.timeout(logoGrace, onTimeout: () => false);
    }
    return !_released;
  }

  bool _released = false;

  void release() {
    _released = true;
    _backdrop.release();
    _logo?.release();
  }

  static _Hold _hold(
      BuildContext context, String url, ImageKind kind, int decodeWidth) {
    final fake = debugLoad;
    if (fake != null) return _Hold(fake(url), null);
    final hold = HdImageHold.load(context,
        url: url, kind: kind, decodeWidth: decodeWidth);
    return _Hold(hold.loaded, hold);
  }
}

class _Hold {
  _Hold(this.loaded, this.hold);
  final Future<bool> loaded;
  final HdImageHold? hold;
  void release() => hold?.release();
}
