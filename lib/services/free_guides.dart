// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/channel.dart';
import '../models/playlist_profile.dart';
import 'channel_name_events.dart' show isEventChannelName;
import 'epg_service.dart';
import 'guide_matching.dart';
import 'playlist_editor_epg.dart';
import 'playlist_edits.dart';
import 'playlist_manager.dart';
import 'playlist_session.dart';
import 'storage_service.dart';

/// Free guides by country (owner, 2026-11-30: "fetch free EPG directly
/// from the app ... fill EPG for UK channels ... The more countries the
/// better"). The list is epgshare01's own file index, read when the viewer
/// opens it (no list of ours to keep up): 69 countries plus network and
/// sports guides, rebuilt by the site every day under the same address,
/// so each guide update downloads that day's file. A picked guide becomes
/// one of the playlist's extra guides (it only fills channels no earlier
/// guide fills), then the channels without a guide are linked by name
/// ([GuideMatcher], the sure matches only) and the guide loads again for
/// them ([FreeGuideFill]).
class FreeGuide {
  const FreeGuide({
    required this.code,
    required this.url,
    this.bytes,
    this.updated,
  });

  /// The file's code: `UK1`, `BR2`, `US_LOCALS1`, `BEIN1`.
  final String code;
  final String url;

  /// Compressed size, from the index.
  final int? bytes;
  final DateTime? updated;

  static final _countryCode = RegExp(r'^([A-Z]{2})(\d+)$');

  /// A country's guide: its two-letter code (`UK`, `US`); null = a
  /// network's or service's guide.
  String? get country => _countryCode.firstMatch(code)?.group(1);

  /// 'United Kingdom', 'Brazil 2', 'beIN', 'US locals'.
  String get name {
    final m = _countryCode.firstMatch(code);
    if (m != null) {
      final base = FreeGuides.countryName(m.group(1)!);
      final part = int.parse(m.group(2)!);
      return part <= 1 ? base : '$base $part';
    }
    final key = code.replaceAll(RegExp(r'\d+$'), '');
    return FreeGuides.networkNames[key] ??
        key
            .split(RegExp(r'[_\s]+'))
            .where((w) => w.isNotEmpty)
            .map((w) => w.length <= 3
                ? w.toUpperCase()
                : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
            .join(' ');
  }

  /// The country's flag (regional indicator letters), or a TV for a
  /// network's guide.
  String get flag {
    final c = country;
    if (c == null) return '📺';
    return FreeGuides.flagOf(c == 'UK' ? 'GB' : c);
  }
}

class FreeGuides {
  FreeGuides._();

  /// The site, as the viewer reads it (credit + where the guides come from).
  static const site = 'epgshare01';
  static const indexUrl = 'https://epgshare01.online/epgshare01/';

  /// Larger files are left out: the site's "all sources" guide is ~200 MB
  /// compressed, too big for a TV box (the site says so itself).
  static const maxBytes = 60 * 1024 * 1024;

  static final _row =
      RegExp(r'href="(epg_ripper_([^"/]+?)\.xml\.gz)"[^>]*>[^<]*</a>\s*'
          r'(\d{2}-[A-Za-z]{3}-\d{4} \d{2}:\d{2})?\s*(\d+)?');

  /// The guide files of the site's index page (an nginx file list).
  @visibleForTesting
  static List<FreeGuide> parseIndex(String html, {String base = indexUrl}) {
    final out = <FreeGuide>[];
    final seen = <String>{};
    for (final m in _row.allMatches(html)) {
      final code = m.group(2)!;
      if (code.startsWith('ALL_SOURCES') || code.startsWith('DUMMY')) continue;
      final bytes = int.tryParse(m.group(4) ?? '');
      if (bytes != null && bytes > maxBytes) continue;
      if (!seen.add(code)) continue;
      out.add(FreeGuide(
          code: code,
          url: Uri.parse(base).resolve(m.group(1)!).toString(),
          bytes: bytes,
          updated: _date(m.group(3))));
    }
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };

