import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../utils/constants.dart';
import 'app_update_service.dart';
import 'external_player.dart';
import 'storage_service.dart';

class RemoteAction {
  const RemoteAction(this.id, this.label, this.icon, this.group, {this.help});

  final String id;
  final String label;
  final IconData icon;
  final RemoteActionGroup group;

  final String? help;

  static const all = <RemoteAction>[
    RemoteAction('play_pause', 'Play / Pause', Icons.play_arrow_outlined,
        RemoteActionGroup.playback),
    RemoteAction('stop', 'Stop playback', Icons.stop_outlined,
        RemoteActionGroup.playback),
    RemoteAction('full_screen', 'Full screen on the playing channel',
        Icons.fullscreen, RemoteActionGroup.playback),
    RemoteAction('last_channel', 'Previous channel', Icons.history,
        RemoteActionGroup.playback),
    RemoteAction('channel_up', 'Channel up', Icons.keyboard_arrow_up,
        RemoteActionGroup.playback,
        help: 'In the full-screen player'),
    RemoteAction('channel_down', 'Channel down', Icons.keyboard_arrow_down,
        RemoteActionGroup.playback,
        help: 'In the full-screen player'),
    RemoteAction(
        'info', 'Channel info', Icons.info_outline, RemoteActionGroup.playback,
        help: 'In the full-screen player'),

    RemoteAction('rewind', 'Rewind', Icons.fast_rewind_outlined,
        RemoteActionGroup.playback,
        help: 'In the full-screen player'),
    RemoteAction('fast_forward', 'Fast forward', Icons.fast_forward_outlined,
        RemoteActionGroup.playback,
        help: 'In the full-screen player'),
    RemoteAction(
        'favourites', 'Favourites', Icons.star_outline, RemoteActionGroup.open),
    RemoteAction('guide', 'Live guide', Icons.view_list_outlined,
        RemoteActionGroup.open),
    RemoteAction(
        'multiview', 'Multiview', Icons.grid_view, RemoteActionGroup.open),
    RemoteAction('sports', AppConstants.sportsTabName,
        Icons.sports_score_outlined, RemoteActionGroup.open),
    RemoteAction('hub', 'Media Hub', Icons.video_library_outlined,
        RemoteActionGroup.open),
    RemoteAction('search', 'Search', Icons.search, RemoteActionGroup.open),
    RemoteAction('home', 'Home', Icons.home_outlined, RemoteActionGroup.open),
    RemoteAction('settings', 'Settings', Icons.settings_outlined,
        RemoteActionGroup.open),
    RemoteAction('audio_next', 'Next audio track', Icons.audiotrack_outlined,
        RemoteActionGroup.player),
    RemoteAction('subtitles', 'Subtitles on / off',
        Icons.closed_caption_outlined, RemoteActionGroup.player),
    RemoteAction(
        'picture', 'Picture mode', Icons.aspect_ratio, RemoteActionGroup.player,
        help: 'In the full-screen player'),
    RemoteAction('record', 'Record this channel',
        Icons.fiber_manual_record_outlined, RemoteActionGroup.player),
  ];

  static RemoteAction? byId(String? id) =>
      id == null ? null : all.where((a) => a.id == id).firstOrNull;
}

enum RemoteActionGroup {
  playback('Playback'),
  open('Open'),
  player('Player options');

  const RemoteActionGroup(this.label);

  final String label;
}

@immutable
class RemoteBinding {
  const RemoteBinding({required this.keyId, this.short, this.hold});

  final int keyId;
  final String? short;
  final String? hold;

  RemoteBinding copyWith(
          {String? short,
          String? hold,
          bool clearShort = false,
          bool clearHold = false}) =>
      RemoteBinding(
          keyId: keyId,
          short: clearShort ? null : (short ?? this.short),
          hold: clearHold ? null : (hold ?? this.hold));

  bool get isEmpty => short == null && hold == null;

