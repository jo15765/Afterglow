import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/music/music_lyrics.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/spotify_import.dart';

/// V-Musik's Import from Spotify (owner: Spotify import only, no account):
/// a public playlist's embed page (real one, 2026-12-04, trimmed), each song
/// found on YouTube Music.
void main() {
  test('Spotify links in every shape', () {
    expect(
        SpotifyImporter.parseLink(
            'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc123'),
        (kind: 'playlist', id: '37i9dQZF1DXcBWIGoYBM5M'));
    expect(
        SpotifyImporter.parseLink(
            'Look at this https://open.spotify.com/intl-fr/album/4m2880jivSbbyEGAKfITCa'),
        (kind: 'album', id: '4m2880jivSbbyEGAKfITCa'));
    expect(SpotifyImporter.parseLink('spotify:playlist:37i9dQZF1DXcBWIGoYBM5M'),
        (kind: 'playlist', id: '37i9dQZF1DXcBWIGoYBM5M'));
    expect(SpotifyImporter.parseLink('https://open.spotify.com/track/abc'),
        isNull);
    expect(SpotifyImporter.parseLink('hello'), isNull);
  });

  test("the embed page's name and songs (artists apart, length)", () {
    final list = parseSpotifyEmbed(
        File('test/fixtures/music/spotify_embed.html').readAsStringSync(),
        kind: 'playlist',
        id: '37i9dQZF1DXcBWIGoYBM5M')!;
    expect(list.name, contains('Top Hits'));
    expect(list.songs.length, 6);
    expect(list.songs.first.title, 'DtMF');
    expect(list.songs.first.artists, ['Bad Bunny']);
    expect(list.songs.first.length, const Duration(milliseconds: 237117));
    // "Justice, Tame Impala, SZA..." = five artists.
    expect(list.songs[1].artists.first, 'Justice');
    expect(list.songs[1].artists, contains('SZA'));
    expect(
        list.link, 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M');
  });

  MusicTrack yt(String title, String artist, int seconds) => MusicTrack(
      videoId:
          title.hashCode.toRadixString(16).padRight(11, '0').substring(0, 11),
      title: title,
      artists: [MusicArtistRef(artist)],
      duration: Duration(seconds: seconds));

  test('the matching YouTube Music song: title, artist, about the length', () {
    const song = (
      title: 'Get Lucky (feat. Pharrell Williams & Nile Rodgers)',
      artists: ['Daft Punk', 'Pharrell Williams', 'Nile Rodgers'],
      length: Duration(seconds: 369)
    );
    final cover = yt('Get Lucky', 'Some Cover Band', 370);
    final radio = yt('Get Lucky (Radio Edit)', 'Daft Punk', 248);
    final real = yt('Get Lucky (feat. Pharrell Williams and Nile Rodgers)',
        'Daft Punk', 370);
    expect(bestMatch(song, [cover, radio, real]), same(real));
    // A different song isn't taken, whoever sings it.
    expect(bestMatch(song, [yt('One More Time', 'Daft Punk', 320)]), isNull);
    // Same title by someone else: only as YouTube Music's first answer and
    // within 2 s (artists named differently on the two services).
    // (The band's own radio edit beats a cover.)
    expect(bestMatch(song, [cover, radio]), same(radio));
    expect(bestMatch(song, [yt('Intro', 'Daft Punk', 100), cover]), isNull);
    expect(
        bestMatch(song, [yt('Get Lucky', 'Pharrell Williams', 345)]), isNotNull,
        reason: 'one of its artists');
    final renamed = yt('Get Lucky (feat. Pharrell Williams and Nile Rodgers)',
        'DAFT PUNK official', 369);
    expect(bestMatch(song, [renamed]), same(renamed));
  });

  test('titles as lyric and music sites name them', () {
    expect(cleanSongTitle('Get Lucky (feat. Pharrell Williams)'), 'Get Lucky');
    expect(cleanSongTitle('Yesterday - Remastered 2009'), 'Yesterday');
    expect(cleanSongTitle('Song [Official Video]'), 'Song');
    expect(cleanSongTitle('Plain'), 'Plain');
  });
}
