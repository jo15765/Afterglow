// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException, SocketException;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/l10n.dart';

/// What the provider answered when the app asked for a stream itself.
@immutable
class StreamOpenAnswer {
  const StreamOpenAnswer({
    this.status,
    this.reasonPhrase,
    this.contentType,
    this.note,
    this.tuliprox,
    this.error,
  });

  /// HTTP status, null = no answer at all ([error] says why).
  final int? status;
  final String? reasonPhrase;
  final String? contentType;

  /// The start of the provider's refusal text (tags removed, one line).
  final String? note;

  /// Tuliprox's `X-Tuliprox-Fallback` reason, when it sent one.
  final String? tuliprox;
  final String? error;

  /// The provider said no (HTTP 400 or more).
  bool get refused => (status ?? 0) >= 400;

  /// A refusal that names the account's connection limit: 429 / 458 / 509
  /// (what IPTV panels send for "max connections"), or a 401 / 403 / 503
  /// whose text says so.
  bool get connectionLimit {
    final s = status;
    if (s == null || s < 400) return false;
    if (s == 429 || s == 458 || s == 509) return true;
    final words = '${reasonPhrase ?? ''} ${note ?? ''} ${tuliprox ?? ''}';
    return _limitWords.hasMatch(words);
  }

  /// The provider has no such stream (404 / 410): the channel was removed
  /// or renamed on its side, not an account problem. A connection limit
  /// named in the text still wins.
  bool get gone => (status == 404 || status == 410) && !connectionLimit;

  static final _limitWords = RegExp(
      r'max(imum)?[\s_-]*(active[\s_-]*)?conn|connection[\s_-]*limit|'
      r'too[\s_-]*many|limit[\s_-]*reached|already[\s_-]*(in[\s_-]*use|'
      r'connected|streaming)',
      caseSensitive: false);

  /// One Send-log line (Send log removes addresses and account names).
  String get logText {
    final s = status;
    if (s == null) return 'no answer (${error ?? 'unknown'})';
    final parts = <String>[
      'HTTP $s${reasonPhrase == null || reasonPhrase!.isEmpty ? '' : ' $reasonPhrase'}',
      if (contentType != null && contentType!.isNotEmpty) contentType!,
      if (note != null && note!.isNotEmpty) '"$note"',
      if (tuliprox != null && tuliprox!.isNotEmpty) 'Tuliprox: $tuliprox',
    ];
    final verdict = !refused
        ? 'the provider sends this stream: the player failed for another reason'
        : connectionLimit
            ? 'refused: connection limit'
            : gone
                ? "refused: the provider doesn't have this stream"
                : 'refused by the provider';
    return '${parts.join(', ')} ($verdict)';
  }

  /// What the reconnect message says instead of "Reconnecting...", null =
  /// nothing worth saying (no refusal).
  String? get viewerMessage {
    if (!refused) return null;
    if (connectionLimit) {
      return tr('Your provider refused this channel: too many connections '
          'on this account. Still trying to reconnect...');
    }
    if (gone) {
      return tr(
          "Your provider doesn't have this channel any more (HTTP {code}). "
          'Still trying to reconnect...',
          {'code': '$status'});
    }
    return tr(
        'Your provider refused this channel (HTTP {code}). The account may be '
        'in use on another device, expired or blocked. Still trying to '
        'reconnect...',
        {'code': '$status'});
  }
}

/// iPhone / Apple TV / computers (mpv): when a stream fails to open, mpv
/// only says "Failed to open <url>". Android's player names the HTTP status
/// (`describeCause`); mpv doesn't, so a provider refusing the stream (a
/// one-connection account already in use, an expired line) looked like an
/// endless spinner with nothing in Send log to tell why (LOG-NSNXPY,
/// iPhone, 2026-11-29: every open failed in 2.5 s, the account API worked).
///
/// After such a failure the app asks the provider for the same address once
/// itself (same headers and user agent as mpv), reads the status and the
/// start of a refusal's text, and closes the connection at once: the stream
/// already failed, so this never takes a connection a playing stream holds.
/// At most once a minute per address.
class StreamOpenCheck {
  StreamOpenCheck._();

  /// Tests swap the HTTP client.
  @visibleForTesting
  static http.Client Function() clientFactory = http.Client.new;

  static const _askEvery = Duration(minutes: 1);

  /// How long a refusal keeps replacing "Reconnecting..." (reconnects wait
  /// up to 30 s between tries; a new ask comes after [_askEvery]).
  static const _shownFor = Duration(minutes: 3);
  static const _timeout = Duration(seconds: 6);
  static const _noteChars = 120;

  static final _opened = Expando<_Opened>('streamOpenCheck.opened');
  static final _answers = Expando<_Answered>('streamOpenCheck.answer');
  static final _askedAt = <String, DateTime>{};