  Map<String, Object?> toJson() => {
        if (short != null) 's': short,
        if (hold != null) 'h': hold,
      };

  static RemoteBinding? fromJson(String key, Object? json) {
    final id = int.tryParse(key);
    if (id == null || json is! Map) return null;
    String? action(Object? v) =>
        v is String && RemoteAction.byId(v) != null ? v : null;
    final b = RemoteBinding(
        keyId: id, short: action(json['s']), hold: action(json['h']));
    return b.isEmpty ? null : b;
  }
}

enum PlayerArrow {
  left('Left', 'panel'),

  right('Right', 'last', 'opt:live_sources'),
  up('Up', 'channel_up'),
  down('Down', 'channel_down');

  const PlayerArrow(this.label, this.defaultAction,
      [this.defaultHoldAction = defaultHold]);

  final String label;
  final String defaultAction;

  final String defaultHoldAction;

  static const defaultHold = 'none';
  String get holdKey => '${name}Hold';

  static const actions = <(String, String)>[
    ('panel', 'Side drawer'),

    ('favourites', 'Favourites'),
    ('last', 'Last channel'),
    ('channel_up', 'Channel up'),
    ('channel_down', 'Channel down'),
    ('bar', 'Player bar'),

    ('back', 'Back to the guide'),

    ('opt:live_sources', 'Sources'),

    ('opt:game_stats', 'Game stats'),
    ('opt:episodes', 'Episodes'),
    ('opt:audio', 'Audio track'),
    ('opt:subtitles', 'Subtitles'),
    ('opt:audio_sync', 'Audio sync'),

    ('opt:subtitle_sync', 'Subtitle sync'),
    ('opt:skip_step', 'Skip buttons'),

    ('opt:speed', 'Speed'),
    ('opt:recall', 'Recall — go back to a recent channel'),
    ('opt:start_over', 'Watch from the start'),
    ('opt:reload', 'Reload channel'),
    ('opt:buffer', 'Live buffer'),
    ('opt:stream_info', 'Stream info'),
    ('opt:data_overlay', 'Show / hide the Data pool overlay'),
    ('opt:picture', 'Picture'),
    ('opt:multiview', 'Open in Multiview'),
    ('opt:search', 'Search'),

    ('opt:external_player', 'Open in external player'),
    ('none', 'Nothing'),
  ];

  static bool offered(String id) =>
      id != 'opt:external_player' || ExternalPlayer.onAndroid();

  static String? optionTileOf(String action) =>
      action.startsWith('opt:') ? action.substring(4) : null;
}

abstract interface class RemotePlayerTarget {
  void lastChannel();
  void zap(int step);

  void skip(int step);
  void showInfo();
  void cycleFit();
  void openMultiview();
  void close();
}

typedef RemoteActionRunner = Future<void> Function(String action);

class RemoteButtons {
  RemoteButtons._();

  static final instance = RemoteButtons._();

  StorageService? _storage;
  RemoteActionRunner? runner;

  bool Function() isActive = () => true;

  void Function(KeyDownEvent event)? get learning => _learning;
  set learning(void Function(KeyDownEvent event)? value) {
    if ((value == null) != (_learning == null)) {
      unawaited(RemoteKeys._call('setLearning', value != null));
    }
    _learning = value;
  }

  void Function(KeyDownEvent event)? _learning;

  final _players = <RemotePlayerTarget>[];
  RemotePlayerTarget? get player => _players.lastOrNull;
  void registerPlayer(RemotePlayerTarget p) => _players.add(p);
  void unregisterPlayer(RemotePlayerTarget p) => _players.remove(p);

  bool Function(String action)? home;

  final changes = ValueNotifier<int>(0);

  bool _installed = false;

  void attach(StorageService storage) {
    _storage = storage;
    _load();
  }

  void install() {
    if (_installed) return;
    _installed = true;
    FocusManager.instance.addEarlyKeyEventHandler((event) =>
        handle(event) ? KeyEventResult.handled : KeyEventResult.ignored);
  }

