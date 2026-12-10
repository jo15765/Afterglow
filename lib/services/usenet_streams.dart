// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/archive_models.dart';
import 'stream_resolver.dart' show LinkOpenFailed;

/// Usenet streams: a Stremio add-on's `nzbUrl` + `servers` (AIOStreams'
/// "Stremio NNTP", the Stremio NZB add-on...) played through the Nuvio usenet
/// engine (GPL-3.0, github.com/NuvioMedia/nuvio-usenet-engine). Android ships
/// it as an executable in the APK (android/usenet, `UsenetEngine.kt`); it
/// fetches the NZB, reads the articles from the viewer's usenet servers (RAR
/// sets included) and serves the file on a 127.0.0.1 link the player opens
/// like any other, seeking with byte ranges. Provider logins come from the
/// add-on's `servers` and stay in memory.
///
/// Android only for now: Apple doesn't let an app start another program, and
/// computers would need the engine's desktop builds. Elsewhere the streams
/// are left out and the picker says "Usenet only" ([supported]).
class UsenetStreams {
  UsenetStreams._();
  static final instance = UsenetStreams._();

  static const _channel = MethodChannel('vespertv/usenet');

  /// Test hooks: whether this device plays usenet, and the engine.
  @visibleForTesting
  bool? debugSupported;
  @visibleForTesting
  Future<UsenetSession> Function(UsenetRequest request)? debugOpen;
  @visibleForTesting
  void Function(String id)? debugClose;

  bool? _engineFound;

  /// Whether usenet streams are listed and played here: Android with the
  /// engine in the APK (an x86 box has none: the APK carries the ARM ones).
  bool get supported =>
      debugSupported ?? (Platform.isAndroid && (_engineFound ?? true));

  /// Asks Android whether the engine is installed (once, at startup).
  Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      _engineFound = await _channel.invokeMethod<bool>('available') ?? false;
      debugPrint(
          'Usenet: engine ${_engineFound! ? 'ready' : 'not in this APK'}');
    } catch (e) {
      _engineFound = false;
      debugPrint('Usenet: engine check failed (${e.runtimeType})');
    }
  }

  /// Played sessions by their local link, so [leave] can end one.
  final Map<String, String> _sessions = {};

  /// Opens [stream] on the engine and gives the local link to play. A
  /// series' [episode] helps it pick the file in a season pack.
  Future<UsenetSession> open(ArchiveStream stream,
      {ArchiveVideo? episode}) async {
    final request = UsenetRequest(
        nzbUrl: stream.nzbUrl!,
        servers: stream.servers,
        headers: stream.requestHeaders,
        fileIdx: stream.fileIdx,
        fileMustInclude: stream.fileMustInclude,
        season: episode?.season,
        episode: episode?.episode);
    final watch = Stopwatch()..start();
    final UsenetSession session;
    if (debugOpen case final open?) {
      session = await open(request);
    } else {
      try {
        final answer = await _channel.invokeMapMethod<String, Object?>(
            'open', request.toMap());
        session = UsenetSession.fromMap(answer ?? const {});
      } on PlatformException catch (e) {
        debugPrint('Usenet: open failed (${e.code}) after '
            '${watch.elapsedMilliseconds} ms: ${e.message ?? ''}');
        throw UsenetOpenFailed(e.message ?? '', scope: e.code);
      } on MissingPluginException {
        throw const UsenetOpenFailed('no engine', scope: 'engine');
      }
    }
    if (session.url.isEmpty) {
      throw const UsenetOpenFailed('no link', scope: 'engine');
    }
    _sessions[session.url] = session.id;
    debugPrint('Usenet: opened in ${watch.elapsedMilliseconds} ms, '
        '${(session.size / (1 << 20)).round()} MB, '
        '${request.servers.length} server(s)');
    return session;
  }

  /// The player left [url] (another title, a channel, stop): its session
  /// closes and the engine frees its connections and memory.
  void leave(String? url) {
    final id = url == null ? null : _sessions.remove(url);
    if (id == null) return;
    if (debugClose case final close?) {
      close(id);
      return;
    }
    unawaited(_channel
        .invokeMethod<void>('close', {'id': id}).catchError((Object _) {}));
  }

  /// Whether [url] is a link this service handed to the player.
  bool isSessionUrl(String url) => _sessions.containsKey(url);
}

/// What the engine needs to open one stream.
class UsenetRequest {
  const UsenetRequest({
    required this.nzbUrl,
    required this.servers,
    this.headers = const {},
    this.fileIdx,
    this.fileMustInclude,
    this.season,
    this.episode,
  });
  final String nzbUrl;
  final List<String> servers;
  final Map<String, String> headers;
  final int? fileIdx;
  final String? fileMustInclude;
  final int? season;
  final int? episode;

  Map<String, Object?> toMap() => {
        'nzbUrl': nzbUrl,
        'servers': servers,
        'headers': headers,
        if (fileIdx != null) 'fileIdx': fileIdx,
        if (fileMustInclude != null) 'fileMustInclude': fileMustInclude,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
      };
}

/// An open engine session: [url] is the local link the player opens.
class UsenetSession {
  const UsenetSession(
      {required this.id, required this.url, this.fileName, this.size = 0});
  final String id;
  final String url;
  final String? fileName;
  final int size;

  factory UsenetSession.fromMap(Map<String, Object?> m) => UsenetSession(
      id: '${m['id'] ?? ''}',
      url: '${m['url'] ?? ''}',
      fileName: m['filename'] as String?,
      size: (m['size'] as num?)?.toInt() ?? 0);
}

/// The engine couldn't open a stream: [scope] is `source` (this release:
/// articles gone, damaged, compressed archive...), `provider` (the usenet
/// server refused: login, quota) or `engine`.
class UsenetOpenFailed implements LinkOpenFailed {
  const UsenetOpenFailed(this.message, {this.scope = 'source'});
  final String message;
  final String scope;
  @override
  String toString() => 'UsenetOpenFailed($scope)';
}
