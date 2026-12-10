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

/// One profile's YouTube Music sign-in (owner, 2026-12-05: "Do option one.
/// It's optional and doesn't break our no data collection since we don't
/// keep anything on our server"): the music.youtube.com cookies Google's own
/// sign-in page left in a web view, as Metrolist and other YouTube Music
/// apps keep them. With them YouTube Music answers as the account: its own
/// Quick picks and mixes, liked songs, playlists, albums and artists.
///
/// It works like a password, so it is kept apart from everything else
/// ([YtmAccounts]): its own file on this device, for this profile only.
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

  /// music.youtube.com's cookies (name -> value).
  final Map<String, String> cookies;
  final DateTime linked;

  /// The account's name, @handle and picture (YouTube Music's account menu).
  final String? name;
  final String? handle;
  final String? photo;

  /// Songs played in V-Musik go into the account's YouTube history, so
  /// YouTube Music's own Quick picks learn from them too.
  final bool history;

  /// Google stopped taking this sign-in (signed out elsewhere, a password
  /// change): V-Musik is signed out until the viewer signs in again.
  final bool expired;

  static const musicOrigin = 'https://music.youtube.com';

  /// Tells one sign-in from another (caches made with an older one).
  String get key => 'ytm-${linked.microsecondsSinceEpoch}';

  String get cookieHeader =>
      [for (final e in cookies.entries) '${e.key}=${e.value}'].join('; ');

  String? get _sapisid => cookies['SAPISID'] ?? cookies['__Secure-3PAPISID'];

  /// YouTube's signed-in web header: `SAPISIDHASH <time>_<sha1 of "time
  /// SAPISID origin">`, as music.youtube.com sends it.
  String? authorization(DateTime now, {String origin = musicOrigin}) {
    final sapisid = _sapisid;
    if (sapisid == null || sapisid.isEmpty) return null;
    final time = now.millisecondsSinceEpoch ~/ 1000;
    final hash = crypto.sha1.convert(utf8.encode('$time $sapisid $origin'));
    return 'SAPISIDHASH ${time}_$hash';
  }

  /// Whether [cookies] are a finished Google sign-in: SAPISID and a SID
  /// cookie (Google sets them together once the sign-in is done).
  static bool signedIn(Map<String, String> cookies) =>
      (cookies['SAPISID'] ?? cookies['__Secure-3PAPISID'] ?? '').isNotEmpty &&
      (cookies.containsKey('SID') ||
          cookies.containsKey('__Secure-1PSID') ||
          cookies.containsKey('__Secure-3PSID'));

  /// "a=1; b=2" (a web view's cookie header) -> {a: 1, b: 2}.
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

  /// The cookies a response's Set-Cookie header sets, without the ones it
  /// deletes. package:http joins several Set-Cookie headers with commas and
  /// an Expires date has one too ("Thu, 01 Jan 2026"), so a cookie starts
  /// only where a comma is followed by `name=`.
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

/// Where [YtmAccounts] keeps its text.
abstract class SecretStore {
  Future<String?> read();

  /// Null deletes it.
  Future<void> write(String? text);
}

/// The sign-ins' own file. Android: the folder Android's own backup and its
/// copy to a new phone always leave out (`noBackupFilesDir`), sealed with a
/// Keystore key that can't leave the device (`SecretBox.kt`), so even a
/// copy of the file opens nowhere else. Computers: the app's own folder.
/// Never in the settings store, so Transfer, backups, sync, Send log and
/// the AI tools never see it.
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
      // Another device's file (a copied app folder) or a lost key: null.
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
        // A box whose Keystore fails: still the folder backups leave out.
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

/// The YouTube Music sign-ins on this device, one per profile.
class YtmAccounts extends ChangeNotifier {
  YtmAccounts({SecretStore? store}) : _store = store ?? const SecretFile();

  static final instance = YtmAccounts();

  final SecretStore _store;

  /// The profile in use: set by the app root
  /// (`StorageService.getActiveViewerId`).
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

  /// This profile's sign-in, also one Google ended ([YtmSignIn.expired]).
  YtmSignIn? get current => _all[viewer()];

  /// This profile's working sign-in: what YouTube Music is asked with.
  YtmSignIn? get active => activeFor(viewer());

  /// [viewerId]'s working sign-in: the V-Musik server answers each login
  /// as its own profile, whichever profile the box shows.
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

  /// Forgets the profile's sign-in on this device (Sign out).
  Future<void> unlink({String? viewerId}) async {
    await load();
    final id = viewerId ?? viewer();
    if (!_all.containsKey(id)) return;
    _all = {..._all}..remove(id);
    await _save();
    notifyListeners();
  }

  /// A profile was deleted.
  Future<void> forgetViewer(String viewerId) => unlink(viewerId: viewerId);

  Future<void> setHistory(bool on) async {
    final signIn = current;
    if (signIn == null || signIn.history == on) return;
    _all = {..._all, viewer(): signIn.copyWith(history: on)};
    await _save();
    notifyListeners();
  }

  /// Google answered [signIn]'s requests as signed out: V-Musik goes back to
  /// signed out until the viewer signs in again (V-Musik settings say so).
  Future<void> markExpired(YtmSignIn signIn) async {
    final entry = _entryOf(signIn);
    if (entry == null || entry.value.expired) return;
    debugPrint('Music: signed this device out');
    _all = {..._all, entry.key: entry.value.copyWith(expired: true)};
    await _save();
    notifyListeners();
  }

  /// Cookies a YouTube Music answer renewed (its Set-Cookie): kept a few
  /// seconds later, without telling the screens (nothing they show changed).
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

  /// The profile in use changed: screens showing YouTube Music reload.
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
