import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../utils/image_urls.dart';
import '../services/image_diagnostics.dart';

class HdNetworkImage extends StatelessWidget {
  const HdNetworkImage({
    super.key,
    required this.url,
    required this.kind,
    required this.decodeWidth,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.fadeInDuration = const Duration(milliseconds: 500),
    this.errorWidget,
    this.onLoaded,
    this.onFailed,
  });

  final String url;
  final ImageKind kind;
  final int decodeWidth;
  final BoxFit fit;
  final Alignment alignment;
  final Duration fadeInDuration;
  final Widget Function(BuildContext context)? errorWidget;

  final VoidCallback? onLoaded;

  final VoidCallback? onFailed;

  static int cardDecodeWidth(BuildContext context, double logicalWidth,
          {double oversample = 1.2}) =>
      math.max(
          1,
          (logicalWidth * MediaQuery.of(context).devicePixelRatio * oversample)
              .round());

  static int screenDecodeWidth(BuildContext context, double logicalWidth) {
    final px = (logicalWidth * MediaQuery.of(context).devicePixelRatio).round();
    return px.clamp(1, Platform.isAndroid ? 1920 : 3840);
  }

  @override
  Widget build(BuildContext context) {
    final hd = hdImageUrl(url, kind, decodeWidth);
    Widget fallback(BuildContext c) {
      onFailed?.call();
      return errorWidget?.call(c) ?? const SizedBox.shrink();
    }

    final loaded = onLoaded;
    ImageWidgetBuilder? builder;
    if (loaded != null) {
      builder = (c, provider) {
        loaded();
        return Image(image: provider, fit: fit, alignment: alignment);
      };
    }
    return CachedNetworkImage(
      imageUrl: hd,
      fit: fit,
      alignment: alignment,
      memCacheWidth: decodeWidth,
      fadeInDuration: fadeInDuration,
      imageBuilder: builder,
      errorWidget: (c, failedUrl, error) {
        ImageDiagnostics.failure(failedUrl, error);
        return hd == url
            ? fallback(c)

            : CachedNetworkImage(
                imageUrl: url,
                fit: fit,
                alignment: alignment,
                memCacheWidth: decodeWidth,
                fadeInDuration: fadeInDuration,
                imageBuilder: builder,
                errorWidget: (c2, failedUrl, error) {
                  ImageDiagnostics.failure(failedUrl, error);
                  return fallback(c2);
                },
              );
      },
    );
  }
}

class HdSwapImage extends StatefulWidget {
  const HdSwapImage({
    super.key,
    required this.url,
    required this.kind,
    required this.decodeWidth,
    this.alignment = Alignment.center,
    this.fadeInDuration = const Duration(milliseconds: 300),
  });

  final String url;
  final ImageKind kind;
  final int decodeWidth;
  final Alignment alignment;
  final Duration fadeInDuration;

  @override
  State<HdSwapImage> createState() => _HdSwapImageState();
}

class _HdSwapImageState extends State<HdSwapImage> {

  String? _previous;
  ImageKind? _previousKind;
  Timer? _dropTimer;

  @override
  void didUpdateWidget(HdSwapImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _dropTimer?.cancel();
      _dropTimer = null;
      _previous = old.url;
      _previousKind = old.kind;
    }
  }

  @override
  void dispose() {
    _dropTimer?.cancel();
    super.dispose();
  }

  void _scheduleDrop() {
    if (_previous == null || _dropTimer != null) return;
    _dropTimer =
        Timer(widget.fadeInDuration + const Duration(milliseconds: 100), () {
      if (mounted) setState(() => _previous = null);
      _dropTimer = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final previous = _previous;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (previous != null)
          HdNetworkImage(
            key: ValueKey('prev:$previous'),
            url: previous,
            kind: _previousKind ?? widget.kind,
            decodeWidth: widget.decodeWidth,
            alignment: widget.alignment,
            fadeInDuration: Duration.zero,
          ),
        HdNetworkImage(
          key: ValueKey(widget.url),
          url: widget.url,
          kind: widget.kind,
          decodeWidth: widget.decodeWidth,
          alignment: widget.alignment,
          fadeInDuration: widget.fadeInDuration,
          onLoaded: _scheduleDrop,
          onFailed: _scheduleDrop,
        ),
      ],
    );
  }
}

class HdImageHold {
  HdImageHold._();

  late final Future<bool> loaded;

  final List<(ImageStream, ImageStreamListener)> _streams = [];
  final List<Completer<bool>> _pending = [];
  bool _released = false;

  static HdImageHold load(
    BuildContext context, {
    required String url,
    required ImageKind kind,
    required int decodeWidth,
  }) {
    final config = createLocalImageConfiguration(context);
    final hold = HdImageHold._();
    final hd = hdImageUrl(url, kind, decodeWidth);
    hold.loaded = () async {
      if (await hold._listen(config, hd, decodeWidth)) return true;
      if (hd == url || hold._released) return false;
      return hold._listen(config, url, decodeWidth);
    }();
    return hold;
  }

  Future<bool> _listen(ImageConfiguration config, String url, int width) {
    final done = Completer<bool>();
    _pending.add(done);
    final stream =
        ResizeImage.resizeIfNeeded(width, null, CachedNetworkImageProvider(url))
            .resolve(config);
    final listener = ImageStreamListener(
      (_, __) {
        if (!done.isCompleted) done.complete(true);
      },
      onError: (error, _) {
        ImageDiagnostics.failure(url, error);
        if (!done.isCompleted) done.complete(false);
      },
    );
    stream.addListener(listener);
    _streams.add((stream, listener));
    return done.future;
  }

  void release() {
    if (_released) return;
    _released = true;
    for (final (stream, listener) in _streams) {
      stream.removeListener(listener);
    }
    _streams.clear();
    for (final done in _pending) {
      if (!done.isCompleted) done.complete(false);
    }
    _pending.clear();
  }
}
