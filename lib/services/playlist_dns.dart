// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import '../models/playlist_profile.dart';
import 'playlist_user_agent.dart';
import 'playlist_wireguard.dart';
import 'storage_service.dart';

typedef PlaylistNetRoute = ({
  String playlistId,
  String? dns,
  Map<String, Object?>? tunnel,
});

enum PlaylistDnsChoice { system, cloudflare, google }

class PlaylistDns {
  PlaylistDns._();
  static final instance = PlaylistDns._();

  static bool get supported =>
      debugSupported ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  @visibleForTesting
  static bool? debugSupported;

  @visibleForTesting
  String? debugPlaylistOn(String host) => _playlistOn(host);

  static const header = 'X-VesperTV-DNS';

  StorageService? _storage;
  Map<String, PlaylistDnsChoice> _choices = const {};

  final Map<String, Set<String>> _hosts = {};

  final Map<String, DateTime> _systemMissed = {};

  static const _missedFor = Duration(minutes: 10);

  bool _missed(String host) {
    final until = _systemMissed[host];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _systemMissed.remove(host);
    return false;
  }

  String? _playlistOn(String host) {
    final ids = _hosts[host];
    if (ids == null || ids.isEmpty) return null;
    if (PlaylistWireGuard.supported) {
      for (final id in ids) {
        if (PlaylistWireGuard.instance.tunnelFor(id) != null) return id;
      }
    }
    for (final id in ids) {
      if (choiceFor(id) != PlaylistDnsChoice.system) return id;
    }
    return ids.first;
  }

  bool _installed = false;

  String? _isolatePlaylist;

  final Map<String, (List<InternetAddress>, DateTime)> _answers = {};

  @visibleForTesting
  Future<(List<InternetAddress>, Duration)> Function(
      PlaylistDnsChoice service, String host)? debugAsk;

  @visibleForTesting
  Future<List<InternetAddress>> Function(String host)? debugSystemLookup;

  void attach(StorageService storage) {
    _storage = storage;
    _choices = _read(storage.getPlaylistDns());
  }

  static Map<String, PlaylistDnsChoice> _read(Map<String, String> raw) => {
        for (final e in raw.entries)
          if (PlaylistDnsChoice.values.asNameMap()[e.value] case final c?)
            if (c != PlaylistDnsChoice.system) e.key: c
      };

  void notePlaylists(Iterable<PlaylistProfile> playlists) {
    for (final p in playlists) {
      for (final link in [
        p.m3uUrl,
        p.epgUrl,
        ...p.serverCandidates,
        ...?p.playlistEpgUrls,
      ]) {
        final host = _hostOf(link);
        if (host != null) (_hosts[host] ??= {}).add(p.id);
      }
    }
  }

  static String? _hostOf(String? link) {
    if (link == null || link.isEmpty) return null;
    final host = Uri.tryParse(link.trim())?.host.toLowerCase() ?? '';
    return host.isEmpty ? null : host;
  }

  static bool _loopback(String host) =>
      host == 'localhost' ||
      (InternetAddress.tryParse(host)?.isLoopback ?? false);

  PlaylistDnsChoice choiceFor(String playlistId) =>
      _choices[playlistId] ?? PlaylistDnsChoice.system;

  Future<void> setChoice(String playlistId, PlaylistDnsChoice choice) async {
    final next = {..._choices};
    if (choice == PlaylistDnsChoice.system) {
      next.remove(playlistId);
    } else {
      next[playlistId] = choice;
    }
    _choices = next;
    _answers.clear();
    await _storage?.setPlaylistDns({
      for (final e in next.entries) e.key: e.value.name,
    });
    debugPrint('PlaylistDns: a playlist uses ${choice.name}');
  }

  Map<String, String> streamHeaders(Channel channel) {
    final own = PlaylistUserAgent.instance.channelHeaders(channel);

    final tunnel =
        PlaylistWireGuard.instance.streamHeaderFor(channel.playlistId);
    if (tunnel != null) {
      _noteStreamHost(channel);
      return {...own, PlaylistWireGuard.header: tunnel};
    }
    final value = streamChoiceFor(channel);
    if (value == null) return own;
    return {...own, header: value};
  }

  String? streamChoiceFor(Channel channel) {
    final host = _noteStreamHost(channel);
    return switch (choiceFor(channel.playlistId)) {
      PlaylistDnsChoice.cloudflare => 'cloudflare',
      PlaylistDnsChoice.google => 'google',
      PlaylistDnsChoice.system => host != null && _missed(host) ? 'auto' : null,
    };
  }

