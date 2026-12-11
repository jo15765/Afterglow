import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../models/playlist_profile.dart';
import '../utils/desktop_platform.dart' show isAppleTv;
import 'auto_start.dart';
import 'content_updates.dart';
import 'device_defaults.dart';
import 'device_memory_service.dart';
import 'episode_alerts_background.dart';
import 'sports_phone_notifications.dart';
import 'phone_pairing_service.dart' show kPairRelayBase, kRelayAppHeaders;
import 'playlist_user_agent.dart';

class AppLog {
  AppLog._();

  static const _maxLines = 3000;
  static const _maxFileBytes = 1024 * 1024;
  static const _sendPrevBytes = 96 * 1024;
  static const _logcatLines = 2500;
  static const _logcatMaxChars = 350 * 1024;

  static final _lines = ListQueue<String>();
  static IOSink? _sink;
  static int _fileBytes = 0;
  static File? _prev;
  static File? _stepFile;
  static int _stepId = 0;

  static Future<void> capture(
    Future<void> Function() body, {
    Future<void> Function()? setup,
  }) async {
    final done = Completer<void>();
    runZonedGuarded(
      () async {
        if (setup != null) await setup();
        await _openFile();
        final flutterError = FlutterError.onError;
        FlutterError.onError = (details) {
          add('FLUTTER ERROR: ${details.exceptionAsString()}\n'
              '${details.stack ?? ''}');
          flutterError?.call(details);
        };
        PlatformDispatcher.instance.onError = (error, stack) {
          add('UNCAUGHT: $error\n$stack');
          return true;
        };
        await body();
        if (!done.isCompleted) done.complete();
      },
      (error, stack) {
        add('UNCAUGHT (zone): $error\n$stack');
        if (!done.isCompleted) done.complete();
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) {
          add(line);
          parent.print(zone, line);
        },
      ),
    );
    return done.future;
  }

  static Future<void> _openFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final current = File('${dir.path}/vespertv_log.txt');
      final prev = File('${dir.path}/vespertv_log_prev.txt');
      if (await current.exists()) {
        if (await prev.exists()) await prev.delete();
        await current.rename(prev.path);
      }
      _prev = prev;
      _sink = current.openWrite();
      final step = File('${dir.path}/vespertv_step.txt');
      _stepFile = step;
      final last = await takeLastStep(step);
      if (last != null) {
        add('LastStep: the previous session ended during: $last');
      }

      if (isAppleTv) {
        final note = await const MethodChannel('vespertv/crash')
            .invokeMethod<String>('take')
            .catchError((Object _) => null);
        if (note != null && note.trim().isNotEmpty) {
          for (final line in note.trim().split('\n').take(25)) {
            add('NativeCrash: $line');
          }
        }
      }
    } catch (_) {
      _sink = null;
    }
  }

  static int step(String what) {
    final id = ++_stepId;
    final file = _stepFile;
    if (file == null) return id;
    try {
      file.writeAsStringSync('${_stamp(DateTime.now())} $what', flush: true);
    } catch (_) {}
    return id;
  }

  @visibleForTesting
  static Future<String?> takeLastStep(File file) async {
    try {
      if (!await file.exists()) return null;
      final last = (await file.readAsString()).trim();
      await file.delete();
      return last.isEmpty ? null : last;
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static set stepFileForTest(File? file) => _stepFile = file;

  static void stepDone(int id) {
    if (id != _stepId) return;
    try {
      final file = _stepFile;
      if (file != null && file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  static void add(String line) {
    final entry = '${_stamp(DateTime.now())} $line';
    _lines.addLast(entry);
    while (_lines.length > _maxLines) {
      _lines.removeFirst();
    }
    final sink = _sink;
    if (sink != null && _fileBytes < _maxFileBytes) {
      _fileBytes += entry.length + 1;
      try {
        sink.writeln(entry);
      } catch (_) {}
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _stamp(DateTime now) =>
      '${_two(now.hour)}:${_two(now.minute)}:${_two(now.second)}'
      '.${now.millisecond.toString().padLeft(3, '0')}';

  static Future<String> collect() async {
    final out = StringBuffer();
    out.writeln('== Device');
    for (final line in await _deviceLines()) {
      out.writeln(line);
    }
    out.writeln();
    out.writeln('== This session (app)');
    _lines.forEach(out.writeln);
    try {
      await _sink?.flush();
    } catch (_) {}
    final prev = _prev;
    if (prev != null && await prev.exists()) {
      try {
        final bytes = await prev.readAsBytes();
        final from = max(0, bytes.length - _sendPrevBytes);
        out.writeln();
        out.writeln('== Previous session (app, last '
            '${((bytes.length - from) / 1024).round()} KB)');
        out.writeln(utf8.decode(bytes.sublist(from), allowMalformed: true));
      } catch (_) {}
    }
    if (Platform.isAndroid) {
      out.writeln();
      out.writeln(await EpisodeAlertsBackground.diagnostics());
      out.writeln(await SportsPhoneNotifications.diagnostics());
      out.writeln(await ContentUpdates.diagnostics());
      final autoStart = await AutoStart.diagnostics();
      if (autoStart.isNotEmpty) out.writeln(autoStart);
      final exits = await DeviceMemoryService.lastExits();
      if (exits.isNotEmpty) {
        out.writeln('== Last exits (Android, newest first)');
        exits.forEach(out.writeln);
        out.writeln();
      }
      out.writeln('== Android logcat (this process)');
      out.writeln(await _logcat());
    }
    return out.toString();
  }

  static Future<List<String>> _deviceLines() async {
    final lines = <String>[];
    try {
      final info = await PackageInfo.fromPlatform();
      lines.add('App: Afterglow TV ${info.version}+${info.buildNumber}');
    } catch (_) {}
    if (Platform.isAndroid) {
      Future<String> prop(String name) async {
        try {
          final r = await Process.run('getprop', [name]);
          return '${r.stdout}'.trim();
        } catch (_) {
          return '';
        }
      }

      lines.add('Device: ${await prop('ro.product.manufacturer')} '
          '${await prop('ro.product.model')}');
      lines.add('Android: ${await prop('ro.build.version.release')} '
          '(SDK ${await prop('ro.build.version.sdk')}), '
          'build ${await prop('ro.build.display.id')}');
    } else {
      lines.add('OS: ${Platform.operatingSystem} '
          '${Platform.operatingSystemVersion}');
    }
    lines.add('CPUs: ${Platform.numberOfProcessors}');
    lines.add('Locale: ${Platform.localeName}');
    lines.add(DeviceDefaults.describe());

    lines.addAll(PlaylistUserAgent.instance.describe());
    return lines;
  }

  static Future<String> _logcat() async {
    try {

      final r = await Process.run('logcat', [
        '-d', '-v', 'time', '-t', '$_logcatLines', '--pid', '$pid',
        'CCodecBuffers:S', 'CCodecConfig:S', 'CCodecBufferChannel:S',
        'CCodec:S', 'InsetsSource:S', '*:V',
      ]);
      var text = '${r.stdout}';

      if (text.length > _logcatMaxChars) {
        text = text.substring(text.length - _logcatMaxChars);
      }
      return text.trim().isEmpty ? '(empty: ${r.stderr})'.trim() : text;
    } catch (e) {
      return '(logcat unavailable: $e)';
    }
  }

  static String redact(String text, List<PlaylistProfile> profiles) {
    final secrets = <String>{};
    for (final p in profiles) {
      for (final s in [
        p.xtreamUsername,
        p.xtreamPassword,
        _host(p.xtreamServer),
        _host(p.m3uUrl),
        _host(p.epgUrl),
        ...?p.playlistEpgUrls?.map(_host),
        ...p.backupServers.map(_host),
      ]) {
        if (s != null && s.trim().length >= 3) secrets.add(s.trim());
      }
    }

    final sorted = secrets.toList()
      ..sort((a, b) => b.length.compareTo(a.length));

    var out = text.replaceAllMapped(
        RegExp(r'\b(https?|rtmp|rtsp|udp)://[^\s"<>]+'),
        (m) => '${m[1]}://<url>');
    for (final s in sorted) {
      out = out.replaceAll(s, '<secret>');
    }
    out = out
        .replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+'), '<email>')
        .replaceAll(RegExp(r'\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b'), '<ip>')
        .replaceAllMapped(
            RegExp(
                r'((?:user(?:name)?|pass(?:word)?|token|api_?key|key|auth\w*|secret)\s*[=:]\s*)[^\s&,;"]+',
                caseSensitive: false),
            (m) => '${m[1]}<redacted>')
        .replaceAll(RegExp(r'\b[A-Za-z0-9_\-]{32,}\b'), '<token>');
    return out;
  }

  static String? _host(String? url) {
    if (url == null || url.trim().isEmpty) return null;
    final uri = Uri.tryParse(
        url.trim().contains('://') ? url.trim() : 'http://${url.trim()}');
    final host = uri?.host ?? '';
    return host.isEmpty ? null : host;
  }

  static String newCode() {
    const chars = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
    final r = Random.secure();
    return 'LOG-${List.generate(6, (_) => chars[r.nextInt(chars.length)]).join()}';
  }

  static Future<void> send(String code, String text) async {
    final body = utf8.encode(text);

    final trimmed = body.length > 900 * 1024
        ? body.sublist(body.length - 900 * 1024)
        : body;
    final res = await http
        .post(Uri.parse('$kPairRelayBase/api/log'),
            headers: {
              ...kRelayAppHeaders,
              'Content-Type': 'text/plain; charset=utf-8',
              'X-Log-Code': code,
            },
            body: trimmed)
        .timeout(const Duration(seconds: 30));
    if (res.statusCode == 429) throw const TooManyLogsException();
    if (res.statusCode != 204 && res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode}');
    }
  }
}

class TooManyLogsException implements Exception {
  const TooManyLogsException();
}
