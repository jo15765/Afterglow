import '../utils/focus_look.dart';
import '../utils/refined_finish.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../utils/image_urls.dart';
import '../utils/wide_art_queue.dart';
import 'hd_network_image.dart';
import 'hold_to_activate.dart';
import '../utils/desktop_platform.dart';
import 'ink_layer.dart';

class PosterCard extends StatefulWidget {
  const PosterCard({
    super.key,
    required this.title,
    required this.imageUrl,
    required this.onTap,
    required this.onFocusGained,
    this.rating,
    this.watched = false,
    this.progressFraction,
    this.focusNode,
    this.isFavorite = false,
    this.ready = false,
    this.fetching = false,
    this.tag,
    this.tagStrong = false,
    this.onToggleFavorite,
    this.cardWidth = PosterCard.width,
    this.cardPosterHeight = PosterCard.posterHeight,
    this.fit = BoxFit.cover,
    this.sourceLabel,
    this.tapToPreview = false,
    this.wideWidth,
    this.wideImageUrl,
    this.wideLogoUrl,
    this.wideVideo,
    this.wideStyle = false,
    this.backdropUrl,
    this.artKey,
    this.loadBackdrop,
    this.onHover,
    this.onSelect,
  });

  final ValueChanged<bool>? onHover;

  final VoidCallback? onSelect;

  final bool wideStyle;
  final String? backdropUrl;
  final String? artKey;
  final Future<String?> Function()? loadBackdrop;

  final double? wideWidth;
  final String? wideImageUrl;
  final String? wideLogoUrl;

  final Widget? wideVideo;

  static const double wideCardWidth = posterHeight * 16 / 9;

  static int wideArtDecodeWidth(BuildContext context, double width) =>
      HdNetworkImage.cardDecodeWidth(context, width);
  static int wideLogoDecodeWidth(BuildContext context, double width) =>
      HdNetworkImage.cardDecodeWidth(context, width * 0.65);

  static const double wideStyleScale = 1.1;
  static const double wideStylePosterHeight = posterHeight * wideStyleScale;
  static const double wideStyleWidth = wideStylePosterHeight * 16 / 9;
  static const double wideStyleHeight =
      wideStylePosterHeight + titleHeight * wideStyleScale;

  final bool tapToPreview;

  static const double width = 84;
  static const double posterHeight = 120;
  static const double titleHeight = 30;
  static const double height = posterHeight + titleHeight;

  static const double sourceHeight = 14;

  final String title;

  final String? sourceLabel;
  final String? imageUrl;
  final String? rating;
  final VoidCallback onTap;
  final VoidCallback onFocusGained;

  final FocusNode? focusNode;

  final bool watched;

  final double? progressFraction;

  final bool isFavorite;

  final bool ready;

  final bool fetching;

  final String? tag;
  final bool tagStrong;
  final VoidCallback? onToggleFavorite;

  final double cardWidth;
  final double cardPosterHeight;

  final BoxFit fit;

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _focused = false;
  bool _hovered = false;

  void _setHovered(bool hovered) {
    if (widget.onHover == null || hovered == _hovered) return;
    setState(() => _hovered = hovered);
    widget.onHover!(hovered);
  }

  void _desktopClick() {
    final select = widget.onSelect;
    if (select == null) {
      _effectiveFocusNode.requestFocus();
    } else if (_focused) {
      widget.onTap();
    } else {
      select();
      _effectiveFocusNode.requestFocus();
    }
  }

