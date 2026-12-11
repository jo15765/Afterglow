import 'dart:convert';

import '../utils/constants.dart';

Map<String, Object?> matchSyncPlaylists(
    Map<String, Object?> local, Map<String, Object?> remote,
    {Map<String, Object?>? playlistSource}) {
  final ours = _idList((playlistSource ?? local)[AppConstants.keyPlaylists]);
  final theirs = _idList(remote[AppConstants.keyPlaylists]);
  if (ours == null || theirs == null) return local;
  final byAccount = <(String, String, String), List<String>>{};
  for (final p in theirs) {
    final account = _syncPlaylistAccount(p);
    if (account != null) {
      byAccount.putIfAbsent(account, () => []).add(p['id'] as String);
    }
  }
  final ids = <String, String>{};
  for (final p in ours) {
    final matches = byAccount[_syncPlaylistAccount(p)];
    if (matches == null || matches.length != 1 || matches.single == p['id']) {
      continue;
    }
    ids[p['id'] as String] = matches.single;
  }
  if (ids.isEmpty) return local;
  final definitions = _idList(local[AppConstants.keyPlaylists]);
  return definitions == null
      ? local
      : _SyncPlaylistRemap(ids).rewrite(local, definitions);
}

String? syncPlaylistAccount(Map<String, Object?> p) {
  final account = _syncPlaylistAccount(p);
  return account == null ? null : '${account.$1}|${account.$2}|${account.$3}';
}

(String, String, String)? _syncPlaylistAccount(Map<String, Object?> p) {
  final mode = p['mode'];
  final raw = mode == 'xtream' ? p['xtreamServer'] : p['m3uUrl'];
  if ((mode != 'xtream' && mode != 'm3u') || raw is! String) return null;
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  var url = uri.normalizePath().toString();

  if (mode == 'xtream' && !uri.hasQuery && !uri.hasFragment) {
    url = url.replaceFirst(RegExp(r'/+$'), '');
  }
  final user = mode == 'xtream' ? p['xtreamUsername'] : '';
  if (user is! String || (mode == 'xtream' && user.isEmpty)) return null;
  return (mode as String, url, user);
}

class _SyncPlaylistRemap {
  _SyncPlaylistRemap(this.ids);
  final Map<String, String> ids;

  String playlist(String id) => ids[id] ?? id;

  String composite(String id) {
    final split = id.indexOf('::');
    return split < 0
        ? id
        : '${playlist(id.substring(0, split))}${id.substring(split)}';
  }

  static const _playlistKeys = [
    AppConstants.keyHiddenGroups,
    AppConstants.keyShownGroups,
    AppConstants.keyHiddenChannels,
    AppConstants.keyGroupLocks,
    AppConstants.keyPlaylistEdits,
    AppConstants.keyEpgIdOverrides,
    AppConstants.keyChannelLinks,
    AppConstants.keyAutoPairedChannelLinks,
    AppConstants.keyAutoPairedEpgOverrides,
    AppConstants.keyFavoritedGroups,
    AppConstants.keyGroupColors,
    AppConstants.keyChannelOrder,
    '${AppConstants.keyGroupOrder}_tv',
    '${AppConstants.keyGroupOrder}_vod',
    '${AppConstants.keyGroupOrder}_series',
  ];

  String key(String original) {
    final at = original.indexOf(AppConstants.viewerKeySuffix);
    var bare = at < 0 ? original : original.substring(0, at);
    final suffix = at < 0 ? '' : original.substring(at);
    for (final prefix in _playlistKeys) {
      if (bare.startsWith('${prefix}_')) {
        bare = '${prefix}_${playlist(bare.substring(prefix.length + 1))}';
        return '$bare$suffix';
      }
    }
    for (final prefix in [
      AppConstants.keyLastPositionPrefix,
      AppConstants.keyLastDurationPrefix
    ]) {
      if (!bare.startsWith(prefix)) continue;
      final id = bare.substring(prefix.length);
      return '$prefix${id.startsWith('frac:') ? 'frac:${composite(id.substring(5))}' : composite(id)}$suffix';
    }
    return original;
  }

