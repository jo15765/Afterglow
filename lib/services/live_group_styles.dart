import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../l10n/l10n.dart';
import 'live_style_scene.dart';

class LiveGroupStyle {
  const LiveGroupStyle({
    required this.id,
    required this.names,
    required this.category,
    required this.fade,
    required this.layers,
    this.pulse = 0,
    this.scene,
  });

  final String id;

  final Map<String, String> names;

  final String category;

  bool get isMine => category == LiveGroupStyles.mineCategory;

  final List<Color> fade;

  final double pulse;
  final List<LiveStyleLayer> layers;

  final LiveStyleScene? scene;

  String get name => names[L10n.code] ?? names['en'] ?? id;

  Color get swatch =>
      fade.isEmpty ? const Color(0xFFFFFFFF) : fade.first.withValues(alpha: 1);

  String get colorId => '${LiveGroupStyles.prefix}$id';

  static LiveGroupStyle? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || !RegExp(r'^[a-z0-9][a-z0-9-]{0,44}$').hasMatch(id)) {
      return null;
    }
    final engine = json['engine'];
    if (engine is num && engine > LiveGroupStyles.engine) return null;
    final names = <String, String>{};
    final rawNames = json['name'];
    if (rawNames is String) names['en'] = rawNames;
    if (rawNames is Map) {
      rawNames.forEach((k, v) {
        if (k is String && v is String && v.trim().isNotEmpty) {
          names[k] = v.trim();
        }
      });
    }
    if (names['en'] == null) return null;
    final fade = [
      for (final c in (json['fade'] as List?) ?? const [])
        if (liveStyleColor(c) case final color?) color,
    ];
    final layers = [
      for (final l in (json['layers'] as List?) ?? const [])
        if (LiveStyleLayer.fromJson(l) case final layer?) layer,
    ];
    final scene = LiveStyleScene.fromJson(json['scene']);
    if (fade.isEmpty && layers.isEmpty && scene == null) return null;
    return LiveGroupStyle(
      id: id,
      names: names,
      category: (json['category'] as String?) ?? '',
      fade: fade,
      pulse: _num(json['pulse'], 0, 0, 4),
      layers: layers,
      scene: scene,
    );
  }
}

class LiveStyleLayer {
  const LiveStyleLayer({
    required this.shape,
    required this.motion,
    this.count = 10,
    this.minSize = 4,
    this.maxSize = 8,
    this.speed = 10,
    this.colors = const [Color(0xFFFFFFFF)],
    this.minOpacity = 0.6,
    this.maxOpacity = 1,
    this.spin = 0,
    this.sway = 0,
    this.tilt = 0,
    this.gap = 1,
    this.glow = false,
    this.fadeOut = false,
    this.xBand = const (0, 1),
    this.yBand = const (0, 1),
    this.chars = '',
  });

  static const shapes = {
    'dot', 'snowflake', 'star4', 'star5', 'heart', 'spark', 'bubble',
    'confetti', 'balloon', 'puck', 'dash', 'vline', 'hline', 'char', 'band',
  };
  static const motions = {
    'fall', 'rise', 'drift', 'drift-left', 'twinkle', 'chase', 'streak',
    'bounce', 'roll', 'slide', 'arc', 'burst', 'still', 'wave',
  };

  final String shape;
  final String motion;
  final int count;
  final double minSize, maxSize;

  final double speed;
  final List<Color> colors;
  final double minOpacity, maxOpacity;

  final double spin;

  final double sway;

  final double tilt;

  final double gap;
  final bool glow;

  final bool fadeOut;

  final (double, double) xBand, yBand;

  final String chars;

