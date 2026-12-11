import 'channel.dart';
import 'archive_models.dart';

typedef SeriesEpisodesResult = ({
  Map<int, List<Channel>> episodes,
  String? plot,
  SeriesDetails? details,
});

class SeriesDetails {
  const SeriesDetails({
    this.backdropUrls = const [],
    this.trailers = const [],
    this.trailerStreams = const [],
    this.coverUrl,
    this.genre,
    this.cast,
    this.director,
    this.releaseDate,
    this.rating,
    this.episodeRunTimeMinutes,
    this.seasonNames = const {},
    this.episodes = const {},
  });

  final List<String> backdropUrls;
  final List<String> trailers;
  final List<ArchiveStream> trailerStreams;

  final String? coverUrl;
  final String? genre;
  final String? cast;
  final String? director;

  final String? releaseDate;

  final String? rating;

  final int? episodeRunTimeMinutes;

  final Map<int, String> seasonNames;

  final Map<String, EpisodeDetails> episodes;

  String? get firstBackdrop => backdropUrls.isEmpty ? null : backdropUrls.first;

  int? get year {
    final raw = releaseDate;
    if (raw == null) return null;
    final match = RegExp(r'(19|20)\d{2}').firstMatch(raw);
    return match == null ? null : int.tryParse(match.group(0)!);
  }
}

class EpisodeDetails {
  const EpisodeDetails({
    required this.season,
    this.episodeNumber,
    this.title,
    this.plot,
    this.durationSeconds,
    this.airDate,
    this.rating,
  });

  final int season;
  final int? episodeNumber;

  final String? title;
  final String? plot;
  final int? durationSeconds;
  final String? airDate;
  final String? rating;
}