  Map<String, Object?> rewrite(
      Map<String, Object?> local, List<Map<String, Object?>> playlists) {
    final out = <String, Object?>{};

    final entries = local.entries.toList()
      ..sort((a, b) {
        final ac = key(a.key) == a.key ? 0 : 1;
        final bc = key(b.key) == b.key ? 0 : 1;
        return ac != bc ? ac.compareTo(bc) : a.key.compareTo(b.key);
      });
    for (final entry in entries) {
      final target = key(entry.key);
      final value = _value(entry.key, entry.value);
      out[target] = out.containsKey(target) ? _join(value, out[target]) : value;
    }
    final seen = <String>{};
    final preferred = <String, Map<String, Object?>>{};
    for (final p in playlists) {
      final id = playlist(p['id'] as String);
      if (!preferred.containsKey(id) || !ids.containsKey(p['id'])) {
        preferred[id] = p;
      }
    }
    out[AppConstants.keyPlaylists] = _tag(
        's',
        jsonEncode([
          for (final p in playlists)
            if (seen.add(playlist(p['id'] as String)))
              {
                ...preferred[playlist(p['id'] as String)]!,
                'id': playlist(p['id'] as String)
              },
        ]));
    return out;
  }

  Object? _value(String originalKey, Object? value) {
    if (value is! Map) return value;
    final bare = originalKey.split(AppConstants.viewerKeySuffix).first;
    final raw = value['v'];
    Object? changed = raw;
    if (value['t'] == 'l' && raw is List) {
      if ([
        AppConstants.keyFavorites,
        AppConstants.keyFavoriteSeries,
        AppConstants.keyFavoriteLiveOrder,
        AppConstants.keyReal4kChannels
      ].contains(bare)) {
        changed =
            raw.map((id) => id is String ? composite(id) : id).toSet().toList();
      } else if (bare.startsWith('${AppConstants.keyHiddenPlaylistGroups}_') ||
          bare == AppConstants.keyPlaylistsOff) {
        changed =
            raw.map((id) => id is String ? playlist(id) : id).toSet().toList();
      }
    } else if (value['t'] == 's' && raw is String) {
      if (bare == AppConstants.keyLastChannelId) {
        changed = composite(raw);
      } else if (bare == AppConstants.keySportsPreferredPlaylist) {
        changed = playlist(raw);
      } else {
        try {
          final decoded = jsonDecode(raw);
          final mapped = RegExp(r'^file:recently_played(_vp_[A-Za-z0-9_-]+)?$')
                  .hasMatch(bare)
              ? _history(decoded)
              : _json(bare, decoded);
          if (!syncValuesEqual(decoded, mapped)) changed = jsonEncode(mapped);
        } catch (_) {

        }
      }
    }
    return syncValuesEqual(raw, changed) ? value : {...value, 'v': changed};
  }

  String _groupRef(String raw) {
    final at = raw.indexOf('\u0000');
    if (!raw.startsWith('p:') || at < 3) return raw;
    return 'p:${playlist(raw.substring(2, at))}${raw.substring(at)}';
  }

  Object? _mapKeys(Object? data) => data is Map
      ? {for (final e in data.entries) composite(e.key as String): e.value}
      : data;

  Object? _list(Object? data, {bool plain = false}) => data is List
      ? data
          .map((v) => v is String ? (plain ? playlist(v) : composite(v)) : v)
          .toSet()
          .toList()
      : data;

  Object? _values(Object? data) => data is Map
      ? {
          for (final e in data.entries)
            e.key: e.value is String ? composite(e.value as String) : e.value
        }
      : data;

  Object? _filters(Object? data) => data is Map
      ? {
          ...data,
          if (data.containsKey('Playlist'))
            'Playlist': _list(data['Playlist'], plain: true),
          if (data.containsKey('Group')) 'Group': _list(data['Group']),
        }
      : data;

  Object? _history(Object? data) => data is List
      ? [
          for (final row in data)
            if (row is Map)
              {
                ...row,
                if (row['id'] is String) 'id': composite(row['id'] as String),
                if (row['playlistId'] is String)
                  'playlistId': playlist(row['playlistId'] as String),
              }
            else
              row,
        ]
      : data;