  FocusNode? _ownedFocusNode;
  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode());

  String? _loadedBackdrop;
  Timer? _artTimer;
  String? _askedKey;

  String? get _backdrop {
    final given = widget.backdropUrl;
    if (given != null && given.isNotEmpty) return given;
    return _loadedBackdrop;
  }

  @override
  void initState() {
    super.initState();
    _askForArt();
  }

  @override
  void didUpdateWidget(PosterCard old) {
    super.didUpdateWidget(old);
    if (old.artKey != widget.artKey || old.wideStyle != widget.wideStyle) {
      _dropArtRequest();
      _loadedBackdrop = null;
      _askForArt();
    }
  }

  void _askForArt() {
    final key = widget.artKey;
    final load = widget.loadBackdrop;
    if (!widget.wideStyle || key == null || load == null) return;
    if (_backdrop != null) return;
    _artTimer = Timer(WideArtQueue.dwell, () {
      _askedKey = key;
      WideArtQueue.instance.request(key, load)?.then((url) {
        if (!mounted || widget.artKey != key) return;
        if (url != null && url.isNotEmpty) {
          setState(() => _loadedBackdrop = url);
        }
      });
    });
  }

  void _dropArtRequest() {
    _artTimer?.cancel();
    _artTimer = null;
    final key = _askedKey;
    if (key != null) WideArtQueue.instance.cancel(key);
    _askedKey = null;
  }

  @override
  void dispose() {
    _dropArtRequest();
    _ownedFocusNode?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quiet = FocusLook.of(context);
    final scheme = Theme.of(context).colorScheme;
    final wide = widget.wideWidth != null;
    final cardWidth = widget.wideWidth ?? widget.cardWidth;
    final wideBackdrop = widget.wideStyle ? _backdrop : null;

    final posterBeside = widget.wideStyle && wideBackdrop == null;
    final imageUrl = wide
        ? (widget.wideImageUrl ?? widget.imageUrl)
        : (wideBackdrop ?? widget.imageUrl);
    final hasImage = imageUrl != null && imageUrl.isNotEmpty;
    final logoUrl = wide ? widget.wideLogoUrl : null;
    final showProgress = !widget.watched && widget.progressFraction != null;

    final scale = widget.wideStyle
        ? widget.cardPosterHeight / PosterCard.posterHeight
        : widget.cardWidth / PosterCard.width;
    final titleHeight = PosterCard.titleHeight * scale;
    final sourceHeight =
        widget.sourceLabel == null ? 0.0 : PosterCard.sourceHeight * scale;

    final card = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: InkLayer(
          child: InkWell(
        focusNode: _effectiveFocusNode,
        borderRadius: BorderRadius.circular(10),

        focusColor: Colors.transparent,

        onTap: isDesktop
            ? _desktopClick
            : widget.tapToPreview
                ? () => _focused
                    ? widget.onTap()
                    : _effectiveFocusNode.requestFocus()
                : widget.onTap,
        onDoubleTap:
            (isDesktop && widget.onSelect == null) || widget.tapToPreview
                ? widget.onTap
                : null,

        hoverColor: widget.onHover == null ? null : Colors.transparent,
        onHover: widget.onHover == null ? null : _setHovered,
        onFocusChange: (f) {
          setState(() => _focused = f);
          if (f) widget.onFocusGained();
        },
        child: AnimatedScale(

          scale: FocusLook.zoom(
              context,
              _focused
                  ? (wide || widget.wideStyle ? 1.04 : 1.10)
                  : (_hovered ? 1.05 : 1.0)),
          duration:
              FocusLook.duration(context, const Duration(milliseconds: 150)),
          curve: Curves.easeOut,
          child: SizedBox(
            width: cardWidth,
            height: widget.cardPosterHeight + titleHeight + sourceHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: cardWidth,
                  height: widget.cardPosterHeight,
                  foregroundDecoration: RefinedFinish.artworkRim(
                      context, BorderRadius.circular(10),
                      focused: _focused),

                  decoration: quiet
                      ? (_focused
                          ? FocusLook.card(BorderRadius.circular(10))
                              .copyWith(color: Colors.grey.shade900)
                          : BoxDecoration(
                              color: Colors.grey.shade900,
                              borderRadius: BorderRadius.circular(10),
                              border: _hovered
                                  ? Border.all(
                                      color: Colors.white70, width: 1.5)
                                  : null))
                      : RefinedFinish.decorate(
                      context,
                      BoxDecoration(
                        color: Colors.grey.shade900,
                        borderRadius: BorderRadius.circular(10),
                        border: _focused
                            ? Border.all(color: scheme.primary, width: 3)
                            : _hovered
                                ? Border.all(color: Colors.white70, width: 1.5)
                                : null,

                        boxShadow: GlassBlur.shadows(_focused
                            ? [
                                BoxShadow(
                                  color: Color.lerp(scheme.primary,
                                          scheme.secondary, 0.5)!
                                      .withValues(alpha: 0.6),
                                  blurRadius: 18,
                                  spreadRadius: 1,
                                ),
                              ]
                            : null),
                      ),
                      focused: _focused,
                      artwork: true),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      if (hasImage && posterBeside) ...[

                        Positioned.fill(
                          child: HdNetworkImage(
                            url: imageUrl,
                            kind: ImageKind.poster,
                            fit: BoxFit.cover,
                            decodeWidth: 24,
                            errorWidget: (_) => const SizedBox.shrink(),
                          ),
                        ),
                        const Positioned.fill(
                          child: ColoredBox(color: Color(0x99000000)),
                        ),
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: widget.cardPosterHeight * 0.68,
                          child: HdNetworkImage(
                            url: imageUrl,
                            kind: ImageKind.poster,
                            fit: BoxFit.cover,
                            decodeWidth: HdNetworkImage.cardDecodeWidth(
                                context, widget.cardPosterHeight * 0.68),
                            fadeInDuration: const Duration(milliseconds: 250),
                            errorWidget: (_) => const _PosterFallbackIcon(),
                          ),
                        ),
                      ] else if (hasImage)
                        Positioned.fill(
                          child: HdNetworkImage(

                            key: ValueKey(imageUrl),
                            url: imageUrl,
                            kind: (wide && widget.wideImageUrl != null) ||
                                    wideBackdrop != null
                                ? ImageKind.backdrop
                                : ImageKind.poster,
                            fit: widget.fit,

                            decodeWidth: PosterCard.wideArtDecodeWidth(
                                context, cardWidth),

                            fadeInDuration: const Duration(milliseconds: 250),
                            errorWidget: (_) => const _PosterFallbackIcon(),
                          ),
                        )
                      else
                        const _PosterFallbackIcon(),
                      if ((wide || widget.wideStyle) &&
                          widget.wideVideo != null)
                        Positioned.fill(child: widget.wideVideo!),
                      if (logoUrl != null)
                        Positioned(
                          left: 10,
                          right: cardWidth * 0.35,
                          bottom: showProgress ? 26 : 8,
                          height: widget.cardPosterHeight * 0.32,
                          child: HdNetworkImage(
                            url: logoUrl,
                            kind: ImageKind.poster,
                            fit: BoxFit.contain,
                            alignment: Alignment.bottomLeft,
                            decodeWidth: PosterCard.wideLogoDecodeWidth(
                                context, cardWidth),
                            fadeInDuration: const Duration(milliseconds: 200),
                            errorWidget: (_) => const SizedBox.shrink(),
                          ),
                        ),
                      if (widget.watched)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Icon(Icons.check_circle,
                              color: scheme.primary,
                              size: 18,
                              shadows: GlassBlur.shadows(const [
                                Shadow(color: Colors.black, blurRadius: 4),
                              ])),
                        )
                      else if (widget.ready || widget.fetching)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: widget.ready
                                  ? scheme.primary
                                  : Colors.black.withValues(alpha: 0.75),
                              border: widget.ready
                                  ? null
                                  : Border.all(color: scheme.primary),
                              borderRadius: BorderRadius.circular(4),
                              boxShadow: GlassBlur.shadows(const [
                                BoxShadow(color: Colors.black54, blurRadius: 4),
                              ]),
                            ),
                            child: Text(
                              widget.ready ? tr('Ready') : tr('Fetching…'),
                              style: TextStyle(
                                  color: widget.ready
                                      ? scheme.onPrimary
                                      : scheme.primary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                        )
                      else if (widget.tag != null)
                        Positioned(
                          top: 4,
                          left: 4,
                          right: widget.isFavorite ? 22 : 4,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: widget.tagStrong
                                    ? scheme.primary
                                    : Colors.black.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(4),
                                boxShadow: GlassBlur.shadows(const [
                                  BoxShadow(
                                      color: Colors.black54, blurRadius: 4),
                                ]),
                              ),
                              child: Text(
                                widget.tag!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: widget.tagStrong
                                        ? scheme.onPrimary
                                        : scheme.primary,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        )
                      else if (widget.rating != null)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.75),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '★ ${widget.rating}',
                              style: const TextStyle(
                                  color: Colors.amber,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),

                      if (widget.isFavorite)
                        Positioned(
                          top: widget.watched ? 26 : 4,
                          right: 4,
                          child: Icon(Icons.star,
                              color: Colors.amber,
                              size: 16,
                              shadows: GlassBlur.shadows([
                                const Shadow(
                                    color: Colors.black, blurRadius: 4),
                              ])),
                        ),
                      if (showProgress)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: ClipRRect(
                            borderRadius: const BorderRadius.only(
                              bottomLeft: Radius.circular(10),
                              bottomRight: Radius.circular(10),
                            ),

                            child: ColoredBox(
                              color: Colors.black.withValues(alpha: 0.78),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(4, 2, 4, 3),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${(widget.progressFraction! * 100).round()}%',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold,
                                        height: 1.0,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(2),
                                      child: LinearProgressIndicator(
                                        value: widget.progressFraction,
                                        minHeight: 4,
                                        backgroundColor: Colors.white24,
                                        color: scheme.secondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: titleHeight,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      widget.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _focused
                            ? FocusLook.focusedText(context, scheme.primary)
                            : Colors.white,
                        fontSize: 11 * scale,
                        fontWeight:
                            _focused ? FontWeight.bold : FontWeight.normal,
                        height: 1.15,
                      ),
                    ),
                  ),
                ),
                if (widget.sourceLabel != null)
                  SizedBox(
                    height: sourceHeight,
                    child: Text(
                      widget.sourceLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 9.5 * scale,
                        height: 1.2,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      )),
    );

    final onToggleFavorite = widget.onToggleFavorite;
    if (onToggleFavorite == null) return card;
    return HoldToActivate(
        onTap: widget.onTap, onHold: onToggleFavorite, child: card);
  }
}

class _PosterFallbackIcon extends StatelessWidget {
  const _PosterFallbackIcon();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.grey.shade800,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: const Icon(Icons.movie_creation_outlined,
          color: Colors.white38, size: 40),
    );
  }
}