  static DateTime? _date(String? text) {
    final m = RegExp(r'^(\d{2})-([A-Za-z]{3})-(\d{4}) (\d{2}):(\d{2})$')
        .firstMatch(text ?? '');
    final month = _months[m?.group(2)?.toLowerCase()];
    if (m == null || month == null) return null;
    return DateTime.utc(int.parse(m.group(3)!), month, int.parse(m.group(1)!),
        int.parse(m.group(4)!), int.parse(m.group(5)!));
  }

  static List<FreeGuide>? _cached;
  static DateTime? _cachedAt;

  /// The site's guides now (kept 30 minutes). Throws when the site doesn't
  /// answer or lists no guide.
  static Future<List<FreeGuide>> fetchIndex({bool fresh = false}) async {
    final cached = _cached;
    if (!fresh &&
        cached != null &&
        DateTime.now().difference(_cachedAt!) < const Duration(minutes: 30)) {
      return cached;
    }
    final client = http.Client();
    try {
      final response = await client
          .get(Uri.parse(indexUrl))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final list =
          parseIndex(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (list.isEmpty) throw Exception('no guide in the list');
      debugPrint('FreeGuides: $site lists ${list.length} guide(s)');
      _cachedAt = DateTime.now();
      return _cached = list;
    } finally {
      client.close();
    }
  }

  @visibleForTesting
  static void debugReset() {
    _cached = null;
    _cachedAt = null;
  }

  /// A list as if just read from the site (widget tests).
  @visibleForTesting
  static void debugSetIndex(List<FreeGuide> list) {
    _cached = list;
    _cachedAt = DateTime.now();
  }

  /// The flag emoji of a two-letter (ISO) code.
  static String flagOf(String code) => String.fromCharCodes(
      code.toUpperCase().codeUnits.map((c) => 0x1F1E6 + c - 0x41));

  /// English names: the site's own codes (`UK`, not `GB`). Proper nouns
  /// people know in any language; not translated.
  static String countryName(String code) => _countries[code] ?? code;

  static const _countries = {
    'AE': 'United Arab Emirates', 'AL': 'Albania', 'AR': 'Argentina', //
    'AT': 'Austria', 'AU': 'Australia', 'BA': 'Bosnia and Herzegovina',
    'BB': 'Barbados', 'BE': 'Belgium', 'BG': 'Bulgaria', 'BR': 'Brazil',
    'CA': 'Canada', 'CH': 'Switzerland', 'CL': 'Chile', 'CO': 'Colombia',
    'CR': 'Costa Rica', 'CY': 'Cyprus', 'CZ': 'Czechia', 'DE': 'Germany',
    'DK': 'Denmark', 'DO': 'Dominican Republic', 'EC': 'Ecuador',
    'ES': 'Spain', 'FI': 'Finland', 'FR': 'France', 'GR': 'Greece',
    'HK': 'Hong Kong', 'HR': 'Croatia', 'HU': 'Hungary', 'ID': 'Indonesia',
    'IE': 'Ireland', 'IL': 'Israel', 'IN': 'India', 'IT': 'Italy',
    'JM': 'Jamaica', 'JP': 'Japan', 'KE': 'Kenya', 'KR': 'South Korea',
    'KZ': 'Kazakhstan', 'LT': 'Lithuania', 'LU': 'Luxembourg',
    'LV': 'Latvia', 'MN': 'Mongolia', 'MT': 'Malta', 'MX': 'Mexico',
    'MY': 'Malaysia', 'NG': 'Nigeria', 'NL': 'Netherlands', 'NO': 'Norway',
    'NZ': 'New Zealand', 'PA': 'Panama', 'PE': 'Peru', 'PH': 'Philippines',
    'PL': 'Poland', 'PT': 'Portugal', 'RO': 'Romania', 'RS': 'Serbia',
    'SA': 'Saudi Arabia', 'SE': 'Sweden', 'SG': 'Singapore',
    'SK': 'Slovakia', 'SV': 'El Salvador', 'TH': 'Thailand', 'TR': 'Turkey',
    'UA': 'Ukraine', 'UK': 'United Kingdom', 'US': 'United States',
    'UY': 'Uruguay', 'VN': 'Vietnam', 'ZA': 'South Africa',
  };

  @visibleForTesting
  static const networkNames = {
    'ALJAZEERA': 'Al Jazeera', 'AMCCHANNELS': 'AMC channels', //
    'ASIANTELEVISION': 'Asian Television', 'AUDACY': 'Audacy',
    'BEIN': 'beIN', 'DELUXEMUSIC': 'Deluxe Music',
    'DIRECTVSPORTS': 'DirecTV Sports', 'DISTROTV': 'DistroTV',
    'DRAFTKINGS': 'DraftKings', 'FANDUEL': 'FanDuel',
    'MUSICBOX': 'Music Box', 'PEACOCK': 'Peacock', 'PLEX': 'Plex',
    'RAKUTEN': 'Rakuten TV', 'RALLY_TV': 'Rally TV',
    'SPORTKLUB': 'Sport Klub', 'SSPORTPLUS': 'S Sport Plus',
    'TBNPLUS': 'TBN+', 'THESPORTPLUS': 'The Sport Plus',
    'US_LOCALS': 'US local channels', 'US_SPORTS': 'US sports',
    'WHALETVPLUS': 'Whale TV+',
  };

  /// What a group title names its country by (lower case, no accents):
  /// codes and names, in the words playlists use. `ar` is left out: in a
  /// playlist it means Arabic, at the site Argentina.
  static const _countryWords = {
    'uk': 'UK', 'gb': 'UK', 'united kingdom': 'UK', 'england': 'UK', //
    'britain': 'UK', 'great britain': 'UK', 'scotland': 'UK',
    'us': 'US', 'usa': 'US', 'united states': 'US', 'america': 'US',
    'ca': 'CA', 'can': 'CA', 'canada': 'CA',
    'fr': 'FR', 'france': 'FR',
    'de': 'DE', 'ger': 'DE', 'germany': 'DE', 'deutschland': 'DE',
    'es': 'ES', 'spain': 'ES', 'espana': 'ES',
    'it': 'IT', 'italy': 'IT', 'italia': 'IT',
    'nl': 'NL', 'netherlands': 'NL', 'holland': 'NL', 'nederland': 'NL',
    'be': 'BE', 'belgium': 'BE', 'belgie': 'BE', 'belgique': 'BE',
    'pt': 'PT', 'portugal': 'PT',
    'ie': 'IE', 'ireland': 'IE', 'irl': 'IE',
    'au': 'AU', 'aus': 'AU', 'australia': 'AU',
    'nz': 'NZ', 'new zealand': 'NZ',
    'se': 'SE', 'sweden': 'SE', 'sverige': 'SE',
    'no': 'NO', 'norway': 'NO', 'norge': 'NO',
    'dk': 'DK', 'denmark': 'DK', 'danmark': 'DK',
    'fi': 'FI', 'finland': 'FI', 'suomi': 'FI',
    'pl': 'PL', 'poland': 'PL', 'polska': 'PL',
    'gr': 'GR', 'greece': 'GR',
    'tr': 'TR', 'turkey': 'TR', 'turkiye': 'TR',
    'mx': 'MX', 'mexico': 'MX',
    'br': 'BR', 'brazil': 'BR', 'brasil': 'BR',
    'argentina': 'AR',
    'in': 'IN', 'india': 'IN',
    'jp': 'JP', 'japan': 'JP',
    'kr': 'KR', 'korea': 'KR', 'south korea': 'KR',
    'za': 'ZA', 'south africa': 'ZA',
    'ch': 'CH', 'switzerland': 'CH', 'schweiz': 'CH', 'suisse': 'CH',
    'at': 'AT', 'austria': 'AT', 'osterreich': 'AT',
    'cz': 'CZ', 'czechia': 'CZ', 'czech': 'CZ', 'czech republic': 'CZ',
    'sk': 'SK', 'slovakia': 'SK',
    'hu': 'HU', 'hungary': 'HU',
    'ro': 'RO', 'romania': 'RO',
    'bg': 'BG', 'bulgaria': 'BG',
    'hr': 'HR', 'croatia': 'HR',
    'rs': 'RS', 'serbia': 'RS',
    'ba': 'BA', 'bosnia': 'BA',
    'al': 'AL', 'albania': 'AL',
    'ua': 'UA', 'ukraine': 'UA',
    'il': 'IL', 'israel': 'IL',
    'ae': 'AE', 'uae': 'AE', 'emirates': 'AE',
    'sa': 'SA', 'saudi': 'SA', 'saudi arabia': 'SA',
    'sg': 'SG', 'singapore': 'SG',
    'my': 'MY', 'malaysia': 'MY',
    'ph': 'PH', 'philippines': 'PH',
    'th': 'TH', 'thailand': 'TH',
    'vn': 'VN', 'vietnam': 'VN',
    'id': 'ID', 'indonesia': 'ID',
    'hk': 'HK', 'hong kong': 'HK',
    'cl': 'CL', 'chile': 'CL',
    'co': 'CO', 'colombia': 'CO',
    'pe': 'PE', 'peru': 'PE',
    'uy': 'UY', 'uruguay': 'UY',
    'ec': 'EC', 'ecuador': 'EC',
    'cr': 'CR', 'costa rica': 'CR',
    'pa': 'PA', 'panama': 'PA',
    'do': 'DO', 'dominican republic': 'DO',
    'jm': 'JM', 'jamaica': 'JM',
    'lt': 'LT', 'lithuania': 'LT',
    'lv': 'LV', 'latvia': 'LV',
    'lu': 'LU', 'luxembourg': 'LU',
    'mt': 'MT', 'malta': 'MT',
    'cy': 'CY', 'cyprus': 'CY',
    'ke': 'KE', 'kenya': 'KE',
    'ng': 'NG', 'nigeria': 'NG',
    'kz': 'KZ', 'kazakhstan': 'KZ',
    'mn': 'MN', 'mongolia': 'MN',
    'bb': 'BB', 'barbados': 'BB',
    'sv': 'SV', 'el salvador': 'SV',
  };

  static final _head = RegExp(r'\s*(?:\||:|✦|»|\s-\s|–|—)\s*');

  /// The country a live group is named after (`UK | Sports`, `USA:
  /// News`, `🇳🇿 New Zealand`, `Japan - 日本`), as the site's code; null =
  /// none. Only the part before the first separator counts, so `Live |
  /// Serie A 🇮🇹` names none.
  static String? countryOfGroup(String title) {
    final t = title.trim();
    if (t.isEmpty) return null;
    final runes = t.runes.toList();
    if (runes.length >= 2 && _isIndicator(runes[0]) && _isIndicator(runes[1])) {
      final code = String.fromCharCodes(
          [runes[0] - 0x1F1E6 + 0x41, runes[1] - 0x1F1E6 + 0x41]);
      final c = code == 'GB' ? 'UK' : code;
      return _countries.containsKey(c) ? c : null;
    }
    final head = t.split(_head).first;
    return _countryWords[_fold(head)];
  }

  static bool _isIndicator(int rune) => rune >= 0x1F1E6 && rune <= 0x1F1FF;

  static String _fold(String text) {
    const from = 'áàâäãåéèêëíìîïóòôöõúùûüçñ';
    const to = 'aaaaaaeeeeiiiiooooouuuucn';
    final b = StringBuffer();
    for (final ch in text.toLowerCase().trim().split('')) {
      final i = from.indexOf(ch);
      b.write(i < 0 ? ch : to[i]);
    }
    return b.toString().replaceAll(RegExp(r'\s+'), ' ');
  }
}

/// One country (or network) of the list for one playlist.
class FreeGuideChoice {
  FreeGuideChoice({
    required this.key,
    required this.name,
    required this.flag,
    required this.guides,
    required this.withoutGuide,
    required this.added,
  });