  static LiveStyleLayer? fromJson(Object? json) {
    if (json is! Map) return null;
    final shape = json['shape'];
    final motion = json['motion'];
    if (shape is! String || motion is! String) return null;
    final known = shapes.contains(shape) ||
        (shape.startsWith('glyph:') &&
            liveStyleGlyphs.containsKey(shape.substring(6)));
    if (!known || !motions.contains(motion)) return null;
    final size = _pair(json['size'], 4, 8, 0.5, 60);
    final opacity = _pair(json['opacity'], 0.6, 1, 0, 1);
    final colors = [
      for (final c in switch (json['color']) {
        final List l => l,
        final Object o => [o],
        null => const [],
      })
        if (liveStyleColor(c) case final color?) color,
    ];
    return LiveStyleLayer(
      shape: shape,
      motion: motion,
      count: _num(json['count'], 10, 1, 40).round(),
      minSize: size.$1,
      maxSize: size.$2,
      speed: _num(json['speed'], 10, 0, 600),
      colors: colors.isEmpty ? const [Color(0xFFFFFFFF)] : colors,
      minOpacity: opacity.$1,
      maxOpacity: opacity.$2,
      spin: _num(json['spin'], 0, -4, 4),
      sway: _num(json['sway'], 0, 0, 60),
      tilt: _num(json['tilt'], 0, -3, 3),
      gap: _num(json['gap'], 1, 0, 30),
      glow: json['glow'] == true,
      fadeOut: json['fadeOut'] == true,
      xBand: _pair(json['x'], 0, 1, 0, 1),
      yBand: _pair(json['y'], 0, 1, 0, 1),
      chars: (json['chars'] as String?) ?? '01',
    );
  }
}

double _num(Object? v, double fallback, double min, double max) =>
    v is num && v.isFinite ? v.toDouble().clamp(min, max) : fallback;

(double, double) _pair(Object? v, double a, double b, double min, double max) {
  if (v is num) {
    final n = _num(v, a, min, max);
    return (n, n);
  }
  if (v is List && v.length == 2) {
    final x = _num(v[0], a, min, max);
    final y = _num(v[1], b, min, max);
    return x <= y ? (x, y) : (y, x);
  }
  return (a, b);
}

Color? liveStyleColor(Object? v) {
  if (v is! String) return null;
  final hex = v.startsWith('#') ? v.substring(1) : v;
  final n = int.tryParse(hex, radix: 16);
  if (n == null) return null;
  return switch (hex.length) {
    6 => Color(0xFF000000 | n),
    8 => Color(n),
    _ => null,
  };
}

const liveStyleGlyphs = <String, IconData>{
  'sports_soccer': Icons.sports_soccer,
  'sports_hockey': Icons.sports_hockey,
  'sports_football': Icons.sports_football,
  'sports_basketball': Icons.sports_basketball,
  'sports_baseball': Icons.sports_baseball,
  'sports_tennis': Icons.sports_tennis,
  'sports_golf': Icons.sports_golf,
  'sports_motorsports': Icons.sports_motorsports,
  'sports_rugby': Icons.sports_rugby,
  'sports_volleyball': Icons.sports_volleyball,
  'sports_cricket': Icons.sports_cricket,
  'sports_mma': Icons.sports_mma,
  'emoji_events': Icons.emoji_events,
  'music_note': Icons.music_note,
  'movie': Icons.movie,
  'eco': Icons.eco,
  'local_florist': Icons.local_florist,
  'ac_unit': Icons.ac_unit,
  'favorite': Icons.favorite,
  'bolt': Icons.bolt,
  'pets': Icons.pets,
  'cake': Icons.cake,
  'rocket_launch': Icons.rocket_launch,
  'park': Icons.park,
  'nightlight': Icons.nightlight,
  'local_fire_department': Icons.local_fire_department,
  'celebration': Icons.celebration,
  'sports_esports': Icons.sports_esports,
};

class LiveGroupStyles {
  LiveGroupStyles._();
  static final instance = LiveGroupStyles._();

  static const prefix = 'style:';

  static const mineCategory = 'mine';

  static const engine = 2;

  static const bankUrl = String.fromEnvironment('VESPER_STYLES_URL',
      defaultValue: 'https://afterglow.invalid/styles/group-styles.json');

  static const _fileName = 'live_group_styles.json';
  static const _refreshAfter = Duration(hours: 24);
  static const _maxBytes = 1024 * 1024;

  @visibleForTesting
  static http.Client? debugClient;

  @visibleForTesting
  static String? debugFolder;

  static bool isStyleId(String? colorId) =>
      colorId != null && colorId.startsWith(prefix);

  final styles = ValueNotifier<List<LiveGroupStyle>>(const []);
  Map<String, LiveGroupStyle> _byId = const {};
  List<LiveGroupStyle> _bank = const [];
  List<LiveGroupStyle> _mine = const [];

