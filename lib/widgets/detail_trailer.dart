import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mv;
import 'package:provider/provider.dart';
import 'package:video_player_hdr/video_player_hdr.dart';

import '../models/archive_models.dart';
import '../models/trailer.dart';
import '../models/youtube_embed.dart';
import '../services/archive_service.dart';
import '../services/desktop_mini_player.dart';
import '../services/device_memory_service.dart';
import '../services/desktop_stream_setup.dart';
import '../services/music/music_player.dart';
import '../services/playback_service.dart';
import '../services/trailer_service.dart';
import '../services/youtube_streams.dart';
import '../utils/app_store.dart';
import '../utils/route_observer.dart';
import 'top_notice_overlay.dart';
import 'youtube_platform_view.dart';
import 'detail_header.dart';
import '../utils/desktop_platform.dart';

/// One opt-in preview per detail route. Never uses the main playback service,
/// history, tracking, resume positions or the episode queue for its trailer.
class DetailTrailer extends StatefulWidget {
  const DetailTrailer(
      {super.key,
      required this.enabled,
      required this.request,
      required this.child,
      this.resolve,
      this.youtubeStream,
      this.youtubeBuilder});
  final bool enabled;
  final TrailerRequest request;
  final Widget child;
  final Future<Uri?> Function(TrailerRequest, List<ArchiveSource>)? resolve;

  /// A YouTube trailer's own files ([YouTubeStreams]); tests pass one.
  final Future<YouTubeTrailerStream?> Function(String videoId)? youtubeStream;
  final YouTubeViewBuilder? youtubeBuilder;

  @override
  State<DetailTrailer> createState() => DetailTrailerState();
}