  int _cacheGen = -1;
  Map<int, RemoteBinding> _bindings = const {};
  Map<PlayerArrow, String> _arrows = const {};
  Map<PlayerArrow, String> _holds = const {};

  void _load() {
    final storage = _storage;
    if (storage == null) return;
    if (_cacheGen == storage.viewerGeneration) return;
    _cacheGen = storage.viewerGeneration;
    _bindings = decodeBindings(storage.getRemoteButtons());
    _arrows = decodeArrows(storage.getPlayerArrows());
    _holds = decodeArrowHolds(storage.getPlayerArrows());
    RemoteKeys._take(_bindings.keys);
  }

  static Map<int, RemoteBinding> decodeBindings(String? json) {
    if (json == null || json.isEmpty) return const {};
    try {
      final map = jsonDecode(json);
      if (map is! Map) return const {};
      return {
        for (final e in map.entries)
          if (RemoteBinding.fromJson('${e.key}', e.value) case final b?)
            b.keyId: b,
      };
    } catch (_) {
      return const {};
    }
  }

  static Map<PlayerArrow, String> decodeArrows(String? json) {
    if (json == null || json.isEmpty) return const {};
    try {
      final map = jsonDecode(json);
      if (map is! Map) return const {};
      final ids = {for (final a in PlayerArrow.actions) a.$1};
      return {
        for (final arrow in PlayerArrow.values)
          if (map[arrow.name] case final String v when ids.contains(v))
            arrow: v,
      };
    } catch (_) {
      return const {};
    }
  }

  static Map<PlayerArrow, String> decodeArrowHolds(String? json) {
    if (json == null || json.isEmpty) return const {};
    try {
      final map = jsonDecode(json);
      if (map is! Map) return const {};
      final ids = {for (final a in PlayerArrow.actions) a.$1};
      return {
        for (final arrow in PlayerArrow.values)
          if (map[arrow.holdKey] case final String v when ids.contains(v))
            arrow: v,
      };
    } catch (_) {
      return const {};
    }
  }

  List<RemoteBinding> get bindings {
    _load();
    return _bindings.values.toList();
  }

  RemoteBinding? bindingFor(int keyId) {
    _load();
    return _bindings[keyId];
  }

  Future<void> saveBinding(RemoteBinding binding) async {
    _load();
    final next = Map<int, RemoteBinding>.of(_bindings);
    if (binding.isEmpty) {
      next.remove(binding.keyId);
    } else {
      next[binding.keyId] = binding;
    }
    await _saveBindings(next);
  }

  Future<void> forget(int keyId) async {
    _load();
    final next = Map<int, RemoteBinding>.of(_bindings)..remove(keyId);
    await _saveBindings(next);
  }

  Future<void> _saveBindings(Map<int, RemoteBinding> next) async {
    _bindings = next;
    RemoteKeys._take(next.keys);
    await _storage?.setRemoteButtons(next.isEmpty
        ? null
        : jsonEncode({for (final b in next.values) '${b.keyId}': b.toJson()}));
    changes.value++;
  }

  String arrowAction(PlayerArrow arrow) {
    _load();
    return _arrows[arrow] ?? arrow.defaultAction;
  }

  Future<void> setArrow(PlayerArrow arrow, String action) async {
    _load();
    final next = Map<PlayerArrow, String>.of(_arrows);
    if (action == arrow.defaultAction) {
      next.remove(arrow);
    } else {
      next[arrow] = action;
    }
    _arrows = next;
    await _saveArrows();
  }

  String arrowHold(PlayerArrow arrow) {
    _load();
    return _holds[arrow] ?? arrow.defaultHoldAction;
  }

  Future<void> setArrowHold(PlayerArrow arrow, String action) async {
    _load();
    final next = Map<PlayerArrow, String>.of(_holds);
    if (action == arrow.defaultHoldAction) {
      next.remove(arrow);
    } else {
      next[arrow] = action;
    }
    _holds = next;
    await _saveArrows();
  }