  Object? _json(String bare, Object? data) {

    if (bare == AppConstants.keyVesperWatchList && data is List) {
      Object? title(Object? t) => t is Map ? (_history([t]) as List).single : t;
      return [
        for (final row in data)
          if (row is Map)
            {
              ...row,
              if (row['channel'] is Map) 'channel': title(row['channel']),
              if (row['series'] is Map) 'series': title(row['series']),
            }
          else
            row,
      ];
    }
    if (data is! Map) return data;
    if (bare == AppConstants.keyMultiviewPresets) {
      final presets = data['presets'];
      if (presets is! List) return data;
      return {
        ...data,
        'presets': [
          for (final p in presets)
            if (p is Map && p['screens'] is List)
              {
                ...p,
                'screens': [
                  for (final s in p['screens'] as List)
                    s is Map && s['id'] is String
                        ? {...s, 'id': composite(s['id'] as String)}
                        : s,
                ],
              }
            else
              p,
        ],
      };
    }
    if (bare == AppConstants.keySeriesSubtitles ||
        bare == AppConstants.keyAudioTrackChoices ||
        bare == AppConstants.keySavedLiveKeys ||
        bare == AppConstants.keySavedLineKeys) {
      return _mapKeys(data);
    }
    if (bare == AppConstants.keyMyGroups) {
      return {
        ...data,

        if (data['moves'] is Map) 'moves': _mapKeys(data['moves']),

        if (data['pmoves'] is Map)
          'pmoves': {
            for (final e in (data['pmoves'] as Map).entries)
              composite(e.key as String):
                  e.value is String ? _groupRef(e.value as String) : e.value,
          },
        if (data['copies'] is Map)
          'copies': {
            for (final e in (data['copies'] as Map).entries)
              composite(e.key as String): e.value is List
                  ? [
                      for (final r in e.value as List)
                        r is String ? _groupRef(r) : r
                    ]
                  : e.value,
          },
        if (data['order'] is Map)
          'order': {
            for (final e in (data['order'] as Map).entries)
              e.key: _list(e.value),
          },

        if (data['porder'] is Map)
          'porder': {
            for (final e in (data['porder'] as Map).entries)
              (e.key is String ? _groupRef(e.key as String) : e.key):
                  _list(e.value),
          },
      };
    }
    if (bare.startsWith('${AppConstants.keyPlaylistEdits}_')) {
      return {
        ...data,
        if (data['fallbacks'] is Map)
          'fallbacks': {
            for (final e in (data['fallbacks'] as Map).entries)
              e.key: _list(e.value),
          }
      };
    }
    if (bare.startsWith('${AppConstants.keyChannelLinks}_')) {
      return {
        for (final e in data.entries)
          e.key: e.value is Map && e.value['playlistId'] is String
              ? {
                  ...e.value as Map,
                  'playlistId': playlist(e.value['playlistId'] as String)
                }
              : e.value
      };
    }
    if (bare == AppConstants.keySportsChannelPicks) {
      return {
        ...data,
        'teams': _values(data['teams']),
        if (data['events'] is Map)
          'events': {
            for (final e in (data['events'] as Map).entries)
              e.key: e.value is Map && e.value['c'] is String
                  ? {...e.value as Map, 'c': composite(e.value['c'] as String)}
                  : e.value,
          }
      };
    }
    if (bare == AppConstants.keySportsChannelLists) {
      return {
        ...data,
        'picks': _values(data['picks']),
        if (data['tags'] is Map)
          'tags': {
            for (final e in (data['tags'] as Map).entries)
              composite(e.key as String): _filters(e.value),
          },
        if (data['sources'] is Map)
          'sources': {
            for (final e in (data['sources'] as Map).entries)
              e.key: e.value is Map
                  ? {...e.value as Map, 'ids': _list(e.value['ids'])}
                  : e.value,
          },
        if (data['lists'] is List)
          'lists': [
            for (final row in data['lists'] as List)
              if (row is Map)
                {
                  ...row,
                  'channels': _list(row['channels']),
                  'excluded': _list(row['excluded']),
                  'filters': _filters(row['filters'])
                }
              else
                row,
          ],
      };
    }

    return data;
  }
}

class SyncSnapshot {
  const SyncSnapshot(this.values, this.stamps);

  static const empty = SyncSnapshot({}, {});

  final Map<String, Object?> values;
  final Map<String, int> stamps;

  Map<String, Object?> toJson() => {'values': values, 'stamps': stamps};

  static SyncSnapshot fromJson(Object? json) {
    if (json is! Map) return empty;
    final values = json['values'];
    final stamps = json['stamps'];
    return SyncSnapshot(
      values is Map ? Map<String, Object?>.from(values) : const {},
      stamps is Map
          ? {
              for (final e in stamps.entries)
                if (e.value is int) '${e.key}': e.value as int
            }
          : const {},
    );
  }
}

