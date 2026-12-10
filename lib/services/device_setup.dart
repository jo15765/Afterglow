import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';
import 'cloud_catalog_secret.dart';

/// Preference names copied to another device. A viewer's own copy of a
/// name (`name__vp_id`, or a playlist suffix before that) is included.
const setupPreferenceBases = [
  AppConstants.keyPlaylists,
  AppConstants.keyArchiveSources,
  AppConstants.keyArchiveSourcePrefs,
  AppConstants.keyArchiveFavorites,
  AppConstants.keyFavorites,
  AppConstants.keyFavoriteSeries,
  AppConstants.keyHiddenGroups,
  AppConstants.keyHiddenChannels,
  AppConstants.keyShownGroups,
  AppConstants.keyFavoritedGroups,
  AppConstants.keyGroupLocks,
  AppConstants.keyHiddenPlaylistGroups,
  AppConstants.keyFavoriteLiveOrder,
  AppConstants.keyFavoriteLiveSort,
  AppConstants.keyViewerProfiles,
  AppConstants.keyPaletteId,
  AppConstants.keyRefinedFinish,
  AppConstants.keyFocusStyle,
  AppConstants.keyUiSize,
  AppConstants.keyCompactUi,
  AppConstants.keyMainTabs,
  AppConstants.keyLayoutMode,
  AppConstants.keyMinimalist,
  AppConstants.keyUiTexture,
  AppConstants.keyGroupColors,
  AppConstants.keyJellyseerrUrl,
  AppConstants.keyJellyseerrKey,
];

bool isSetupPreference(String key) {
  for (final base in setupPreferenceBases) {
    if (key == base ||
        key.startsWith('${base}_') ||
        key.startsWith('$base${AppConstants.viewerKeySuffix}')) {
      return true;
    }
  }
  return false;
}

/// One device's playlist, media servers, stars, hidden groups and theme,
/// carried by a 6-digit code on the catalog API.
class DeviceSetup {
  static Future<({String code, int expiresIn})> share() async {
    final prefs = await _export();
    final res = await http
        .post(
          Uri.parse('${CloudCatalogSecret.baseUrl}/api/setup/share'),
          headers: {
            ..._headers(),
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'email': CloudCatalogSecret.email,
            'prefs': prefs,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw DeviceSetupException(_error(res.body, res.statusCode));
    }
    final json = jsonDecode(res.body);
    if (json is! Map) throw DeviceSetupException('No code returned');
    return (
      code: '${json['code']}',
      expiresIn: int.tryParse('${json['expiresIn']}') ?? 600,
    );
  }

  static Future<void> claim(
    String code, {
    void Function(String step)? onStep,
  }) async {
    onStep?.call('Reading the code');
    final digits = code.trim();
    final res = await http
        .post(
          Uri.parse('${CloudCatalogSecret.baseUrl}/api/setup/claim'),
          headers: {
            ..._headers(),
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'code': digits}),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw DeviceSetupException(_error(res.body, res.statusCode));
    }
    final json = jsonDecode(res.body);
    if (json is! Map || json['prefs'] is! Map) {
      throw DeviceSetupException('Setup was empty');
    }
    await _apply(json['prefs'] as Map, onStep);
  }

  static Map<String, String> _headers() => {
        'Accept': 'application/json',
        'X-Olympus-Api-Key': CloudCatalogSecret.apiKey,
        'X-Device-Id': CloudCatalogSecret.deviceId,
        'X-Device-Token': CloudCatalogSecret.deviceToken,
      };

  static Future<Map<String, dynamic>> _export() async {
    final prefs = await SharedPreferences.getInstance();
    final out = <String, dynamic>{};
    for (final key in prefs.getKeys()) {
      if (!isSetupPreference(key)) continue;
      final value = _read(prefs, key);
      if (value != null) out[key] = value;
    }
    return out;
  }