  Future<void>? _reading;
  Future<List<LiveGroupStyle>>? _downloading;
  bool _read = false;
  bool _downloaded = false;
  DateTime? _savedAt;

  LiveGroupStyle? styleOf(String? colorId) =>
      isStyleId(colorId) ? _byId[colorId!.substring(prefix.length)] : null;

  void ensureLoaded({String? wanted}) {
    if (!_read) {
      _reading ??= _readSaved().whenComplete(() {
        _reading = null;
        _read = true;
        _refreshIfDue(wanted);
      });
      return;
    }
    _refreshIfDue(wanted);
  }

  void _refreshIfDue(String? wanted) {
    if (_downloaded || _downloading != null) return;
    final missing = wanted != null && styleOf(wanted) == null;
    final old = _savedAt == null ||
        DateTime.now().difference(_savedAt!) > _refreshAfter;
    if (missing || old) unawaited(download().catchError((_) => styles.value));
  }

  Future<List<LiveGroupStyle>> load() async {
    if (!_read) {
      _reading ??= _readSaved().whenComplete(() {
        _reading = null;
        _read = true;
      });
      await _reading;
    }
    if (_downloaded && _bank.isNotEmpty) return styles.value;
    try {
      await download();
      return styles.value;
    } catch (e) {
      if (styles.value.isNotEmpty) return styles.value;
      rethrow;
    }
  }

  void useMine(List<LiveGroupStyle> mine) {
    _mine = List.unmodifiable(mine);
    _publish();
  }

  Future<List<LiveGroupStyle>> download() =>
      _downloading ??= _download().whenComplete(() => _downloading = null);

  Future<List<LiveGroupStyle>> _download() async {
    final client = debugClient ?? http.Client();
    try {
      final response = await client.get(Uri.parse(bankUrl), headers: const {
        'Accept': 'application/json'
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw 'HTTP ${response.statusCode}';
      if (response.bodyBytes.length > _maxBytes) throw 'too big';
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      final parsed = parse(body);
      if (parsed.isEmpty) throw 'no styles';
      _downloaded = true;
      _use(parsed);
      _savedAt = DateTime.now();
      try {
        final file = await _file();
        if (file != null) await file.writeAsString(body, flush: true);
      } catch (e) {
        debugPrint('LiveStyles: save failed: $e');
      }
      debugPrint('LiveStyles: ${parsed.length} styles downloaded');
      return parsed;
    } catch (e) {
      debugPrint('LiveStyles: download failed: $e');
      rethrow;
    } finally {
      if (debugClient == null) client.close();
    }
  }

  Future<void> _readSaved() async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return;
      _savedAt = await file.lastModified();
      final parsed = parse(await file.readAsString());
      if (parsed.isNotEmpty) _use(parsed);
    } catch (e) {
      debugPrint('LiveStyles: saved bank unreadable: $e');
    }
  }

  void _use(List<LiveGroupStyle> list) {
    _bank = list;
    _publish();
  }

  void _publish() {
    final all = [..._mine, ..._bank];
    _byId = {for (final s in all) s.id: s};
    styles.value = List.unmodifiable(all);
  }

  static List<LiveGroupStyle> parse(String body) {
    final Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      return const [];
    }
    final list = entriesOf(json);
    final seen = <String>{};
    return [
      for (final s in list)
        if (LiveGroupStyle.fromJson(s) case final style?)
          if (seen.add(style.id)) style,
    ];
  }

  static List<Object?> entriesOf(Object? json) => switch (json) {
        {'styles': final List l} => l,
        final List l => l,
        {'id': _} => [json],
        _ => const [],
      };

  static Future<File?> _file() async {
    if (kIsWeb) return null;
    final folder = debugFolder ?? (await getApplicationSupportDirectory()).path;
    return File('$folder/$_fileName');
  }

  @visibleForTesting
  void debugReset() {
    _byId = const {};
    _bank = const [];
    _mine = const [];
    styles.value = const [];
    _read = false;
    _downloaded = false;
    _savedAt = null;
    _reading = null;
    _downloading = null;
  }

  @visibleForTesting
  void debugUse(List<LiveGroupStyle> list) {
    _read = true;
    _downloaded = true;
    _savedAt = DateTime.now();
    _use(list);
  }
}
