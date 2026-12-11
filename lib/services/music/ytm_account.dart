// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../utils/constants.dart';

@immutable
class YtmSignIn {
  const YtmSignIn({
    required this.cookies,
    required this.linked,
    this.name,
    this.handle,
    this.photo,
    this.history = true,
    this.expired = false,
  });

  final Map<String, String> cookies;
  final DateTime linked;

  final String? name;
  final String? handle;
  final String? photo;

  final bool history;

  final bool expired;

  static const musicOrigin = 'https://music.youtube.com';

  String get key => 'ytm-${linked.microsecondsSinceEpoch}';

  String get cookieHeader =>
      [for (final e in cookies.entries) '${e.key}=${e.value}'].join('; ');

  String? get _sapisid => cookies['SAPISID'] ?? cookies['__Secure-3PAPISID'];

  String? authorization(DateTime now, {String origin = musicOrigin}) {
    final sapisid = _sapisid;
    if (sapisid == null || sapisid.isEmpty) return null;
    final time = now.millisecondsSinceEpoch ~/ 1000;
    final hash = crypto.sha1.convert(utf8.encode('$time $sapisid $origin'));
    return 'SAPISIDHASH ${time}_$hash';
  }

  static bool signedIn(Map<String, String> cookies) =>
      (cookies['SAPISID'] ?? cookies['__Secure-3PAPISID'] ?? '').isNotEmpty &&
      (cookies.containsKey('SID') ||
          cookies.containsKey('__Secure-1PSID') ||
          cookies.containsKey('__Secure-3PSID'));

  static Map<String, String> parseCookieHeader(String header) {
    final out = <String, String>{};
    for (final part in header.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final name = part.substring(0, eq).trim();
      if (name.isNotEmpty) out[name] = part.substring(eq + 1).trim();
    }
    return out;
  }

  static Map<String, String> setCookies(String? header) {
    if (header == null || header.trim().isEmpty) return const {};
    final out = <String, String>{};
    for (final cookie in header.split(RegExp(r',(?=\s*[A-Za-z0-9_\-.]+=)'))) {
      final parts = cookie.split(';');
      final first = parts.first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      final name = first.substring(0, eq).trim();
      final value = first.substring(eq + 1).trim();
      final attributes = [
        for (final a in parts.skip(1)) a.trim().toLowerCase()
      ];
      final deleted = value.isEmpty ||
          attributes.any((a) =>
              a == 'max-age=0' ||
              a.startsWith('max-age=-') ||
              (a.startsWith('expires=') && a.contains('1970')));
      if (!deleted) out[name] = value;
    }
    return out;
  }

  YtmSignIn copyWith({
    Map<String, String>? cookies,
    String? name,
    String? handle,
    String? photo,
    bool? history,
    bool? expired,
  }) =>
      YtmSignIn(
        cookies: cookies ?? this.cookies,
        linked: linked,
        name: name ?? this.name,
        handle: handle ?? this.handle,
        photo: photo ?? this.photo,
        history: history ?? this.history,
        expired: expired ?? this.expired,
      );

  Map<String, Object?> toJson() => {
        'c': cookies,
        'l': linked.millisecondsSinceEpoch,
        if (name != null) 'n': name,
        if (handle != null) 'hd': handle,
        if (photo != null) 'p': photo,
        if (!history) 'h': false,
        if (expired) 'x': true,
      };

  static YtmSignIn? fromJson(Object? json) {
    if (json is! Map) return null;
    final raw = json['c'];
    final linked = json['l'];
    if (raw is! Map || linked is! int) return null;
    final cookies = <String, String>{
      for (final e in raw.entries)
        if (e.key is String && e.value is String)
          e.key as String: e.value as String
    };
    if (!signedIn(cookies)) return null;
    return YtmSignIn(
      cookies: cookies,
      linked: DateTime.fromMillisecondsSinceEpoch(linked),
      name: json['n'] as String?,
      handle: json['hd'] as String?,
      photo: json['p'] as String?,
      history: json['h'] != false,
      expired: json['x'] == true,
    );
  }
}

abstract class SecretStore {
  Future<String?> read();

  Future<void> write(String? text);
}

class SecretFile implements SecretStore {
  const SecretFile();

  static const _channel = MethodChannel('vespertv/secret_box');
  static const _name = 'ytm_accounts.json';