class DetailTrailerState extends State<DetailTrailer>
    with RouteAware, WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final _fade = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 650));
  var _playerKey = GlobalKey<TrailerVideoState>();
  PageRoute<void>? _route;

  /// What plays: a YouTube trailer's own file when we have it ([_found]
  /// stays the YouTube link, kept as [_youtubeFallback] in case the file
  /// won't play), else the trailer link itself.
  Uri? _uri;
  Uri? _found;
  Uri? _youtubeFallback;
  TrailerRequest? _activeRequest;
  bool _picture = false;

  /// YouTube's web player stands in because YouTube's bot check refused
  /// the file ([YouTubeStreams.botCheck]): it is usually refused there too.
  bool _botFallback = false;
  Future<void>? _pausing;
  bool _foreground = true, _visible = true, _stopped = false, _finished = false;
  int _generation = 0;
  String? _signature;
  Future<void> _closing = Future.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.watch<ArchiveService?>();
    final route = ModalRoute.of(context);
    if (route != _route && route is PageRoute<void>) {
      appRouteObserver.unsubscribe(this);
      _route = route;
      appRouteObserver.subscribe(this, route);
    }
    _visible = route?.isCurrent ?? true;
    _schedule();
  }

  @override
  void didUpdateWidget(DetailTrailer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request.cacheKey != widget.request.cacheKey) {
      _finished = false;
    }
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.request.cacheKey != widget.request.cacheKey) {
      ++_generation;
    }
    _schedule();
  }

  void _schedule() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refresh());
    });
  }

  Future<void> _closePlayer() {
    final player = _playerKey.currentState;
    return _closing = _closing.then((_) => player?.close());
  }

  /// Awaited before movie/episode/manual-trailer startup, including stream
  /// pickers. Route notifications alone arrive too late for await play().
  Future<void> stop() async {
    _stopped = true;
    _fade.reset();
    ++_generation;
    final closing = _closePlayer();
    if (mounted) {
      setState(() {
        _uri = null;
        _found = null;
        _youtubeFallback = null;
      });
    }
    await closing;
    try {
      await _pausing;
    } catch (_) {/* A failed live pause must not prevent the selected movie. */}
  }

  bool _sameTitle(TrailerRequest a, TrailerRequest b) =>
      a.title == b.title &&
      a.series == b.series &&
      (a.year == null || b.year == null || a.year == b.year) &&
      (a.imdbId == null || b.imdbId == null || a.imdbId == b.imdbId) &&
      (a.tmdbId == null || b.tmdbId == null || a.tmdbId == b.tmdbId);

  Future<void> _clearPreview() {
    final closing = _closePlayer();
    _fade.reset();
    setState(() {
      _uri = null;
      _found = null;
      _youtubeFallback = null;
      _picture = false;
      _botFallback = false;
      _activeRequest = null;
    });
    return closing;
  }

  Future<void> _refresh() async {
    final request = widget.request;
    final sources = context.read<ArchiveService?>()?.enabledSources ??
        const <ArchiveSource>[];
    final allowed =
        widget.enabled && _foreground && _visible && !_stopped && !_finished;
    final signature =
        '$allowed:${request.cacheKey}:${sources.map((s) => s.key).join('|')}';
    if (_signature == signature) return;
    _signature = signature;
    final generation = ++_generation;
    // Late year/cast/provider metadata must not reload the same YouTube iframe.
    // Keep a same-title preview while resolving, then replace only if its URL changes.
    final preserve = allowed &&
        _uri != null &&
        _activeRequest != null &&
        _sameTitle(_activeRequest!, request);
    if (!preserve) await _clearPreview();
    if (!allowed || !mounted || generation != _generation) return;
    try {
      final uri = await (widget.resolve?.call(request, sources) ??
          TrailerService.instance.resolve(request, addons: sources));
      if (!mounted || generation != _generation) return;
      if (preserve) {
        if (uri == _found) {
          _activeRequest = request;
          return;
        }
        await _clearPreview();
        if (!mounted || generation != _generation) return;
      }
      if (uri == null) return;
      // A YouTube trailer plays its own file in our player (owner,
      // 2026-11-26: YouTube's web player took 6-7 s on the Homatics);
      // the web player stays the fallback.
      var play = uri;
      final youtubeId = TrailerLinks.videoId(uri.toString());
      if (youtubeId != null &&
          (widget.youtubeStream != null || YouTubeStreams.supported)) {
        final stream = await (widget.youtubeStream ??
                YouTubeStreams.instance.resolve)(youtubeId)
            .catchError((Object _) => null);
        if (!mounted || generation != _generation) return;
        if (stream?.large case final direct?) play = direct;
      }
      final botFallback = play == uri &&
          youtubeId != null &&
          widget.youtubeStream == null &&
          YouTubeStreams.instance.botCheck;
      // Apple TV has no web view for a YouTube one (direct trailers play).
      if (isAppleTv && TrailerLinks.videoId(play.toString()) != null) return;
      // Send log: a Fire TV Stick was closed for low memory right after a
      // show page's automatic trailer (4K episode just before, 2026-11-16).
      final kind = TrailerLinks.videoId(play.toString()) != null
          ? 'youtube'
          : play != uri
              ? 'youtube file'
              : 'direct ${uri.host}';
      unawaited(DeviceMemoryService.describeFree().then((free) =>
          debugPrint('Trailer: auto $kind ${free ?? ''}'.trimRight())));
      if (usesMediaKit) {
        _pausing = DesktopMiniPlayer.instance.controller?.player.pause();
      } else {
        _pausing = context.read<PlaybackService?>()?.controller?.pause();
      }
      await _pausing;
      if (mounted && generation == _generation && (_route?.isCurrent ?? true)) {
        setState(() {
          _playerKey = GlobalKey<TrailerVideoState>();
          _activeRequest = request;
          _found = uri;
          _uri = play;
          _youtubeFallback = play != uri ? uri : null;
          _botFallback = botFallback;
        });
      }
    } catch (_) {
      /* Keep existing preview/artwork; never launch another app automatically. */
    }
  }

  void _finish() {
    if (!mounted || _finished) return;
    _finished = true;
    // YouTube's player gave up too (an error, or nothing in 20 s): say why.
    if (_botFallback && !_picture) tellIfYouTubeBlocked();
    unawaited(_returnToArtwork());
  }

  /// The YouTube file wouldn't play: YouTube's own player, once.
  void _failed() {
    final fallback = _youtubeFallback;
    if (!mounted || fallback == null || _uri == null) return _finish();
    debugPrint('Trailer: file failed, YouTube player instead');
    if (TrailerLinks.videoId(fallback.toString()) case final id?) {
      YouTubeStreams.instance.forget(id);
    }
    if (isAppleTv) return _finish();
    final closing = _closePlayer();
    setState(() {
      _youtubeFallback = null;
      _playerKey = GlobalKey<TrailerVideoState>();
      _uri = fallback;
    });
    unawaited(closing);
  }

  Future<void> _returnToArtwork() async {
    final generation = _generation;
    try {
      await _fade.reverse().orCancel;
      if (mounted && generation == _generation) await _refresh();
    } on TickerCanceled {/* Leaving the page cancels the visual transition. */}
  }

  void _visibility(bool visible) {
    _visible = visible;
    if (mounted) unawaited(_refresh());
  }

  @override
  void didPushNext() => _visibility(false);
  @override
  void didPopNext() => _visibility(true);
  @override
  void didPop() => _visibility(false);
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (mounted) unawaited(_refresh());
  }

  @override
  void dispose() {
    ++_generation;
    appRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_closePlayer());
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uri = _uri;
    final preview = uri == null
        ? null
        : TrailerVideo(
            key: _playerKey,
            uri: uri,
            onFinished: _finish,
            onFailed: _failed,
            onPlaying: () {
              if (!mounted || _picture) return;
              unawaited(DeviceMemoryService.describeFree().then((free) =>
                  debugPrint('Trailer: playing ${free ?? ''}'.trimRight())));
              _picture = true;
              _fade.forward();
            },
            youtubeBuilder: widget.youtubeBuilder);
    // Keep the detail subtree in the same place throughout lookup/playback so
    // poster, text, scrolling and remote focus never jump to another layout.
    return AnimatedBuilder(
        animation: _fade,
        builder: (context, _) {
          final progress = Curves.easeInOut.transform(_fade.value);
          return Stack(fit: StackFit.expand, children: [
            Positioned.fill(
                child: IgnorePointer(
                    child: ExcludeFocus(
                        child: SizedBox.expand(
                            key: const ValueKey('detail-trailer-video'),
                            child: preview ?? const SizedBox.shrink())))),
            // Fade a Flutter cover, never the platform video surface itself.
            // Fractional platform-view opacity can require expensive readback.
            Positioned.fill(
                child: IgnorePointer(
                    child: ColoredBox(
                        key: const ValueKey('detail-trailer-cover'),
                        color: Colors.black.withValues(alpha: 1 - progress)))),
            Positioned.fill(
                child: IgnorePointer(
                    child: ColoredBox(
                        color:
                            Colors.black.withValues(alpha: .20 * progress)))),
            Positioned.fill(
                key: const ValueKey('detail-trailer-content'),
                child: DetailTrailerBackdrop(
                    playing: _picture && uri != null,
                    progress: progress,
                    child: widget.child)),
          ]);
        });
  }
}

