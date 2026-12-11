import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../utils/desktop_platform.dart';
import '../utils/alpha_build.dart';

enum UpdateChannel {

  stable,

  test;

  static UpdateChannel parse(String? name) => name == test.name ? test : stable;
}

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.apkSizeBytes,
    this.testBuild = false,
  });

  final String version;
  final String releaseNotes;

  final String downloadUrl;
  final int apkSizeBytes;

  final bool testBuild;
}

class ReleaseNote {
  const ReleaseNote({
    required this.version,
    required this.notes,
    this.published,
    this.testBuild = false,
  });

  final String version;

  final String notes;
  final DateTime? published;

  final bool testBuild;
}

class UpdateDownloadException implements Exception {
  const UpdateDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AppUpdateService {
  AppUpdateService(
      {http.Client? downloadClient,
      Future<Directory> Function()? cacheDirectory,
      @visibleForTesting http.Client? apiClient,
      @visibleForTesting String? operatingSystem,
      @visibleForTesting Future<String> Function()? installedVersion})
      : _downloadClient = downloadClient,
        _cacheDirectory = cacheDirectory ?? getTemporaryDirectory,
        _apiClient = apiClient,
        _os = operatingSystem ?? Platform.operatingSystem,
        _installedVersion = installedVersion ??
            (() async => (await PackageInfo.fromPlatform()).version);
  final http.Client? _downloadClient;
  final http.Client? _apiClient;
  final String _os;
  final Future<String> Function() _installedVersion;
  final Future<Directory> Function() _cacheDirectory;
  bool get downloadInBrowser => isDesktop;
  static const _channel = MethodChannel('com.nox.nox_iptv/app_update');

  static const _repoApi = 'https://api.github.com/repos/afterglow.invalid';
  static const _apiUrl = '$_repoApi/releases/latest';

  static const _listUrl = '$_repoApi/releases?per_page=20';

  static const _historyUrl = '$_repoApi/releases?per_page=40';

  Future<List<ReleaseNote>> releaseHistory(
      {UpdateChannel channel = UpdateChannel.stable}) async {
    final list = await _getJson(_historyUrl);
    return releaseNotesFrom(
        list is List ? list.whereType<Map<String, dynamic>>().toList() : [],
        channel);
  }

  @visibleForTesting
  static List<ReleaseNote> releaseNotesFrom(
      List<Map<String, dynamic>> releases, UpdateChannel channel) {
    final notes = <ReleaseNote>[
      for (final r in releases)
        if (r['draft'] != true &&
            (channel == UpdateChannel.test || r['prerelease'] != true) &&
            ((r['tag_name'] as String?)?.trim() ?? '').isNotEmpty)
          ReleaseNote(
            version: (r['tag_name'] as String).trim(),
            notes: (r['body'] as String?)?.trim() ?? '',
            published: DateTime.tryParse(
                    (r['published_at'] ?? r['created_at'] ?? '') as String)
                ?.toLocal(),
            testBuild: r['prerelease'] == true,
          ),
    ];

    notes.sort((a, b) => compareVersions(b.version, a.version));
    return notes;
  }

  static bool sameVersion(String version, String installed) =>
      compareVersions(version, installed) == 0;

  Future<UpdateInfo?> checkForUpdate(
      {UpdateChannel channel = UpdateChannel.stable}) async {

    if (kAlphaBuild) return null;

    if (_os == 'linux') return null;
    final latest = await _getJson(_apiUrl);
    final candidates = <Map<String, dynamic>>[
      if (latest is Map<String, dynamic>) latest,
    ];
    if (channel == UpdateChannel.test) {
      final list = await _getJson(_listUrl);
      if (list is List) {
        candidates.addAll(list.whereType<Map<String, dynamic>>());
      }
    }
    final release = pickNewest(candidates, _os);
    if (release == null) return null;
    final remote = (release['tag_name'] as String).trim();
    final installed = await _installedVersion();
    if (!shouldOffer(remote, installed, channel)) return null;
    final asset = pickAsset(
        (release['assets'] as List).cast<Map<String, dynamic>>(), _os);
    return UpdateInfo(
      version: remote,
      releaseNotes: (release['body'] as String?)?.trim() ?? '',
      downloadUrl: asset['browser_download_url'] as String,
      apkSizeBytes: (asset['size'] as int?) ?? 0,
      testBuild: release['prerelease'] == true,
    );
  }

  @visibleForTesting
  static Map<String, dynamic>? pickNewest(
      List<Map<String, dynamic>> releases, String os) {
    Map<String, dynamic>? best;
    for (final r in releases) {
      final tag = (r['tag_name'] as String?)?.trim() ?? '';
      if (tag.isEmpty || r['draft'] == true) continue;
      final assets = (r['assets'] as List?)?.cast<Map<String, dynamic>>();
      if (assets == null ||
          pickAsset(assets, os)['browser_download_url'] is! String) {
        continue;
      }
      if (best == null ||
          compareVersions(tag, (best['tag_name'] as String).trim()) > 0) {
        best = r;
      }
    }
    return best;
  }

  @visibleForTesting
  static bool shouldOffer(
      String remote, String installed, UpdateChannel channel) {
    if (_isTestVersion(installed) || channel == UpdateChannel.test) {
      return compareVersions(remote, installed) > 0;
    }
    return _isDifferent(remote, installed);
  }

  static bool _isTestVersion(String version) => version.contains('-');

  Future<Object?> _getJson(String url) async {
    final response = await (_apiClient?.get ?? http.get)(
      Uri.parse(url),
      headers: {
        'Accept': 'application/vnd.github+json',

        'Cache-Control': 'no-cache',
        'Pragma': 'no-cache',
      },
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode == 304) {

      return null;
    }
    if (response.statusCode != 200) {

      if (response.statusCode == 403 &&
          response.headers['x-ratelimit-remaining'] == '0') {
        final resetHeader = response.headers['x-ratelimit-reset'];
        final resetSeconds = int.tryParse(resetHeader ?? '');
        final waitMinutes = resetSeconds == null
            ? null
            : ((DateTime.fromMillisecondsSinceEpoch(resetSeconds * 1000)
                        .difference(DateTime.now())
                        .inSeconds) /
                    60)
                .ceil();
        throw Exception(waitMinutes != null && waitMinutes > 0
            ? trPlural(
                waitMinutes,
                'GitHub is temporarily rate-limiting update checks from this network — try again in about {n} minute.',
                'GitHub is temporarily rate-limiting update checks from this network — try again in about {n} minutes.')
            : tr(
                'GitHub is temporarily rate-limiting update checks from this network — try again shortly.'));
      }
      throw Exception('GitHub returned HTTP ${response.statusCode}');
    }
    return jsonDecode(response.body);
  }

  @visibleForTesting
  static Map<String, dynamic> pickAsset(
      List<Map<String, dynamic>> assets, String os) {
    bool matches(String name) => switch (os) {
          'android' => name.endsWith('.apk'),
          'macos' => name.endsWith('.dmg') || name.endsWith('-macos.zip'),
          'windows' => name.endsWith('.zip') && !name.endsWith('-macos.zip'),
          _ => false,
        };
    return assets.firstWhere(
        (a) => matches((a['name'] as String?)?.toLowerCase() ?? ''),
        orElse: () => const {});
  }

  static bool _isDifferent(String remote, String local) =>
      compareVersions(remote, local) != 0;

  @visibleForTesting
  static int compareVersions(String a, String b) {
    (List<int>, List<String>?) parse(String v) {
      v = v.trim();
      if (v.startsWith('v')) v = v.substring(1);
      final dash = v.indexOf('-');
      final core = dash < 0 ? v : v.substring(0, dash);
      return (
        core.split('.').map((s) => int.tryParse(s) ?? 0).toList(),
        dash < 0 ? null : v.substring(dash + 1).split('.'),
      );
    }

    final (ca, pa) = parse(a);
    final (cb, pb) = parse(b);
    for (var i = 0; i < ca.length || i < cb.length; i++) {
      final x = i < ca.length ? ca[i] : 0;
      final y = i < cb.length ? cb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    if (pa == null || pb == null) {
      return pa == pb ? 0 : (pa == null ? 1 : -1);
    }
    for (var i = 0; i < pa.length && i < pb.length; i++) {
      final x = int.tryParse(pa[i]);
      final y = int.tryParse(pb[i]);
      final c =
          x != null && y != null ? x.compareTo(y) : pa[i].compareTo(pb[i]);
      if (c != 0) return c;
    }
    return pa.length.compareTo(pb.length);
  }

  Future<File> downloadUpdate(String downloadUrl,
      {required int expectedSizeBytes,
      void Function(double fraction)? onProgress}) async {
    if (expectedSizeBytes <= 0) {
      throw UpdateDownloadException(tr(
          'Could not check the update size. Check for updates and try again.'));
    }
    final available = await getAvailableStorageBytes();

    final shortfall = expectedSizeBytes * 3 - available;
    if (shortfall > 0) {
      const mb = 1024 * 1024;
      throw UpdateDownloadException(tr('Free about {mb} MB and try again.',
          {'mb': (shortfall + mb - 1) ~/ mb}));
    }

    final client = _downloadClient ?? http.Client();
    File? file;
    IOSink? sink;
    try {
      final request = http.Request('GET', Uri.parse(downloadUrl));
      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw UpdateDownloadException(tr('Download failed. Please try again.'));
      }
      var received = 0;
      final dir = await _cacheDirectory();
      file = File(p.join(dir.path, 'noxplayer_update.apk'));
      sink = file.openWrite();
      await sink.addStream(response.stream.map((chunk) {
        received += chunk.length;
        if (received > expectedSizeBytes) {
          throw UpdateDownloadException(
              tr('Download failed. Please try again.'));
        }
        onProgress?.call(received / expectedSizeBytes);
        return chunk;
      }));
      await sink.close();
      sink = null;
      if (await file.length() != expectedSizeBytes) {
        throw UpdateDownloadException(tr('Download failed. Please try again.'));
      }
      return file;
    } catch (_) {

      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
      throw UpdateDownloadException(tr('Download failed. Please try again.'));
    } finally {
      if (_downloadClient == null) client.close();
    }
  }

  Future<int> getAvailableStorageBytes() async {
    try {
      final available =
          await _channel.invokeMethod<int>('getAvailableStorageBytes');
      if (available != null && available >= 0) return available;
    } catch (_) {

    }
    throw UpdateDownloadException(
        tr('Could not check free storage. Restart Afterglow TV and try again.'));
  }

  Future<bool> canRequestInstalls() async {
    final result = await _channel.invokeMethod<bool>('canRequestInstalls');
    return result ?? false;
  }

  Future<void> requestInstallPermission() =>
      _channel.invokeMethod('requestInstallPermission');

  Future<void> installApk(String filePath) =>
      _channel.invokeMethod('installApk', {'filePath': filePath});

  Future<void> installApkSession(String filePath) =>
      _channel.invokeMethod('installApkSession', {'filePath': filePath});

  Future<String?> lastInstallFailure() async {
    if (_os != 'android') return null;
    try {
      return await _channel.invokeMethod<String>('lastInstallFailure');
    } catch (_) {
      return null;
    }
  }

  Future<bool> openInBrowser(String url) =>
      launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}
