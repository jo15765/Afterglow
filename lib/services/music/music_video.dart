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

/// A song's music video (owner, 2026-12-05: "I'd like to be able to watch
/// the songs video if there is one"): Now playing's Video button and the
/// song menu's "Watch the video".
///
/// A music video is its own ([MusicTrack.watchVideoId]). A song's video is
/// YouTube Music's own Song / Video pair when it sends one: only signed in
/// (`parseQueue`); signed out it never does (checked 2026-12-05 with the
/// web, Android and iPhone music clients, with and without `isAudioOnly`).
/// So it is also looked for the way a viewer would: YouTube Music's Videos
/// search for the song and its artist, then the artist page's Videos row,
/// keeping only a video by one of the song's artists with the same title
/// ([bestMusicVideo]). Asked once per song for the run, and only for the
/// song Now playing shows. Kids profiles never get a video
/// ([YtmClient.kidsProfile]).
class MusicVideos extends ChangeNotifier {
  MusicVideos({MusicCatalog? ytm}) : _given = ytm;

  /// Tests swap it.
  static MusicVideos instance = MusicVideos();

  final MusicCatalog? _given;
  MusicCatalog get _ytm => _given ?? MusicCatalog.current;

  /// YouTube Music's Videos chip (its search params, the same in every
  /// language; read from a search's chips, 2026-12-04).
  static const videosFilter = 'EgWKAQIQAWoSEAUQCRAOEAMQBBAQEAoQFRAR';

  /// Songs asked about: their video, or null for none.
  final _found = <String, String?>{};
  final _pending = <String, Future<String?>>{};

  static bool get _allowed => !kAppStoreBinary && !YtmClient.kidsProfile();

  /// [song]'s video when it is already known (no request): its own, its
  /// pair, or one found earlier in this run.
  String? known(MusicTrack song) {
    if (!_allowed) return null;
    return song.watchVideoId ?? _found[song.videoId];
  }

  /// Whether [find] has nothing left to ask about [song].
  bool settled(MusicTrack song) =>
      !_allowed || known(song) != null || _found.containsKey(song.videoId);

  /// [song]'s video, asked once per song; null for none. YouTube Music not
  /// answering is null too, and asked again the next time.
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
    // Signed in: the song's radio pairs it with its video, as YouTube
    // Music's own Song / Video switch does (its first song is the song).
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
    // The search can miss a big one (Blinding Lights' official video wasn't
    // among its first answers, 2026-12-05): the artist page's Videos row,
    // the page's first row of videos, has the artist's best known.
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

/// [song]'s official video among [videos] (a Videos search's answer, in
/// YouTube Music's order): by one of the song's artists ([ownPage]: the
/// artist's own page, its cards name no artist reliably) and with the same
/// title once "(Official Video)", "feat." and remaster notes are left out
/// ([musicTitleKey]), so a live, acoustic or remixed version (a title of its
/// own) or another artist's cover is never taken for it; nor a video far
/// longer than the song (a whole concert).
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

/// A title to compare a song with its video: without the video's own notes
/// ("(Official Music Video)", "[4K]", "(Digital Remaster)", "(Lyric
/// Video)"), as lyric sites name it ([cleanSongTitle]: feat., radio edit),
/// without a leading "Artist - ", then letters and digits only, in any
/// script. A note naming another recording ("(Official Live Video)",
/// "(Acoustic)", "(Taylor's Version)") stays part of the title.
@visibleForTesting
String musicTitleKey(String title, List<MusicArtistRef> artists) {
  var t = cleanSongTitle(title.replaceAllMapped(_note, (m) {
    final note = m.group(1)!;
    final lower = note.toLowerCase();
    // Out of its brackets, so cleanSongTitle can't drop it either (it drops
    // any "(Official ...)").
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

/// A note about the video itself (it plays the song as recorded).
final _videoNote = RegExp(
    r'\b(official|officiel|oficial|ufficiale|offizielles?|video|vidéo|vídeo'
    r'|clip|audio|lyrics?|letra|paroles|visuali[sz]er|remaster(ed)?|hd|hq'
    r'|4k|mv)\b');

/// A note naming another recording than the song's (a radio edit is the
/// same one: [cleanSongTitle] leaves it out of both titles).
final _otherRecording = RegExp(
    r'\b(live|acoustic|acústico|acoustique|remix|mix|cover|version|versión'
    r'|instrumental|karaoke|session|performance|unplugged|demo|sped|slowed'
    r'|reverb|8d|extended)\b');

/// What the video page says when it closes ([MusicVideoScreen]): where the
/// video was and how long it is (null when unknown: YouTube's web player
/// doesn't say), and whether it played to the end.
@immutable
class MusicVideoResult {
  const MusicVideoResult({this.position, this.duration, this.ended = false});

  final Duration? position;
  final Duration? duration;
  final bool ended;
}

/// Where the song carries on after its video: the video's place when the two
/// are about as long (within 10 s: the same recording, so the same place),
/// else where the song was. Kept a second before the song's end, so a video
/// watched to its end lets the song finish and the queue (or Repeat) go on.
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