  static Map<String, dynamic>? _read(SharedPreferences prefs, String key) {
    try {
      final list = prefs.getStringList(key);
      if (list != null) return {'t': 'l', 'v': list};
    } catch (_) {}
    try {
      final text = prefs.getString(key);
      if (text != null) return {'t': 's', 'v': text};
    } catch (_) {}
    try {
      final flag = prefs.getBool(key);
      if (flag != null) return {'t': 'b', 'v': flag};
    } catch (_) {}
    try {
      final number = prefs.getInt(key);
      if (number != null) return {'t': 'i', 'v': number};
    } catch (_) {}
    try {
      final number = prefs.getDouble(key);
      if (number != null) return {'t': 'd', 'v': number};
    } catch (_) {}
    return null;
  }

  static const _copySteps = <(String, List<String>)>[
    ('Playlists', [AppConstants.keyPlaylists]),
    (
      'Emby and Jellyfin',
      [
        AppConstants.keyArchiveSources,
        AppConstants.keyArchiveSourcePrefs,
        AppConstants.keyArchiveFavorites,
      ],
    ),
    (
      'Stars',
      [
        AppConstants.keyFavorites,
        AppConstants.keyFavoriteSeries,
        AppConstants.keyFavoritedGroups,
        AppConstants.keyFavoriteLiveOrder,
        AppConstants.keyFavoriteLiveSort,
      ],
    ),
    (
      'Hidden groups',
      [
        AppConstants.keyHiddenGroups,
        AppConstants.keyHiddenChannels,
        AppConstants.keyShownGroups,
        AppConstants.keyGroupLocks,
        AppConstants.keyHiddenPlaylistGroups,
      ],
    ),
    (
      'Theme',
      [
        AppConstants.keyViewerProfiles,
        AppConstants.keyPaletteId,
        AppConstants.keyRefinedFinish,
        AppConstants.keyFocusStyle,
        AppConstants.keyUiSize,
        AppConstants.keyCompactUi,
        AppConstants.keyMainTabs,
        AppConstants.keyLayoutMode,
        AppConstants.keyMinimalist,
        AppConstants.keyUiTexture,
        AppConstants.keyGroupColors,
      ],
    ),
    (
      'Jellyseerr',
      [AppConstants.keyJellyseerrUrl, AppConstants.keyJellyseerrKey],
    ),
  ];

  static bool _matches(String key, List<String> bases) {
    for (final base in bases) {
      if (key == base ||
          key.startsWith('${base}_') ||
          key.startsWith('$base${AppConstants.viewerKeySuffix}')) {
        return true;
      }
    }
    return false;
  }

  static Future<void> _apply(Map raw, void Function(String step)? onStep) async {
    final prefs = await SharedPreferences.getInstance();
    final seen = <String>{};
    for (final step in _copySteps) {
      onStep?.call(step.$1);
      for (final entry in raw.entries) {
        if (!_matches(entry.key, step.$2)) continue;
        seen.add(entry.key);
        await _write(prefs, entry.key, entry.value);
      }
    }
    for (final entry in raw.entries) {
      if (seen.contains(entry.key) || !isSetupPreference(entry.key)) continue;
      await _write(prefs, entry.key, entry.value);
    }
  }

  static Future<void> _write(
      SharedPreferences prefs, String key, Object? value) async {
    if (value is! Map) return;
    switch (value['t']) {
      case 's':
        final text = value['v'];
        if (text is String) await prefs.setString(key, text);
      case 'b':
        final flag = value['v'];
        if (flag is bool) await prefs.setBool(key, flag);
      case 'i':
        final number = value['v'];
        if (number is int) await prefs.setInt(key, number);
      case 'd':
        final number = value['v'];
        if (number is num) await prefs.setDouble(key, number.toDouble());
      case 'l':
        final list = value['v'];
        if (list is List) {
          await prefs.setStringList(key, [for (final item in list) '$item']);
        }
    }
  }

  static String _error(String body, int status) {
    try {
      final json = jsonDecode(body);
      if (json is Map && json['error'] is String) return json['error'] as String;
    } catch (_) {}
    return 'Setup failed ($status)';
  }
}

class DeviceSetupException implements Exception {
  DeviceSetupException(this.message);
  final String message;
  @override
  String toString() => message;
}