  Future<void> _saveArrows() async {
    final json = {
      for (final e in _arrows.entries) e.key.name: e.value,
      for (final e in _holds.entries) e.key.holdKey: e.value,
    };
    await _storage?.setPlayerArrows(json.isEmpty ? null : jsonEncode(json));
    changes.value++;
  }

  bool get isCustomised {
    _load();
    return _bindings.isNotEmpty || _arrows.isNotEmpty || _holds.isNotEmpty;
  }

  Future<void> reset() async {
    _bindings = const {};
    RemoteKeys._take(const []);
    _arrows = const {};
    _holds = const {};
    await _storage?.setRemoteButtons(null);
    await _storage?.setPlayerArrows(null);
    changes.value++;
  }

  static bool isNavigation(KeyEvent event) {
    final k = event.logicalKey;
    return k == LogicalKeyboardKey.arrowUp ||
        k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.gameButtonA ||
        k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.goBack ||
        k == LogicalKeyboardKey.browserBack;
  }

  static final _names = <LogicalKeyboardKey, String>{
    LogicalKeyboardKey.channelUp: 'CH+',
    LogicalKeyboardKey.channelDown: 'CH-',
    LogicalKeyboardKey.mediaPlayPause: 'Play / Pause',
    LogicalKeyboardKey.mediaPlay: 'Play',
    LogicalKeyboardKey.mediaPause: 'Pause',
    LogicalKeyboardKey.mediaStop: 'Stop',
    LogicalKeyboardKey.mediaRecord: 'Record',
    LogicalKeyboardKey.mediaFastForward: 'Fast forward',
    LogicalKeyboardKey.mediaRewind: 'Rewind',
    LogicalKeyboardKey.mediaTrackNext: 'Next',
    LogicalKeyboardKey.mediaTrackPrevious: 'Previous',
    LogicalKeyboardKey.mediaLast: 'Last',
    LogicalKeyboardKey.guide: 'Guide',
    LogicalKeyboardKey.info: 'Info',
    LogicalKeyboardKey.browserFavorites: 'Bookmark',
    LogicalKeyboardKey.browserSearch: 'Search',
    LogicalKeyboardKey.launchAssistant: 'Assistant',
    LogicalKeyboardKey.colorF0Red: 'Red',
    LogicalKeyboardKey.colorF1Green: 'Green',
    LogicalKeyboardKey.colorF2Yellow: 'Yellow',
    LogicalKeyboardKey.colorF3Blue: 'Blue',
    LogicalKeyboardKey.closedCaptionToggle: 'Subtitles',
    LogicalKeyboardKey.tvInput: 'Input',
    LogicalKeyboardKey.settings: 'Settings',
    LogicalKeyboardKey.dvr: 'DVR',
  };

  static (String?, String) describe(int keyId) {
    final key = LogicalKeyboardKey.findKeyByKeyId(keyId);
    if (key != null) {
      final name = _names[key];
      if (name != null) return (name, name);
      final label = key.keyLabel.trim();
      if (label.isNotEmpty) return (null, label);
    }

    if (keyId >> 32 == 0x11) return (null, '#${keyId & 0xffffffff}');
    return (null, '#0x${keyId.toRadixString(16)}');
  }

  bool owns(KeyEvent event) {
    if (!isActive() || isNavigation(event)) return false;
    return bindingFor(event.logicalKey.keyId) != null;
  }

  final _held = <PhysicalKeyboardKey, _Held>{};

