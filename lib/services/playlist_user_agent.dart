// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import '../models/playlist_profile.dart';

enum UserAgentPreset {

  tivimate('TiviMate', 'TiviMate/5.3.3 (Android 12)'),

  smarters('IPTV Smarters Pro', 'IPTVSmartersPlayer'),

  vlc('VLC', 'VLC/3.0.24 LibVLC/3.0.24'),

  kodi('Kodi',
      'Kodi/21.2 (Linux; Android 9.0; AFTGAZL Build/PS7714.5503N) Android TV/9.0.0 Sys_CPU/armv8l App_Bitness/32 Version/21.2-(21.2.0)-Git:20250115-d1a1d48c3c');

  const UserAgentPreset(this.label, this.agent);

  final String label;

  final String agent;
}

class PlaylistUserAgent {
  PlaylistUserAgent._();
  static final instance = PlaylistUserAgent._();

  static const custom = 'custom';

  static const header = 'User-Agent';

  static const maxLength = 300;

  static String? agentFor(String? preset, String? customText) {
    if (preset == null) return null;
    if (preset == custom) return clean(customText);
    return UserAgentPreset.values.asNameMap()[preset]?.agent;
  }

  static String? of(PlaylistProfile playlist) =>
      agentFor(playlist.userAgentPreset, playlist.userAgentCustom);

  static String? clean(String? text) {
    if (text == null) return null;
    final line = text.replaceAll(RegExp(r'[\x00-\x1F\x7F]+'), ' ').trim();
    if (line.isEmpty) return null;
    return line.length > maxLength ? line.substring(0, maxLength).trim() : line;
  }

  static String? agentIn(Map<String, String> headers) {
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == 'user-agent') return e.value;
    }
    return null;
  }

  static Map<String, String> withAgent(
      Map<String, String> headers, String? agent) {
    if (agent == null || agent.isEmpty || agentIn(headers) != null) {
      return headers;
    }
    return {...headers, header: agent};
  }

  static Map<String, String> ownAgentHeaders(Channel channel) {
    final own = agentIn(channel.httpHeaders);
    return own == null || own.isEmpty ? const {} : {header: own};
  }

  final Map<String, ({String name, String choice, String agent})> _byPlaylist =
      {};

  final Map<String, String> _byHost = {};

  void notePlaylists(Iterable<PlaylistProfile> playlists) {
    _byPlaylist.clear();
    _byHost.clear();
    for (final p in playlists) {
      final agent = of(p);
      if (agent == null) continue;
      _byPlaylist[p.id] = (
        name: p.name,
        choice: p.userAgentPreset == custom
            ? custom
            : UserAgentPreset.values.asNameMap()[p.userAgentPreset]?.label ??
                custom,
        agent: agent,
      );
      for (final link in [p.m3uUrl, ...p.serverCandidates]) {
        final host = _hostOf(link);
        if (host != null) _byHost.putIfAbsent(host, () => agent);
      }
    }
  }

  static String? _hostOf(String? link) {
    if (link == null || link.trim().isEmpty) return null;
    final trimmed = link.trim();
    final uri =
        Uri.tryParse(trimmed.contains('://') ? trimmed : 'http://$trimmed');
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      return null;
    }
    final host = uri.host.toLowerCase();
    return host.isEmpty ? null : host;
  }

  String? forPlaylist(String playlistId) => _byPlaylist[playlistId]?.agent;

  Map<String, String> headersFor(String playlistId) {
    final agent = forPlaylist(playlistId);
    return agent == null ? const {} : {header: agent};
  }

  String? forUrl(String url) {
    final host = _hostOf(url);
    return host == null ? null : _byHost[host];
  }

  Map<String, String> channelHeaders(Channel channel) =>
      withAgent(channel.httpHeaders, forPlaylist(channel.playlistId));

  List<String> describe() => [
        for (final p in _byPlaylist.values)
          'User agent: "${p.name}" = ${p.choice} · ${p.agent}',
      ];

  @visibleForTesting
  void debugReset() {
    _byPlaylist.clear();
    _byHost.clear();
  }
}