  /// The country code, or the guide's code for a network's guide.
  final String key;
  final String name;
  final String flag;

  /// The country's files (BR1 + BR2), in order.
  final List<FreeGuide> guides;

  /// Shown channels of this country's groups with no guide now.
  final int withoutGuide;

  /// Already one of the playlist's guides.
  final bool added;

  bool get isCountry => guides.first.country != null;
  int get bytes => guides.fold(0, (n, g) => n + (g.bytes ?? 0));
}

/// The list for [playlistId]: one choice per country (its files together)
/// and per network guide, with how many shown channels of that country's
/// groups have no guide; suggested first (most channels without a guide).
List<FreeGuideChoice> freeGuideChoices(List<FreeGuide> guides,
    {required PlaylistManager playlists,
    required EpgService epg,
    required String playlistId}) {
  final profile =
      playlists.profiles.where((p) => p.id == playlistId).firstOrNull;
  final added = {...?profile?.guideUrls};
  final missing = <String, int>{};
  final session = playlists.editorSession(playlistId);
  if (session != null) {
    for (final c in shownChannelsWithoutGuide(playlists, epg, playlistId)) {
      final country = FreeGuides.countryOfGroup(session.liveGroupOf(c));
      if (country != null) missing[country] = (missing[country] ?? 0) + 1;
    }
  }
  final byKey = <String, List<FreeGuide>>{};
  for (final g in guides) {
    (byKey[g.country ?? g.code] ??= []).add(g);
  }
  final out = [
    for (final e in byKey.entries)
      FreeGuideChoice(
        key: e.key,
        name: e.value.first.country == null
            ? e.value.first.name
            : FreeGuides.countryName(e.key),
        flag: e.value.first.flag,
        guides: e.value..sort((a, b) => a.code.compareTo(b.code)),
        withoutGuide: missing[e.key] ?? 0,
        added: e.value.any((g) => added.contains(g.url)),
      )
  ];
  out.sort((a, b) {
    final byMissing = b.withoutGuide.compareTo(a.withoutGuide);
    if (byMissing != 0) return byMissing;
    if (a.isCountry != b.isCountry) return a.isCountry ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return out;
}

/// [playlistId]'s live channels shown in Live TV with no guide data now
/// (not a divider row, not a dated event channel: their guide comes from
/// their name).
List<Channel> shownChannelsWithoutGuide(
    PlaylistManager playlists, EpgService epg, String playlistId) {
  final shown = {
    for (final c
        in playlists.visibleChannels(playlistId: playlistId, category: 'tv'))
      c.id
  };
  final session = playlists.editorSession(playlistId);
  if (session == null) return const [];
  return [
    for (final c in session.allLiveChannels)
      if (!epg.hasPrograms(c.epgId) &&
          shown.contains(c.id) &&
          !PlaylistEdits.isSeparator(c) &&
          !isEventChannelName(c.sourceName))
        c
  ];
}

enum FreeGuideStep { downloading, linking, loading, done, failed }

/// Where a fill is, for the page (it runs on when the page closes).
class FreeGuideProgress {
  const FreeGuideProgress(this.playlistId, this.step,
      {this.names = const [], this.report, this.error});
  final String playlistId;
  final FreeGuideStep step;

  /// The guides being added.
  final List<String> names;
  final FreeGuideReport? report;
  final String? error;
}

class FreeGuideReport {
  const FreeGuideReport({
    required this.linked,
    required this.unsure,
    required this.byGuide,
    required this.notLoaded,
  });

  /// Channels linked to a guide channel now.
  final int linked;

  /// Channels with a possible match that isn't sure (EPG Matching).
  final int unsure;

  /// Guide name -> channels linked to it.
  final Map<String, int> byGuide;

  /// Guides that didn't download.
  final List<String> notLoaded;
}

/// Adds free guides to a playlist and links its channels to them; removes
/// them again with the links they made. One at a time, app-wide: the page
/// can be left while it runs ([progress]).
class FreeGuideFill {
  FreeGuideFill._();
  static final instance = FreeGuideFill._();

  final ValueNotifier<FreeGuideProgress?> progress = ValueNotifier(null);

  bool get running {
    final step = progress.value?.step;
    return step != null &&
        step != FreeGuideStep.done &&
        step != FreeGuideStep.failed;
  }

  /// Adds [guides] to [playlistId] (after its other guides), loads them,
  /// links the channels without a guide that surely match one of the
  /// playlist's guide channels, and loads the guides those links need.
  Future<FreeGuideReport?> add(
    List<FreeGuide> guides, {
    required String playlistId,
    required PlaylistManager playlists,
    required EpgService epg,
    required StorageService storage,
  }) async {
    if (running || guides.isEmpty) return null;
    final names = [for (final g in guides) g.name];
    void step(FreeGuideStep s, {FreeGuideReport? report, String? error}) =>
        progress.value = FreeGuideProgress(playlistId, s,
            names: names, report: report, error: error);
    step(FreeGuideStep.downloading);
    try {
      final profile =
          playlists.profiles.where((p) => p.id == playlistId).firstOrNull;
      if (profile == null) throw StateError('no such playlist');
      final have = profile.guideUrls.toSet();
      final adding = [
        for (final g in guides)
          if (!have.contains(g.url)) g.url
      ];
      final extras = [...profile.extraEpgUrls, ...adding];
      if (extras.length > PlaylistProfile.maxExtraGuides) {
        throw StateError('too many guides');
      }
      if (adding.isNotEmpty) {
        await playlists.updatePlaylist(profile.copyWith(extraEpgUrls: extras));
      }
      final urls = {for (final g in guides) g.url};
      debugPrint('FreeGuides: adding ${names.join(', ')} to ${profile.name}');
      // First load: the guides' channel lists (no channel uses their ids
      // yet, so nothing is stored).
      await epg.loadGuides(playlists.epgSources(), urls);

      step(FreeGuideStep.linking);
      final session = playlists.editorSession(playlistId);
      if (session == null) throw StateError('playlist not loaded');
      final linked = await _linkSure(session, playlists, epg, urls);
      await _keepLinks(storage, playlistId, linked.links);

      step(FreeGuideStep.loading);
      // Again, for the channels now linked to them (and any other guide of
      // the playlist a link uses an id of that it doesn't load yet).
      final reload = {...urls, ...linked.needs};
      if (linked.links.isNotEmpty) {
        await epg.loadGuides(playlists.epgSources(), reload);
      }
      final byGuide = <String, int>{};
      for (final g in guides) {
        final n = linked.links[g.url]?.length ?? 0;
        if (n > 0) byGuide[g.name] = n;
      }
      final report = FreeGuideReport(
        linked: linked.count,
        unsure: linked.unsure,
        byGuide: byGuide,
        notLoaded: [
          for (final g in guides)
            if (epg.channelsFromSource(g.url).isEmpty) g.name
        ],
      );
      debugPrint('FreeGuides: ${report.linked} channel(s) linked '
          '(${byGuide.entries.map((e) => '${e.key} ${e.value}').join(', ')}), '
          '${report.unsure} unsure, not loaded: ${report.notLoaded}');
      step(FreeGuideStep.done, report: report);
      return report;
    } catch (e) {
      debugPrint('FreeGuides: adding failed: $e');
      step(FreeGuideStep.failed, error: '$e');
      return null;
    }
  }

  /// Removes guide [url] from [playlistId] and the links the fill made to
  /// it (a link changed since is left alone), then updates the guide.
  Future<void> remove(
    String url, {
    required String playlistId,
    required PlaylistManager playlists,
    required EpgService epg,
    required StorageService storage,
  }) async {
    final profile =
        playlists.profiles.where((p) => p.id == playlistId).firstOrNull;
    if (profile == null) return;
    await playlists.updatePlaylist(
        profile.copyWith(extraEpgUrls: [...profile.extraEpgUrls]..remove(url)));
    final record = _readLinks(storage);
    final made = record[playlistId]?.remove(url) ?? const <String, String>{};
    final session = playlists.editorSession(playlistId);
    if (session != null && made.isNotEmpty) {
      final undo = <String, String?>{
        for (final e in made.entries)
          if (normalizeEpgId(session.epgIdOverrides[e.key] ?? '') ==
              normalizeEpgId(e.value))
            e.key: null
      };
      await session.restoreEpgIdOverrides(undo);
      debugPrint('FreeGuides: removed a guide and ${undo.length} link(s)');
    }
    await storage.setFreeGuideLinks(jsonEncode(record));
    unawaited(epg.refreshAll());
  }

  /// Links [session]'s channels without a guide to the guide channel they
  /// surely are ([isSure]), among the playlist's guides and its channels
  /// that have one. [urls]: the guides just added (their links are kept
  /// for [remove]).
  Future<
          ({
            int count,
            int unsure,
            Map<String, Map<String, String>> links,
            Set<String> needs
          })>
      _linkSure(PlaylistSession session, PlaylistManager playlists,
          EpgService epg, Set<String> urls) async {
    final channels =
        shownChannelsWithoutGuide(playlists, epg, session.profile.id);
    final entries = _entries(session, playlists, epg);
    if (channels.isEmpty || entries.isEmpty) {
      return (
        count: 0,
        unsure: 0,
        links: const <String, Map<String, String>>{},
        needs: const <String>{}
      );
    }
    final all =
        await suggestGuides(entries, [for (final c in channels) c.name]);
    final plan = <String, String>{};
    final links = <String, Map<String, String>>{};
    final needs = <String>{};
    var unsure = 0;
    for (var i = 0; i < channels.length; i++) {
      final s = all[i];
      if (s.isEmpty) continue;
      if (!isSure(s)) {
        unsure++;
        continue;
      }
      final entry = s.first.entry;
      plan[channels[i].rawId] = entry.id;
      if (urls.contains(entry.url)) {
        (links[entry.url] ??= {})[channels[i].rawId] = entry.id;
      } else if (entry.url.isNotEmpty && !epg.hasPrograms(entry.id)) {
        needs.add(entry.url);
      }
    }
    if (plan.isNotEmpty) await session.setEpgIdOverridesBulk(plan);
    return (count: plan.length, unsure: unsure, links: links, needs: needs);
  }

  /// The guide channels [session]'s channels can be linked to: its guides'
  /// channel lists and its channels that have a guide (like the AI's EPG
  /// matching).
  List<GuideEntry> _entries(
      PlaylistSession session, PlaylistManager playlists, EpgService epg) {
    final byId = <String, GuideEntry>{};
    final urls = editorGuideUrls(session.profile);
    final labels = editorGuideSources(session.profile);
    for (var i = 0; i < urls.length; i++) {
      for (final ch in epg.channelsFromSource(urls[i])) {
        final id = normalizeEpgId(ch.id);
        if (id.isEmpty || byId.containsKey(id)) continue;
        byId[id] = GuideEntry(ch.id, ch.name,
            source: labels[i]['name'] ?? '',
            url: urls[i],
            live: epg.currentProgramInCatalog(ch.id) != null);
      }
    }
    final shown = {
      for (final c in playlists.visibleChannels(
          playlistId: session.profile.id, category: 'tv'))
        c.id
    };
    final fallback = urls.firstOrNull ?? '';
    for (final c in session.allLiveChannels) {
      if (!epg.hasPrograms(c.epgId) || !shown.contains(c.id)) continue;
      final id = normalizeEpgId(c.epgId);
      final entry = byId[id] ??= GuideEntry(c.epgId, c.name,
          source: session.profile.name, url: fallback, live: true);
      if (entry.aliases.length < 8 && entry.name != c.name) {
        entry.aliases.add(c.name);
      }
    }
    return byId.values.toList();
  }

  /// playlist id -> guide url -> channel rawId -> guide id.
  static Map<String, Map<String, Map<String, String>>> _readLinks(
      StorageService storage) {
    try {
      final raw = jsonDecode(storage.getFreeGuideLinks() ?? '{}');
      if (raw is! Map) return {};
      return {
        for (final p in raw.entries)
          if (p.value is Map)
            '${p.key}': {
              for (final g in (p.value as Map).entries)
                if (g.value is Map)
                  '${g.key}': {
                    for (final l in (g.value as Map).entries)
                      '${l.key}': '${l.value}'
                  }
            }
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _keepLinks(StorageService storage, String playlistId,
      Map<String, Map<String, String>> links) async {
    if (links.isEmpty) return;
    final record = _readLinks(storage);
    final mine = record[playlistId] ??= {};
    for (final e in links.entries) {
      (mine[e.key] ??= {}).addAll(e.value);
    }
    await storage.setFreeGuideLinks(jsonEncode(record));
  }

  @visibleForTesting
  void debugReset() => progress.value = null;
}