bool keepSyncListWhenMissing(String key, Set<String> viewerIds) {
  final at = key.indexOf(AppConstants.viewerKeySuffix);
  final bare = at < 0 ? key : key.substring(0, at);
  final kept = bare == AppConstants.keyFavorites ||
      bare == AppConstants.keyFavoriteSeries ||
      [
        AppConstants.keyHiddenGroups,
        AppConstants.keyShownGroups,
        AppConstants.keyHiddenChannels,
        AppConstants.keyFavoritedGroups,

        AppConstants.keyGroupLocks,
      ].any((prefix) => bare.startsWith('${prefix}_'));
  if (!kept) return false;
  return at < 0 ||
      viewerIds
          .contains(key.substring(at + AppConstants.viewerKeySuffix.length));
}

Set<String> syncViewerIds(Map<String, Object?> values) => {
      AppConstants.mainViewerId,
      for (final p in _idList(values[AppConstants.keyViewerProfiles]) ??
          const <Map<String, Object?>>[])
        if (p['id'] is String) p['id'] as String,
    };

Map<String, int> stampLocalChanges(SyncSnapshot? base,
    Map<String, Object?> local, Map<String, int> pending, int now) {
  final baseValues = base?.values ?? const {};
  final out = <String, int>{};
  for (final key in {...local.keys, ...baseValues.keys}) {
    if (syncValuesEqual(local[key], baseValues[key])) continue;
    out[key] = pending[key] ?? now;
  }
  return out;
}

SyncSnapshot mergeSync({
  required SyncSnapshot? base,
  required Map<String, Object?> local,
  required SyncSnapshot remote,
  required Map<String, int> pending,
  bool Function(String key)? newestFirst,
}) {
  final values = <String, Object?>{};
  final stamps = <String, int>{...remote.stamps};
  final baseValues = base?.values ?? const {};
  final keys = {...remote.values.keys, ...local.keys, ...baseValues.keys};
  for (final key in keys) {
    final r = remote.values[key];
    final l = local[key];
    final localStamp = pending[key] ?? 0;
    final remoteStamp = remote.stamps[key] ?? 0;
    Object? result;
    if (base == null) {
      result = _join(l, r);
      if (!syncValuesEqual(result, r)) {
        stamps[key] = localStamp > remoteStamp ? localStamp : remoteStamp;
      }
    } else {
      final b = baseValues[key];
      final localChanged = !syncValuesEqual(l, b);
      final remoteChanged = !syncValuesEqual(r, b);
      if (!localChanged || syncValuesEqual(l, r)) {
        result = r;
      } else if (!remoteChanged) {
        result = l;
        stamps[key] = localStamp;
      } else {
        result = _both(b, l, r, localStamp > remoteStamp,
            recency: newestFirst?.call(key) ?? false);
        stamps[key] = localStamp > remoteStamp ? localStamp : remoteStamp;
      }
    }
    if (result != null) values[key] = result;
  }
  return SyncSnapshot(values, stamps);
}

Object? rebaseHeldEdit(Object? held, Object? local, Object? merged,
    {String? key}) {
  final lists = (_stringList(local) != null && _stringList(merged) != null) ||
      (_idList(local) != null && _idList(merged) != null);
  if (lists) return _both(held, local, merged, true);
  final lo = _jsonObject(local), mo = _jsonObject(merged);
  if (lo == null || mo == null) return local;
  final h = _jsonObject(held) ?? const {};
  final bare = key?.split(AppConstants.viewerKeySuffix).first;
  if (bare == AppConstants.keySavedLiveKeys ||
      bare == AppConstants.keySavedLineKeys) {

    return _tag('s', jsonEncode(_rebaseEntries(h, lo, mo)));
  }
  return _tag('s', jsonEncode(_rebaseObject(h, lo, mo)));
}

Map<String, Object?> _rebaseEntries(Map h, Map l, Map m) {
  final out = <String, Object?>{for (final e in m.entries) '${e.key}': e.value};
  for (final key in {...h.keys, ...l.keys}) {
    final inH = h.containsKey(key), inL = l.containsKey(key);
    if (inH == inL && syncValuesEqual(h[key], l[key])) continue;
    if (inL) {
      out['$key'] = l[key];
    } else {
      out.remove('$key');
    }
  }
  return out;
}