  @visibleForTesting
  bool handle(KeyEvent event) {

    _load();
    final physical = event.physicalKey;
    if (event is KeyUpEvent) {
      final held = _held.remove(physical);
      if (held == null) return false;
      final b = held.binding;
      if (b != null && !held.fired && b.hold != null && b.short != null) {
        _run(b.short!);
      }
      return true;
    }
    if (event is KeyRepeatEvent) {
      final held = _held[physical];
      if (held == null) return false;
      final b = held.binding;
      if (b != null && !held.fired && b.hold != null) {
        held.fired = true;
        _run(b.hold!);
      }
      return true;
    }
    if (event is! KeyDownEvent || isNavigation(event)) return false;
    final learn = learning;
    if (learn != null) {
      _held[physical] = _Held(null)..fired = true;
      learn(event);
      return true;
    }
    if (!isActive()) return false;
    final b = bindingFor(event.logicalKey.keyId);
    if (b == null || _typing) return false;
    final held = _Held(b);
    _held[physical] = held;
    if (b.hold == null) {
      held.fired = true;
      _run(b.short!);
    }
    return true;
  }

  static bool get _typing =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>() !=
      null;

  void _run(String action) {
    final run = runner;
    debugPrint('RemoteButtons: $action');
    if (run != null) unawaited(run(action));
  }
}

class RemoteKeys {
  RemoteKeys._();

  static const _channel = MethodChannel('vespertv/remote_keys');

  @visibleForTesting
  static bool? debugSupported;

  static Future<T?> _call<T>(String method, [Object? arguments]) async {
    if (!(debugSupported ?? Platform.isAndroid)) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (_) {
      return null;
    }
  }

  static List<int> _taken = const [];

  static void _take(Iterable<int> keyIds) {
    final codes = {for (final id in keyIds) ...androidKeyCodes(id)}.toList()
      ..sort();
    if (listEquals(codes, _taken)) return;
    _taken = codes;
    unawaited(_call('setTaken', codes));
  }

  static final Map<int, List<int>> _androidCodes = () {
    final out = <int, List<int>>{};
    kAndroidToLogicalKey
        .forEach((code, key) => (out[key.keyId] ??= <int>[]).add(code));
    return out;
  }();

  static List<int> androidKeyCodes(int keyId) {
    if (keyId & LogicalKeyboardKey.planeMask ==
        LogicalKeyboardKey.androidPlane) {
      return [keyId & LogicalKeyboardKey.valueMask];
    }
    return _androidCodes[keyId] ?? const [];
  }

  static const addonUrl =
      'https://afterglow.invalid/addons/remote-buttons.apk';

  static Future<({bool installed, bool enabled, bool connected, int version})?>
      status() async {
    final map = await _call<Map<Object?, Object?>>('status');
    if (map == null) return null;
    return (
      installed: map['installed'] == true,
      enabled: map['enabled'] == true,
      connected: map['connected'] == true,
      version: (map['version'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<List<String>> addonNotes() async {
    final list = await _call<List<Object?>>('addonNotes');
    return [for (final n in list ?? const <Object?>[]) '$n'];
  }

  static Future<AddonInstall> installAddon() => installAddonFrom(addonUrl);

  static Future<AddonInstall> installAddonFrom(String url) async {
    final updates = AppUpdateService();
    if (!await updates.canRequestInstalls()) {
      await updates.requestInstallPermission();
      return AddonInstall.needsPermission;
    }
    try {
      final head =
          await http.head(Uri.parse(url)).timeout(const Duration(seconds: 15));
      final size = int.tryParse(head.headers['content-length'] ?? '') ?? 0;
      if (head.statusCode != 200 || size <= 0) return AddonInstall.failed;
      final file = await updates.downloadUpdate(url, expectedSizeBytes: size);
      try {
        await updates.installApkSession(file.path);
      } catch (e) {

        debugPrint(
            'RemoteKeys: session install refused ($e), handing the file over');
        await updates.installApk(file.path);
      }
      return AddonInstall.started;
    } catch (_) {
      return AddonInstall.failed;
    }
  }

  static Future<bool> openSettings() async =>
      await _call<bool>('openSettings') ?? false;

  static Future<bool> openAppInfo() async =>
      await _call<bool>('openAppInfo') ?? false;
}

enum AddonInstall { needsPermission, started, failed }

class _Held {
  _Held(this.binding);
  final RemoteBinding? binding;
  bool fired = false;
}