  String? _noteStreamHost(Channel channel) {
    final host = _hostOf(channel.url);
    if (host != null && channel.playlistId.isNotEmpty) {
      (_hosts[host] ??= {}).add(channel.playlistId);
    }
    return host;
  }

  bool get installed => _installed;

  Future<ConnectionTask<Socket>> connectAs(
      String playlistId, Uri uri, SecurityContext? context) async {
    final secure = uri.isScheme('https');
    final host = uri.host.toLowerCase();
    final port = uri.hasPort ? uri.port : (secure ? 443 : 80);
    if (_loopback(host) || InternetAddress.tryParse(host) != null) {
      return _plain(host, port, secure, context);
    }
    return _lookingUp(choiceFor(playlistId), host, port, secure, context);
  }

  Future<ConnectionTask<Socket>> connect(Uri uri, String? proxyHost,
      int? proxyPort, SecurityContext? context) async {
    final secure = uri.isScheme('https');
    final host = uri.host.toLowerCase();
    final port = uri.hasPort ? uri.port : (secure ? 443 : 80);

    if (proxyHost != null) return Socket.startConnect(proxyHost, proxyPort!);
    final playlist = _playlistOn(host) ?? _isolatePlaylist;
    if (playlist == null || _loopback(host)) {
      return _plain(host, port, secure, context);
    }

    final tunnel = PlaylistWireGuard.instance.tunnelFor(playlist);
    if (tunnel != null && PlaylistWireGuard.supported) {
      return _throughTunnel(tunnel, host, port, secure, context);
    }

    if (InternetAddress.tryParse(host) != null) {
      return _plain(host, port, secure, context);
    }

    return _lookingUp(choiceFor(playlist), host, port, secure, context);
  }

  ConnectionTask<Socket> _lookingUp(PlaylistDnsChoice choice, String host,
      int port, bool secure, SecurityContext? context) {
    ConnectionTask<Socket>? inner;
    var cancelled = false;

    Future<Socket> plain() async {
      final task = await _plain(host, port, secure, context);
      inner = task;
      if (cancelled) task.cancel();
      return task.socket;
    }

    Future<Socket> open() async {
      if (choice == PlaylistDnsChoice.system && !_missed(host)) {
        var found = const <InternetAddress>[];
        try {
          found = await (debugSystemLookup ?? InternetAddress.lookup)(host);
        } on SocketException {

        }
        if (found.isNotEmpty) return plain();
        final addresses = await resolve(host, choice);

        if (addresses.isEmpty) return plain();
        _systemMissed[host] = DateTime.now().add(_missedFor);
        debugPrint("PlaylistDns: the system didn't find a playlist's server: "
            'Cloudflare / Google for the next 10 min');
        return _openAddresses(addresses, host, port, secure, context);
      }
      final addresses = await resolve(host, choice);
      if (addresses.isEmpty) return plain();
      return _openAddresses(addresses, host, port, secure, context);
    }

    final socket = open();
    return ConnectionTask.fromSocket(socket, () {
      cancelled = true;
      inner?.cancel();
      socket.then((s) => s.destroy()).ignore();
    });
  }

  Future<ConnectionTask<Socket>> _throughTunnel(WireGuardTunnel tunnel,
      String host, int port, bool secure, SecurityContext? context) async {
    Future<Socket> open() async {
      final relay =
          await PlaylistWireGuard.instance.relayPort(tunnel, host, port);
      final raw = await Socket.connect(InternetAddress.loopbackIPv4, relay,
          timeout: const Duration(seconds: 15));
      if (!secure) return raw;
      return SecureSocket.secure(raw, host: host, context: context);
    }

    final socket = open();
    return ConnectionTask.fromSocket(socket, () {
      socket.then((s) => s.destroy()).ignore();
    });
  }

  Future<ConnectionTask<Socket>> _plain(
          String host, int port, bool secure, SecurityContext? context) =>
      secure
          ? SecureSocket.startConnect(host, port, context: context)
          : Socket.startConnect(host, port);

  Future<Socket> _openAddresses(List<InternetAddress> addresses, String host,
      int port, bool secure, SecurityContext? context) async {
    Object? last;
    for (final address in addresses.take(3)) {
      try {
        final raw = await Socket.connect(address, port,
            timeout: const Duration(seconds: 8));
        if (!secure) return raw;

        return await SecureSocket.secure(raw, host: host, context: context);
      } catch (e) {
        last = e;
      }
    }
    throw last ?? SocketException('No address for $host');
  }

