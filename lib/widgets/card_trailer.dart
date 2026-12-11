import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../models/trailer.dart';
import '../services/app_preferences.dart';
import '../services/apple_trailers.dart';
import '../services/archive_service.dart';
import '../services/storage_service.dart';
import '../services/trailer_service.dart';
import '../services/youtube_streams.dart';
import '../utils/desktop_platform.dart' show isAppleTv, isIosTarget;
import 'detail_trailer.dart';

class CardTrailer extends StatefulWidget {
  const CardTrailer({super.key, required this.uri, this.onDone});
  final Uri uri;

  final VoidCallback? onDone;

  static bool enabledIn(BuildContext context) =>
      context.read<AppPreferences?>()?.cardTrailers ?? false;

  static bool get canFind => YouTubeStreams.supported;

  static Future<Uri?> findIn(
      BuildContext context, ArchiveMeta meta, ArchiveSource source,
      {bool large = false}) {
    final addons = context.read<ArchiveService>().enabledSources;
    final tmdbKey = context.read<StorageService?>()?.getTmdbApiKey() ?? '';
    return find(meta, source, addons: addons, tmdbKey: tmdbKey, large: large);
  }

  static Future<Uri?> find(ArchiveMeta meta, ArchiveSource source,
      {required List<ArchiveSource> addons,
      required String tmdbKey,
      bool large = false}) async {
    if (debugFind case final fake?) return fake(meta);
    final found =
        await _resolve(meta, source, addons: addons, tmdbKey: tmdbKey);
    if (found == null) return null;
    final youtube = TrailerLinks.videoId(found.toString());
    if (youtube == null) return found;
    if (!YouTubeStreams.supported) return null;
    final file = await fileFor(youtube, large: large);
    if (file == null) tellIfYouTubeBlocked();
    return file;
  }

  @visibleForTesting
  static Future<Uri?> fileFor(String youtubeId, {bool large = false}) async {
    if (debugStream case final fake?) {
      final stream = await fake(youtubeId);
      return large ? stream?.large : stream?.small;
    }
    if (large) return (await YouTubeStreams.instance.resolve(youtubeId))?.large;
    return YouTubeStreams.instance.resolveSmall(youtubeId);
  }

  @visibleForTesting
  static Future<YouTubeTrailerStream?> Function(String id)? debugStream;

  static bool get canFindForSlides => canFind || isAppleTv || isIosTarget;

  static bool slideCanHave(ArchiveMeta meta) =>
      !isAppleTv || meta.type != ArchiveType.series;

  static Future<Uri?> findForSlide(
      BuildContext context, ArchiveMeta meta, ArchiveSource source) async {
    if (debugFind case final fake?) return fake(meta);
    if (canFind) return findIn(context, meta, source, large: true);
    final addons = context.read<ArchiveService>().enabledSources;
    final tmdbKey = context.read<StorageService?>()?.getTmdbApiKey() ?? '';
    if (isAppleTv) {
      if (meta.type != ArchiveType.series) {
        final preview = await AppleTrailers.instance
            .previewFor(title: meta.name, year: int.tryParse(meta.year ?? ''));
        if (preview != null) return preview;
      }

      final found =
          await _resolve(meta, source, addons: addons, tmdbKey: tmdbKey);
      return found == null || TrailerLinks.videoId(found.toString()) != null
          ? null
          : found;
    }
    return _resolve(meta, source, addons: addons, tmdbKey: tmdbKey);
  }

  static Future<Uri?> _resolve(ArchiveMeta meta, ArchiveSource source,
      {required List<ArchiveSource> addons, required String tmdbKey}) {
    return TrailerService.instance.resolve(
        TrailerRequest(
            title: meta.name,
            series: meta.type == ArchiveType.series,
            year: int.tryParse(meta.year ?? ''),
            imdbId: meta.imdb,
            supplied: source.suppliesOwnMetadata ? meta.trailers : const [],
            suppliedStreams:
                source.suppliesOwnMetadata ? meta.trailerStreams : const [],
            language: L10n.code,
            tmdbKey: tmdbKey),
        addons: addons,
        quick: true);
  }

  @visibleForTesting
  static Future<Uri?> Function(ArchiveMeta meta)? debugFind;

  @override
  State<CardTrailer> createState() => _CardTrailerState();
}

class _CardTrailerState extends State<CardTrailer> {
  bool _playing = false;
  bool _done = false;

  void _end({bool failed = false}) {
    if (!mounted || _done) return;
    if (failed) {
      debugPrint('Trailer: card file failed');
      if (TrailerLinks.videoId(widget.uri.toString()) case final id?) {
        YouTubeStreams.instance.forget(id);
      }
    }
    setState(() => _done = true);

    Timer(const Duration(milliseconds: 450), () => widget.onDone?.call());
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ExcludeFocus(
          child: AnimatedOpacity(
            opacity: _playing && !_done ? 1 : 0,
            duration: const Duration(milliseconds: 400),

            child: TrailerVideo(
              uri: widget.uri,
              onPlaying: () {
                if (mounted && !_playing) {
                  debugPrint('Trailer: card playing');
                  setState(() => _playing = true);
                }
              },
              onFinished: _end,
              onFailed: () => _end(failed: true),
            ),
          ),
        ),
      );
}

class CardTrailerSlot {
  static const lookupAfter = Duration(milliseconds: 300);
  static const startAfter = Duration(seconds: 1);

  final current =
      ValueNotifier<({String place, String id, Uri uri, bool done})?>(null);
  Timer? _lookup, _due;
  int _generation = 0;
  bool _disposed = false;

  void arm({
    required String place,
    required String id,
    required bool Function() stillHere,
    required Future<Uri?> Function() find,
  }) {
    cancel();
    final known = current.value;
    if (known != null && known.place == place && known.id == id) return;
    current.value = null;
    final generation = _generation;
    Uri? found;
    var due = false;
    void start() {
      if (_disposed || generation != _generation) return;
      if (found != null && due && stillHere()) {
        current.value = (place: place, id: id, uri: found!, done: false);
      }
    }

    _due = Timer(startAfter, () {
      due = true;
      start();
    });
    _lookup = Timer(lookupAfter, () async {
      if (!stillHere()) return;
      found = await find();
      start();
    });
  }

  void cancel() {
    _lookup?.cancel();
    _due?.cancel();
    _lookup = null;
    _due = null;
    _generation++;
  }

  void stop() {
    cancel();
    if (!_disposed) current.value = null;
  }

  Widget video(String place, String id) => ValueListenableBuilder(
      valueListenable: current,
      builder: (context, trailer, _) {
        if (trailer == null ||
            trailer.done ||
            trailer.place != place ||
            trailer.id != id) {
          return const SizedBox.shrink();
        }
        return CardTrailer(
            key: ValueKey(trailer.uri),
            uri: trailer.uri,
            onDone: () {
              final now = current.value;
              if (_disposed || now == null) return;
              if (now.place == place && now.id == id) {
                current.value =
                    (place: place, id: id, uri: trailer.uri, done: true);
              }
            });
      });

  void dispose() {
    cancel();
    _disposed = true;
    current.dispose();
  }
}
