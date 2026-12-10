import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/audio_track_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-04 (from Nuvio One's list: "remembered audio track for
/// each channel"): the audio track picked on a live channel comes back on
/// it; other channels keep the preferred language; movies and series keep
/// their own memory.
void main() {
  late StorageService storage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
  });

  Channel live(String id) => Channel(
      id: 'p::$id',
      rawId: id,
      playlistId: 'p',
      name: 'TVA $id',
      group: 'QC',
      url: 'http://h/live/u/p/$id.ts');

  test('a live channel remembers its own track', () async {
    final tva = live('tva.ca');
    final other = live('rds.ca');
    expect(AudioTrackPreferences.keyOf(tva), 'live:p::tva.ca');
    expect(AudioTrackPreferences.hasOwnChoice(storage, tva), isFalse);
    await storage.setPreferredAudioLanguage('en');
    expect(AudioTrackPreferences.choice(storage, tva), {'lang': 'en'},
        reason: 'the preferred language until a track is picked');

    await AudioTrackPreferences.rememberChoice(storage, tva,
        language: 'fr', label: 'Français');
    expect(AudioTrackPreferences.hasOwnChoice(storage, tva), isTrue);
    expect(AudioTrackPreferences.choice(storage, tva),
        {'lang': 'fr', 'label': 'Français'});
    expect(AudioTrackPreferences.choice(storage, other), {'lang': 'en'},
        reason: 'another channel is not changed');
  });

  test('movies and episodes keep their keys', () {
    final movie = Channel(
        id: 'p::xt_vod_9',
        rawId: 'xt_vod_9',
        playlistId: 'p',
        name: 'Film',
        group: 'Movies',
        url: 'http://h/movie/u/p/9.mkv',
        onDemand: true);
    expect(AudioTrackPreferences.keyOf(movie), 'title:p::xt_vod_9');
    final episode = Channel(
        id: 'p::xt_ep_5',
        rawId: 'xt_ep_5',
        playlistId: 'p',
        name: 'S1 E1',
        group: 'Show',
        url: 'http://h/series/u/p/5.mkv',
        onDemand: true);
    expect(AudioTrackPreferences.keyOf(episode), 'p::Show');
  });

  test('at most 300 live channels; the last picked stay', () async {
    for (var i = 0; i < AudioTrackPreferences.maxLiveChoices + 5; i++) {
      await AudioTrackPreferences.rememberChoice(storage, live('c$i'),
          language: 'fr', label: null);
    }
    final all = jsonDecode(storage.getAudioTrackChoicesJson()!) as Map;
    expect(all.length, AudioTrackPreferences.maxLiveChoices);
    expect(all.containsKey('live:p::c0'), isFalse, reason: 'the oldest went');
    expect(all.containsKey('live:p::c304'), isTrue);
    // Picking again on an old one keeps it (it becomes the newest).
    await AudioTrackPreferences.rememberChoice(storage, live('c5'),
        language: 'en', label: null);
    await AudioTrackPreferences.rememberChoice(storage, live('new'),
        language: 'en', label: null);
    final after = jsonDecode(storage.getAudioTrackChoicesJson()!) as Map;
    expect(after.containsKey('live:p::c5'), isTrue);
    expect(after.containsKey('live:p::c6'), isFalse);
  });
}