  Future<File> _file() async {
    if (Platform.isAndroid) {
      final dir = await _channel.invokeMethod<String>('dir');
      if (dir != null && dir.isNotEmpty) {
        return File('$dir${Platform.pathSeparator}$_name');
      }
    }
    final root = await getApplicationSupportDirectory();
    return File('${root.path}${Platform.pathSeparator}$_name');
  }

  @override
  Future<String?> read() async {
    final file = await _file();
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    if (!Platform.isAndroid) return text;
    final json = jsonDecode(text);
    if (json is! Map) return null;
    if (json['box'] case final String box) {

      return _channel.invokeMethod<String>('open', {'box': box});
    }
    return json['plain'] as String?;
  }

  @override
  Future<void> write(String? text) async {
    final file = await _file();
    if (text == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    var out = text;
    if (Platform.isAndroid) {
      try {
        final box = await _channel.invokeMethod<String>('seal', {'text': text});
        out = jsonEncode({'v': 1, 'box': box});
      } catch (e) {

        debugPrint('Music: sign-in kept unsealed (${e.runtimeType})');
        out = jsonEncode({'v': 1, 'plain': text});
      }
    }
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(out, flush: true);
    await temp.rename(file.path);
  }
}

class YtmAccounts extends ChangeNotifier {
  YtmAccounts({SecretStore? store}) : _store = store ?? const SecretFile();

  static final instance = YtmAccounts();

  final SecretStore _store;

  String Function() viewer = () => AppConstants.mainViewerId;

  Map<String, YtmSignIn> _all = const {};
  Future<void>? _loading;
  Timer? _saveTimer;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final text = await _store.read();
      final json = text == null ? null : jsonDecode(text);
      final accounts = json is Map ? json['accounts'] : null;
      if (accounts is Map) {
        _all = {
          for (final e in accounts.entries)
            if (e.key is String)
              if (YtmSignIn.fromJson(e.value) case final signIn?)
                e.key as String: signIn
        };
      }
    } catch (e) {
      debugPrint('Music: account sign-ins unreadable (${e.runtimeType})');
    }
    notifyListeners();
  }

  YtmSignIn? get current => _all[viewer()];

  YtmSignIn? get active => activeFor(viewer());

  YtmSignIn? activeFor(String viewerId) {
    final signIn = _all[viewerId];
    return signIn == null || signIn.expired ? null : signIn;
  }

  Future<void> link(YtmSignIn signIn, {String? viewerId}) async {
    await load();
    _all = {..._all, viewerId ?? viewer(): signIn};
    await _save();
    notifyListeners();
  }

  Future<void> unlink({String? viewerId}) async {
    await load();
    final id = viewerId ?? viewer();
    if (!_all.containsKey(id)) return;
    _all = {..._all}..remove(id);
    await _save();
    notifyListeners();
  }

  Future<void> forgetViewer(String viewerId) => unlink(viewerId: viewerId);

  Future<void> setHistory(bool on) async {
    final signIn = current;
    if (signIn == null || signIn.history == on) return;
    _all = {..._all, viewer(): signIn.copyWith(history: on)};
    await _save();
    notifyListeners();
  }

  Future<void> markExpired(YtmSignIn signIn) async {
    final entry = _entryOf(signIn);
    if (entry == null || entry.value.expired) return;
    debugPrint('Music: signed this device out');
    _all = {..._all, entry.key: entry.value.copyWith(expired: true)};
    await _save();
    notifyListeners();
  }

  void renewed(YtmSignIn signIn, Map<String, String> fresh) {
    if (fresh.isEmpty) return;
    final entry = _entryOf(signIn);
    if (entry == null) return;
    final merged = {...entry.value.cookies, ...fresh};
    if (mapEquals(merged, entry.value.cookies)) return;
    _all = {..._all, entry.key: entry.value.copyWith(cookies: merged)};
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 5), () => unawaited(_save()));
  }

  void viewerChanged() => notifyListeners();

  MapEntry<String, YtmSignIn>? _entryOf(YtmSignIn signIn) =>
      _all.entries.where((e) => e.value.key == signIn.key).firstOrNull;

  Future<void> _save() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    try {
      await _store.write(_all.isEmpty
          ? null
          : jsonEncode({
              'accounts': {
                for (final e in _all.entries) e.key: e.value.toJson()
              }
            }));
    } catch (e) {
      debugPrint('Music: sign-in not saved (${e.runtimeType})');
    }
  }

  @visibleForTesting
  Future<void> debugFlush() => _save();
}