  /// [player] opened [url] with [headers] ([openDesktopStream]).
  /// [userAgent] = what mpv sends when the headers name none.
  static void noteOpened(Object player, String url, Map<String, String> headers,
      String userAgent) {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      _opened[player] = null;
      return;
    }
    final all = Map<String, String>.of(headers);
    if (!all.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      all['User-Agent'] = userAgent;
    }
    // A reconnect reopens the same address: its answer stays (the
    // reconnect message keeps saying why).
    _opened[player] = _Opened(uri, all);
  }

  /// mpv on [player] said "Failed to open": ask the provider and log what
  /// it answered under [tag]. Null when nothing was asked (not a network
  /// stream, or the same address was asked less than a minute ago).
  static Future<StreamOpenAnswer?> afterFailedOpen(
      Object player, String tag) async {
    final opened = _opened[player];
    if (opened == null) return null;
    final key = opened.uri.toString();
    final now = DateTime.now();
    final last = _askedAt[key];
    if (last != null && now.difference(last) < _askEvery) return null;
    _askedAt[key] = now;
    if (_askedAt.length > 50) {
      _askedAt.removeWhere((_, t) => now.difference(t) >= _askEvery);
    }
    final answer = await ask(opened.uri, opened.headers);
    debugPrint('DesktopPlayer[$tag]: provider answer: ${answer.logText}');
    _answers[player] = _Answered(opened.uri, answer, DateTime.now());
    return answer;
  }

  /// The refusal message for [player]'s stream, when the provider refused
  /// that same address within the last [_shownFor].
  static String? viewerMessageFor(Object player) {
    final a = _answers[player];
    final opened = _opened[player];
    if (a == null || opened == null || a.uri != opened.uri) return null;
    if (DateTime.now().difference(a.at) > _shownFor) return null;
    return a.answer.viewerMessage;
  }

  /// One request to [uri]: status, type and the start of a refusal's text.
  static Future<StreamOpenAnswer> ask(
      Uri uri, Map<String, String> headers) async {
    final client = clientFactory();
    try {
      final req = http.Request('GET', uri)
        ..headers.addAll(headers)
        ..followRedirects = true
        ..maxRedirects = 5;
      final res = await client.send(req).timeout(_timeout);
      final type = res.headers['content-type']?.split(';').first.trim();
      String? note;
      if (res.statusCode >= 400) {
        note = _noteOf(await _start(res.stream));
      }
      return StreamOpenAnswer(
          status: res.statusCode,
          reasonPhrase: res.reasonPhrase,
          contentType: type,
          note: note,
          tuliprox: res.headers['x-tuliprox-fallback']);
    } on TimeoutException {
      return StreamOpenAnswer(error: 'no answer in ${_timeout.inSeconds} s');
    } on HandshakeException {
      return const StreamOpenAnswer(error: 'secure connection failed');
    } on SocketException catch (e) {
      return StreamOpenAnswer(
          error: 'network: ${e.osError?.message ?? e.message}');
    } catch (e) {
      return StreamOpenAnswer(error: '${e.runtimeType}');
    } finally {
      // Closes the provider connection right away (a 200 is never read).
      client.close();
    }
  }

  /// The first bytes of a refusal's body (up to 2 s, 1 KB).
  static Future<String> _start(Stream<List<int>> body) async {
    final out = <int>[];
    final done = Completer<void>();
    late StreamSubscription<List<int>> sub;
    final timer = Timer(const Duration(seconds: 2), () {
      if (!done.isCompleted) done.complete();
    });
    sub = body.listen((chunk) {
      out.addAll(chunk);
      if (out.length >= 1024 && !done.isCompleted) done.complete();
    }, onDone: () {
      if (!done.isCompleted) done.complete();
    }, onError: (Object _) {
      if (!done.isCompleted) done.complete();
    }, cancelOnError: true);
    await done.future;
    timer.cancel();
    await sub.cancel();
    return utf8.decode(out.take(1024).toList(), allowMalformed: true);
  }

  /// One line of readable text: tags and controls out, spaces collapsed,
  /// [_noteChars] at most. Null when nothing readable is left.
  @visibleForTesting
  static String? noteOf(String body) => _noteOf(body);

  static String? _noteOf(String body) {
    final text = body
        .replaceAll(
            RegExp(r'<(script|style)[^>]*>.*?</\1>',
                caseSensitive: false, dotAll: true),
            ' ')
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'[\x00-\x1F\x7F�]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isEmpty) return null;
    return text.length <= _noteChars
        ? text
        : '${text.substring(0, _noteChars)}...';
  }

  @visibleForTesting
  static void resetForTest() => _askedAt.clear();
}

class _Opened {
  _Opened(this.uri, this.headers);
  final Uri uri;
  final Map<String, String> headers;
}

class _Answered {
  _Answered(this.uri, this.answer, this.at);
  final Uri uri;
  final StreamOpenAnswer answer;
  final DateTime at;
}