Map<String, Object?>? _jsonObject(Object? tagged) {
  if (tagged is! Map || tagged['t'] != 's') return null;
  final v = tagged['v'];
  if (v is! String || !v.trimLeft().startsWith('{')) return null;
  try {
    final o = jsonDecode(v);
    return o is Map ? {for (final e in o.entries) '${e.key}': e.value} : null;
  } catch (_) {
    return null;
  }
}

Map<String, Object?> _rebaseObject(Map h, Map l, Map m) {
  final out = <String, Object?>{for (final e in m.entries) '${e.key}': e.value};
  for (final key in {...h.keys, ...l.keys}) {
    final k = '$key';
    final inH = h.containsKey(key), inL = l.containsKey(key);
    final hv = h[key], lv = l[key];
    if (inH == inL && syncValuesEqual(hv, lv)) continue;
    if (inL) {
      out[k] = _rebaseValue(hv, lv, m[key]);
      continue;
    }

    final mv = m[key];
    final rest = hv is Map && mv is Map
        ? _rebaseObject(hv, const {}, mv)
        : hv is List && mv is List
            ? _rebaseValue(hv, const <Object?>[], mv)
            : null;
    if (rest == null ||
        (rest is Map && rest.isEmpty) ||
        (rest is List && rest.isEmpty)) {
      out.remove(k);
    } else {
      out[k] = rest;
    }
  }
  return out;
}

Object? _rebaseValue(Object? h, Object? l, Object? m) {
  if (l is Map && m is Map) return _rebaseObject(h is Map ? h : const {}, l, m);
  bool strings(Object? v) => v is List && v.every((x) => x is String);
  if (!strings(l) || !strings(m) || (h != null && !strings(h))) return l;
  final hs = [for (final x in (h as List?) ?? const []) x as String];
  final ls = [for (final x in l as List) x as String];
  final ms = [for (final x in m as List) x as String];
  final hSet = hs.toSet(), lSet = ls.toSet();
  if (hs.isNotEmpty && hSet.length == lSet.length && hSet.containsAll(lSet)) {

    return [
      for (final x in ls)
        if (ms.contains(x)) x,
      for (final x in ms)
        if (!lSet.contains(x)) x,
    ];
  }
  final removed = hSet.difference(lSet);
  return [
    for (final x in ms)
      if (!removed.contains(x)) x,
    for (final x in ls)
      if (!hSet.contains(x) && !ms.contains(x)) x,
  ];
}

Object? _join(Object? l, Object? r) {
  if (r == null) return l;
  if (l == null) return r;
  final ls = _stringList(l), rs = _stringList(r);
  if (ls != null && rs != null) {
    return _tag('l', [...rs, ...ls.where((x) => !rs.contains(x))]);
  }
  final li = _idList(l), ri = _idList(r);
  if (li != null && ri != null) {
    final ids = {for (final e in ri) _entryId(e)};
    return _tag('s',
        jsonEncode([...ri, ...li.where((e) => !ids.contains(_entryId(e)))]));
  }
  return r;
}

Object? _both(Object? b, Object? l, Object? r, bool localNewer,
    {bool recency = false}) {
  final ls = _stringList(l), rs = _stringList(r);
  if (ls != null && rs != null) {
    final bs = _stringList(b) ?? const <String>[];
    final removed = bs.where((x) => !ls.contains(x)).toSet();
    return _tag('l', [
      for (final x in rs)
        if (!removed.contains(x)) x,
      for (final x in ls)
        if (!bs.contains(x) && !rs.contains(x)) x,
    ]);
  }
  final li = _idList(l), ri = _idList(r);
  if (li != null && ri != null) {
    final bi = _idList(b) ?? const <Map<String, Object?>>[];
    return _tag(
        's', jsonEncode(_mergeById(bi, li, ri, localNewer, recency: recency)));
  }
  return localNewer ? l : r;
}

