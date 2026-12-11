// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../utils/app_store.dart';
import '../../utils/title_search.dart';
import 'music_lyrics.dart' show cleanSongTitle;
import 'music_models.dart';
import 'music_catalog.dart';
import 'ytm_client.dart';

class MusicVideos extends ChangeNotifier {
  MusicVideos({MusicCatalog? ytm}) : _given = ytm;

  static MusicVideos instance = MusicVideos();

  final MusicCatalog? _given;
  MusicCatalog get _ytm => _given ?? MusicCatalog.current;

  static const videosFilter = 'EgWKAQIQAWoSEAUQCRAOEAMQBBAQEAoQFRAR';

  final _found = <String, String?>{};
  final _pending = <String, Future<String?>>{};

  static bool get _allowed => !kAppStoreBinary && !YtmClient.kidsProfile();

  String? known(MusicTrack song) {
    if (!_allowed) return null;
    return song.watchVideoId ?? _found[song.videoId];
  }

  bool settled(MusicTrack song) =>
      !_allowed || known(song) != null || _found.containsKey(song.videoId);

  Future<String?> find(MusicTrack song) {
    if (!_allowed) return Future.value();
    final known = song.watchVideoId ?? _found[song.videoId];
    if (known != null || _found.containsKey(song.videoId)) {
      return Future.value(known);
    }
    return _pending.putIfAbsent(song.videoId, () async {
      try {
        final id = await _lookUp(song);
        if (_found.length >= 500) _found.remove(_found.keys.first);
        _found[song.videoId] = id;
        debugPrint(id == null
            ? 'Music: no video for ${song.videoId}'
            : 'Music: video $id for ${song.videoId}');
        notifyListeners();
        return id;
      } on MusicUnavailable catch (e) {
        debugPrint('Music: video lookup for ${song.videoId}: ${e.why}');
        return null;
      } catch (e) {
        debugPrint('Music: video lookup for ${song.videoId} failed: $e');
        return null;
      }
    }).whenComplete(() => _pending.remove(song.videoId));
  }

  Future<String?> _lookUp(MusicTrack song) async {

    if (_ytm.signedIn) {
      final radio = await _ytm.radio(song.videoId);
      final self =
          radio.tracks.where((t) => t.videoId == song.videoId).firstOrNull;
      if (self?.musicVideoId case final id?) return id;
      if (radio.paired) return null;
    }
    final artist = song.artists.firstOrNull;
    final title = cleanSongTitle(song.title);
    if (artist == null || title.isEmpty) return null;
    final search =
        await _ytm.searchFiltered('$title ${artist.name}', videosFilter);
    if (bestMusicVideo(song, search.videos) case final video?) {
      return video.videoId;
    }

    final page = artist.id;
    if (page == null || !page.startsWith('UC')) return null;
    final shelves = (await _ytm.page(page)).shelves;
    final row = shelves.where((s) => s.tracks.any((t) => t.isVideo));
    if (row.isEmpty) return null;
    return bestMusicVideo(
            song,
            [
              for (final t in row.first.tracks)
                if (t.isVideo) t
            ],
            ownPage: true)
        ?.videoId;
  }

  @visibleForTesting
  void debugForget() {
    _found.clear();
    _pending.clear();
  }
}

MusicTrack? bestMusicVideo(MusicTrack song, List<MusicTrack> videos,
    {bool ownPage = false}) {
  final title = musicTitleKey(song.title, song.artists);
  if (title.isEmpty) return null;
  final names = {for (final a in song.artists) TitleSearch.fold(a.name)};
  final ids = {
    for (final a in song.artists)
      if (a.id != null) a.id!
  };
  for (final v in videos.take(10)) {
    if (!v.isVideo) continue;
    final byArtist = ownPage ||
        v.artists.any((a) =>
            (a.id != null && ids.contains(a.id)) ||
            names.contains(TitleSearch.fold(a.name)));
    if (!byArtist) continue;
    if (musicTitleKey(v.title, [...v.artists, ...song.artists]) != title) {
      continue;
    }
    final songLength = song.duration, videoLength = v.duration;
    if (songLength != null &&
        videoLength != null &&
        videoLength - songLength > const Duration(minutes: 3)) {
      continue;
    }
    return v;
  }
  return null;
}

@visibleForTesting
String musicTitleKey(String title, List<MusicArtistRef> artists) {
  var t = cleanSongTitle(title.replaceAllMapped(_note, (m) {
    final note = m.group(1)!;
    final lower = note.toLowerCase();

    if (_otherRecording.hasMatch(lower)) return ' $note ';
    return _videoNote.hasMatch(lower) ? '' : m.group(0)!;
  }));
  final dash = RegExp(r' [-–] ').firstMatch(t);
  if (dash != null) {
    final before = TitleSearch.key(t.substring(0, dash.start));
    if (artists.any((a) => TitleSearch.key(a.name) == before)) {
      t = t.substring(dash.end);
    }
  }
  return TitleSearch.key(t);
}

final _note = RegExp(r'\s*[\(\[]([^\)\]]*)[\)\]]');

final _videoNote = RegExp(
    r'\b(official|officiel|oficial|ufficiale|offizielles?|video|vidéo|vídeo'
    r'|clip|audio|lyrics?|letra|paroles|visuali[sz]er|remaster(ed)?|hd|hq'
    r'|4k|mv)\b');

final _otherRecording = RegExp(
    r'\b(live|acoustic|acústico|acoustique|remix|mix|cover|version|versión'
    r'|instrumental|karaoke|session|performance|unplugged|demo|sped|slowed'
    r'|reverb|8d|extended)\b');

@immutable
class MusicVideoResult {
  const MusicVideoResult({this.position, this.duration, this.ended = false});

  final Duration? position;
  final Duration? duration;
  final bool ended;
}

Duration musicResumePoint({
  required Duration songAt,
  required Duration? songLength,
  required MusicVideoResult? video,
}) {
  final videoAt = video?.position;
  final videoLength = video?.duration;
  if (videoAt == null ||
      songLength == null ||
      videoLength == null ||
      songLength <= Duration.zero ||
      videoLength <= Duration.zero ||
      (songLength - videoLength).abs() > const Duration(seconds: 10)) {
    return songAt;
  }
  final last = songLength - const Duration(seconds: 1);
  if (videoAt > last) return last;
  return videoAt < Duration.zero ? Duration.zero : videoAt;
}