/// One trailer in its own player: our player for a file (Android texture /
/// computers' mpv), YouTube's web player for a YouTube link. Never touches
/// the main playback service, history or resume positions. Title pages
/// ([DetailTrailer]), Media Hub's focused card and V-Musik's full-screen
/// music video (MusicVideoScreen, which drives it through
/// [TrailerVideoState]'s controls) use it.
class TrailerVideo extends StatefulWidget {
  const TrailerVideo(
      {super.key,
      required this.uri,
      required this.onFinished,
      required this.onPlaying,
      this.onFailed,
      this.youtubeBuilder,
      this.fit = BoxFit.cover});
  final Uri uri;
  final VoidCallback onFinished;
  final VoidCallback onPlaying;

  /// The file didn't play (an error before or while playing; also the
  /// 20 s start timeout). Without it: [onFinished].
  final VoidCallback? onFailed;
  final YouTubeViewBuilder? youtubeBuilder;

  /// How a file's picture fills the box: a trailer behind a page covers it;
  /// a music video on its own shows all of it ([BoxFit.contain]).
  final BoxFit fit;
  @override
  State<TrailerVideo> createState() => TrailerVideoState();
}

class TrailerVideoState extends State<TrailerVideo> {
  VideoPlayerHdrController? _android;
  mk.Player? _windows;
  mv.VideoController? _windowsVideo;
  Future<void> Function(String)? _execute;
  StreamSubscription<bool>? _completed;
  StreamSubscription<String>? _errors;
  Timer? _timeout;
  Future<void>? _closed;
  late final String? _youtube = TrailerLinks.videoId(widget.uri.toString());
  late final YouTubeEmbedDocument? _document =
      _youtube == null ? null : YouTubeEmbedDocument(_youtube, controls: false);
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(const Duration(seconds: 20), _failed);
    // V-Musik: a trailer plays with sound, so the music pauses (owner:
    // never both). Its player (file or YouTube's) isn't PlaybackService's
    // and doesn't go through openDesktopStream (alpha 1195 review).
    if (MusicPlayer.supported || MusicPlayer.serverOnly) {
      unawaited(MusicPlayer.instance.pauseForVideo());
    }
    if (_youtube == null) unawaited(_initialize());
  }

  void _failed() => (widget.onFailed ?? widget.onFinished)();

  Future<void> _initialize() async {
    try {
      if (usesMediaKitTarget) {
        final player = _windows = newDesktopPlayer();
        _windowsVideo = desktopVideoController(player, tag: 'trailer');
        _completed = player.stream.completed.listen((done) {
          if (done && _closed == null) widget.onFinished();
        });
        _errors = player.stream.error.listen((_) {
          if (_closed == null) _failed();
        });
        await player.setVolume(100);
        if (_closed != null) return;
        await player.open(mk.Media(widget.uri.toString()));
      } else {
        final controller = _android = VideoPlayerHdrController.networkUrl(
            widget.uri,
            // YouTube's HD trailers come as an HLS playlist.
            formatHint:
                widget.uri.path.endsWith('.m3u8') ? VideoFormat.hls : null,
            videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
            viewType: VideoViewType.textureView);
        await controller.initialize();
        if (_closed != null) return;
        await controller.setVolume(1);
        if (_closed != null) return;
        controller.addListener(_androidChanged);
        await controller.play();
      }
      if (!mounted || _closed != null) return;
      _timeout?.cancel();
      setState(() => _ready = true);
      widget.onPlaying();
    } catch (_) {
      if (mounted && _closed == null) _failed();
    }
  }

  void _androidChanged() {
    final value = _android!.value;
    if (_closed != null) return;
    if (value.hasError) {
      _failed();
    } else if (value.isCompleted) {
      widget.onFinished();
    }
  }

  void _event(Object? event) {
    if (!mounted || _closed != null || event is! Map) return;
    if (event['type'] == 'playing') {
      _timeout?.cancel();
      widget.onPlaying();
    }
    if (event['type'] == 'error' || event['type'] == 'ended') {
      widget.onFinished();
    }
  }

  // Driven from outside by V-Musik's full-screen music video: play / pause,
  // seek, and where the video is (its song carries on from there). YouTube's
  // web player (a link, not a file) takes its own commands and doesn't say
  // where it is.

  /// Where the file is; null before it plays and in YouTube's web player.
  Duration? get position {
    if (!_ready) return null;
    return _android?.value.position ?? _windows?.state.position;
  }

  /// The file's length; null while unknown and in YouTube's web player.
  Duration? get duration {
    if (!_ready) return null;
    final length = _android?.value.duration ?? _windows?.state.duration;
    return length == null || length <= Duration.zero ? null : length;
  }

  /// Whether the file plays (not paused); null in YouTube's web player.
  bool? get playing {
    if (!_ready) return null;
    return _android?.value.isPlaying ?? _windows?.state.playing;
  }

  /// Play / pause (YouTube's web player: its own toggle).
  Future<void> togglePlay() async {
    if (_closed != null) return;
    final android = _android, windows = _windows;
    if (_document != null) return _web('toggle');
    if (!_ready) return;
    if (android != null) {
      await (android.value.isPlaying ? android.pause() : android.play());
    } else if (windows != null) {
      await windows.playOrPause();
    }
  }

  Future<void> pause() async {
    if (_closed != null) return;
    if (_document != null) return _web('pause');
    if (!_ready) return;
    await _android?.pause();
    await _windows?.pause();
  }

  /// [delta] from here, inside the file (YouTube's web player: 10 s back or
  /// forward, its own step).
  Future<void> seekBy(Duration delta) async {
    if (_closed != null) return;
    if (_document != null) return _web(delta.isNegative ? 'back' : 'forward');
    final at = position;
    if (at != null) await seekTo(at + delta);
  }

  /// A place in the file (nothing in YouTube's web player).
  Future<void> seekTo(Duration to) async {
    if (_closed != null || !_ready) return;
    final length = duration;
    var target = to < Duration.zero ? Duration.zero : to;
    if (length != null && target > length) target = length;
    await _android?.seekTo(target);
    await _windows?.seek(target);
  }

  Future<void> _web(String command) async {
    try {
      await _execute
          ?.call(YouTubeEmbedDocument.command(command))
          .timeout(const Duration(seconds: 2));
    } catch (_) {/* The web view may be closing. */}
  }

  Future<void> close() =>
      _closed ??= _disposePlayers().catchError((Object _) {});
  Future<void> _disposePlayers() async {
    debugPrint('Trailer: closed');
    _timeout?.cancel();
    try {
      await _execute
          ?.call(YouTubeEmbedDocument.command('pause'))
          .timeout(const Duration(seconds: 2));
    } catch (_) {/* Closing view. */}
    await _completed?.cancel();
    await _errors?.cancel();
    _android?.removeListener(_androidChanged);
    // A failed native create can leave the plugin's creation future pending.
    // Late initialization is already guarded by _closed; never hang Play on it.
    await _android?.dispose().timeout(const Duration(seconds: 3));
    final windows = _windows;
    if (windows != null) {
      await disposeDesktopPlayer(windows).timeout(const Duration(seconds: 3));
    }
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_document case final document?) {
      return (widget.youtubeBuilder ??
              (doc, controller, event) => YouTubePlatformView(
                  document: doc, onController: controller, onEvent: event))(
          document, (execute) => _execute = execute, _event);
    }
    if (!_ready) return const SizedBox.shrink();
    final Widget video;
    if (_windowsVideo case final controller?) {
      video = mv.Video(
          controller: controller,
          controls: mv.NoVideoControls,
          fit: widget.fit);
    } else {
      final controller = _android!;
      video = FittedBox(
          fit: widget.fit,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
              width: controller.value.size.width,
              height: controller.value.size.height,
              child: VideoPlayerHdr(controller)));
    }
    return IgnorePointer(child: ExcludeFocus(child: video));
  }
}

/// YouTube's bot check stopped a trailer ([YouTubeStreams.botCheck]): say
/// why at the top of the screen, like Tuliprox's busy notice, once per
/// block. Media Hub cards right away (nothing else is tried there), title
/// pages once YouTube's own player gave up too.
void tellIfYouTubeBlocked() {
  if (kAppStoreBinary) return;
  if (!YouTubeStreams.instance.takeBotNotice()) return;
  debugPrint("Trailer: told the viewer about YouTube's bot check");
  TopNotice.show(youTubeBotCheckMessage(),
      duration: const Duration(seconds: 10));
}