  Future<List<InternetAddress>> resolve(
      String host, PlaylistDnsChoice choice) async {
    final cached = _answers[host];
    if (cached != null && cached.$2.isAfter(DateTime.now())) return cached.$1;
    final order = choice == PlaylistDnsChoice.google
        ? const [PlaylistDnsChoice.google, PlaylistDnsChoice.cloudflare]
        : const [PlaylistDnsChoice.cloudflare, PlaylistDnsChoice.google];
    for (final service in order) {
      try {
        final (addresses, ttl) = await (debugAsk ?? _ask)(service, host);
        if (addresses.isEmpty) continue;
        _answers[host] = (addresses, DateTime.now().add(ttl));
        return addresses;
      } catch (e) {
        debugPrint('PlaylistDns: ${service.name} did not answer '
            '(${e.runtimeType})');
      }
    }
    return const [];
  }

  static Future<(List<InternetAddress>, Duration)> _ask(
      PlaylistDnsChoice service, String host) async {
    final name = Uri.encodeQueryComponent(host);
    final uri = Uri.parse(service == PlaylistDnsChoice.google
        ? 'https://8.8.8.8/resolve?name=$name&type=A'
        : 'https://1.1.1.1/dns-query?name=$name&type=A');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(uri);
      request.headers.set('accept', 'application/dns-json');
      final response =
          await request.close().timeout(const Duration(seconds: 6));
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      return dohAnswer(body);
    } finally {
      client.close(force: true);
    }
  }

  Future<PlaylistNetRoute?> routeFor(String playlistId) async {
    if (!_installed) return null;
    Map<String, Object?>? tunnel;
    final t = PlaylistWireGuard.instance.tunnelFor(playlistId);
    if (t != null && PlaylistWireGuard.supported) {
      final (control, token) = await PlaylistWireGuard.instance.engineFor(t);
      tunnel = {
        'id': t.id,
        'name': t.name,
        'text': t.text,
        'control': control,
        'token': token,
      };
    }
    return (
      playlistId: playlistId,
      dns: choiceFor(playlistId).name,
      tunnel: tunnel,
    );
  }

  static void installRoute(PlaylistNetRoute? route) {
    if (route == null) return;
    final dns = instance;
    dns._installed = true;
    dns._isolatePlaylist = route.playlistId;
    final choice = PlaylistDnsChoice.values.asNameMap()[route.dns];
    if (choice != null && choice != PlaylistDnsChoice.system) {
      dns._choices = {route.playlistId: choice};
    }
    final tunnel = route.tunnel;
    if (tunnel != null) {
      PlaylistWireGuard.instance.adopt(route.playlistId, tunnel);
    }
    HttpOverrides.global = PlaylistDnsOverrides();
  }

  @visibleForTesting
  set debugInstalled(bool value) => _installed = value;

  @visibleForTesting
  void debugReset() {
    _installed = false;
    _isolatePlaylist = null;
    _hosts.clear();
    _systemMissed.clear();
    _answers.clear();
    _choices = const {};
    debugAsk = null;
    debugSystemLookup = null;
  }
}

@visibleForTesting
(List<InternetAddress>, Duration) dohAnswer(String body) {
  final json = jsonDecode(body);
  final answers = json is Map ? json['Answer'] : null;
  final out = <InternetAddress>[];
  var ttl = 3600;
  for (final a in answers is List ? answers : const []) {
    if (a is! Map || a['type'] != 1) continue;
    final address = InternetAddress.tryParse(a['data']?.toString() ?? '');
    if (address == null || address.type != InternetAddressType.IPv4) continue;
    out.add(address);
    final t = a['TTL'];
    if (t is num && t < ttl) ttl = t.toInt();
  }
  return (out, Duration(seconds: ttl.clamp(60, 3600)));
}

void installPlaylistDns(StorageService storage) {
  PlaylistDns.instance
    .._installed = true
    ..attach(storage)
    ..notePlaylists(storage.getPlaylists());
  HttpOverrides.global = PlaylistDnsOverrides();
}

class PlaylistDnsOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (uri, proxyHost, proxyPort) =>
        PlaylistDns.instance.connect(uri, proxyHost, proxyPort, context);
    return client;
  }
}