List<Map<String, Object?>> _mergeById(List<Map<String, Object?>> b,
    List<Map<String, Object?>> l, List<Map<String, Object?>> r, bool localNewer,
    {bool recency = false}) {
  Map<Object?, Map<String, Object?>> byId(List<Map<String, Object?>> list) =>
      {for (final e in list) _entryId(e): e};
  final bm = byId(b), lm = byId(l), rm = byId(r);
  final out = <Map<String, Object?>>[];
  final (first, second) = recency && localNewer ? (l, r) : (r, l);
  final order = {

    if (recency) ...[
      for (final e in [...first, ...second])
        if (!bm.containsKey(_entryId(e))) _entryId(e),
    ],
    ...first.map(_entryId),
    ...second.map(_entryId),
  };
  for (final id in order) {
    final be = bm[id], le = lm[id], re = rm[id];
    final localChanged = !syncValuesEqual(le, be);
    final remoteChanged = !syncValuesEqual(re, be);
    final Map<String, Object?>? pick;
    if (!localChanged || syncValuesEqual(le, re)) {
      pick = re;
    } else if (!remoteChanged) {
      pick = le;
    } else {

      pick = le == null ? re : (re == null ? le : (localNewer ? le : re));
    }
    if (pick != null) out.add(pick);
  }
  return out;
}

Map<String, Object?> _tag(String t, Object v) => {'t': t, 'v': v};

List<String>? _stringList(Object? tagged) {
  if (tagged is! Map || tagged['t'] != 'l') return null;
  final v = tagged['v'];
  return v is List ? [for (final s in v) '$s'] : null;
}

String syncKeyLabel(String key) {
  final at = key.indexOf(AppConstants.viewerKeySuffix);
  var bare = at < 0 ? key : key.substring(0, at);

  final playlist = RegExp(r'^(.+)_(\d{8,})$').firstMatch(bare);
  if (playlist != null) {
    final id = playlist[2]!;
    bare = '${playlist[1]}(playlist ..${id.substring(id.length - 4)})';
  }
  if (at < 0) return bare;
  final id = key.substring(at + AppConstants.viewerKeySuffix.length);
  final tail = id.length > 4 ? id.substring(id.length - 4) : id;
  return '$bare(profile ..$tail)';
}

String syncListChange(Object? before, Object? after) {
  final b = _stringList(before) ?? const <String>[];
  final a = _stringList(after) ?? const <String>[];
  Map<String, int> byPlaylist(List<String> ids) {
    final out = <String, int>{};
    for (final id in ids) {
      final at = id.indexOf('::');
      final p = at < 0 ? '-' : id.substring(0, at);
      out[p] = (out[p] ?? 0) + 1;
    }
    return out;
  }

  final bs = b.toSet(), as = a.toSet();
  final pb = byPlaylist(b), pa = byPlaylist(a);
  final playlists = {...pb.keys, ...pa.keys}.toList()..sort();
  return '${b.length} -> ${a.length} '
      '(+${as.difference(bs).length} -${bs.difference(as).length})'
      '${playlists.map((p) => ' $p:${pb[p] ?? 0}->${pa[p] ?? 0}').join()}';
}

Object? _entryId(Map<String, Object?> e) {
  final id = e['id'];
  if (id is String) return id;
  if (e['added'] is num) {
    final title = _watchListId(e);
    if (title != null) return title;
  }
  final meta = e['meta'];
  return meta is Map ? '${e['src']}|${meta['id']}' : null;
}

String? _watchListId(Map<String, Object?> e) {
  final series = e['series'], channel = e['channel'], hub = e['hub'];
  if (series is Map) {
    return 's:${series['playlistId']}::series_${series['seriesId']}';
  }
  if (channel is Map) return 'c:${channel['id']}';
  final meta = hub is Map ? hub['meta'] : null;
  if (hub is Map && meta is Map) {
    return 'h:${hub['src']}|${meta['id']}|${meta['type']}';
  }
  return null;
}

List<Map<String, Object?>>? _idList(Object? tagged) {
  if (tagged is! Map || tagged['t'] != 's') return null;
  final v = tagged['v'];
  if (v is! String || !v.startsWith('[')) return null;
  try {
    final list = jsonDecode(v);
    if (list is! List) return null;
    final out = <Map<String, Object?>>[];
    for (final e in list) {
      if (e is! Map) return null;
      final entry = Map<String, Object?>.from(e);
      if (_entryId(entry) == null) return null;
      out.add(entry);
    }
    return out;
  } catch (_) {
    return null;
  }
}

bool syncValuesEqual(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (!b.containsKey(e.key) || !syncValuesEqual(e.value, b[e.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!syncValuesEqual(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is num && b is num) return a == b;
  return a == b;
}
