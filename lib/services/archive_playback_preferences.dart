import 'dart:convert';
import 'dart:math';
import '../l10n/l10n.dart';
import 'archive_service.dart';
import 'archive_playback_sources.dart';
import 'storage_service.dart';
import 'stream_languages.dart';

class ArchivePlaybackPreferences {
  const ArchivePlaybackPreferences(
      {this.autoPlay = false,
      this.language = '',
      this.maxHeight = 0,
      this.sourceKey = '',
      this.avoidHdr = false,
      this.audioLanguage = '',
      this.appLanguage = ''});
  final bool autoPlay;

  final String language;

  final String audioLanguage;

  final String appLanguage;
  final int maxHeight;
  final String sourceKey;
  final bool avoidHdr;

  factory ArchivePlaybackPreferences.read(StorageService storage) {
    try {
      final j =
          jsonDecode(storage.getArchiveOptionsJson('playback') ?? '{}') as Map;
      return ArchivePlaybackPreferences(
          autoPlay: j['auto'] == true,
          language: const ['', 'en', 'fr', 'es', 'de', 'it', 'pt']
                  .contains(j['language'])
              ? j['language']
              : '',
          maxHeight:
              [720, 1080, 2160].contains(j['maxHeight']) ? j['maxHeight'] : 0,
          sourceKey: j['source'] is String ? j['source'] : '',
          avoidHdr: j['avoidHdr'] == true,
          audioLanguage: storage.getPreferredAudioLanguage(),
          appLanguage: L10n.code);
    } catch (_) {
      return ArchivePlaybackPreferences(
          audioLanguage: storage.getPreferredAudioLanguage(),
          appLanguage: L10n.code);
    }
  }

  Future<void> save(StorageService storage) => storage.setArchiveOptionsJson(
      'playback',
      jsonEncode({
        'auto': autoPlay,
        'language': language,
        'maxHeight': maxHeight,
        'source': sourceKey,
        'avoidHdr': avoidHdr
      }));

  static int height(ArchiveStreamOption option) {
    final formats = archiveStreamFormats(option);
    return formats.contains('4K')
        ? 2160
        : formats.contains('1080p')
            ? 1080
            : formats.contains('720p')
                ? 720
                : 0;
  }

  bool accepts(ArchiveStreamOption option) {
    final h = height(option);
    if (maxHeight > 0 && h > maxHeight) return false;
    if (avoidHdr &&
        archiveStreamFormats(option).any(
            (f) => f.contains('HDR') || f == 'Dolby Vision' || f == 'HLG')) {
      return false;
    }
    return true;
  }

  int languageTier(ArchiveStreamOption o) {
    final text =
        archiveStreamLabel('${o.stream.name ?? ''} ${o.stream.title ?? ''}');
    if (language.isNotEmpty) return min(streamLanguageFit(text, language), 2);
    if (audioLanguage.isNotEmpty) {
      return min(streamLanguageFit(text, audioLanguage), 2);
    }
    if (appLanguage.isNotEmpty) {
      return streamLanguageFit(text, appLanguage) == 0 ? 0 : 1;
    }
    return 1;
  }

  List<ArchiveStreamOption> ranked(List<ArchiveStreamOption> options,
      {bool strict = true}) {
    final tiers = {for (final o in options) o: languageTier(o)};
    final result = strict
        ? options
            .where((o) =>
                accepts(o) &&
                (maxHeight == 0 || height(o) > 0) &&
                (language.isEmpty || tiers[o]! >= 2))
            .toList()
        : options.toList();
    final positions = {for (var i = 0; i < options.length; i++) options[i]: i};
    result.sort((a, b) {
      final fit = tiers[b]!.compareTo(tiers[a]!);
      if (fit != 0) return fit;
      final source = (b.source.key == sourceKey ? 1 : 0)
          .compareTo(a.source.key == sourceKey ? 1 : 0);
      final quality = height(b).compareTo(height(a));
      return source != 0
          ? source
          : quality != 0
              ? quality
              : positions[a]!.compareTo(positions[b]!);
    });
    return result;
  }

  List<ArchiveStreamOption> bestLanguage(List<ArchiveStreamOption> ranked) {
    if (ranked.isEmpty) return ranked;
    final top = languageTier(ranked.first);
    return [
      for (final o in ranked)
        if (languageTier(o) == top) o
    ];
  }
}
