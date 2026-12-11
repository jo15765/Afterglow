import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player_android/video_player_android.dart'
    show AndroidVideoPlayer;

import '../services/playlist_user_agent.dart';

class NativeVideoSurface {
  NativeVideoSurface._();

  static bool active = false;

  static const _channel = MethodChannel('vespertv/native_surface');

  static Future<void> configure() async {
    await _channel.invokeMethod<void>('configure', {'enabled': active});
  }

  static Future<void> prepareNewPlayer() =>
      _channel.invokeMethod<void>('prepareNewPlayer');

  static Future<Map<String, Object?>?> replaceLive(int playerId, String url,
          {required bool hls, Map<String, String> headers = const {}}) =>
      _channel.invokeMapMethod<String, Object?>('replaceLive', {
        'playerId': playerId,
        'url': url,
        'hls': hls,
        'userAgent': PlaylistUserAgent.agentIn(headers) ??
            AndroidVideoPlayer.defaultUserAgent,
        'headers': headers,
      });

  static final _holes = <_NativeVideoHoleState>[];
  static bool _hooked = false;
  static int? _attached;
  static Rect? _sentRect;
  static bool _shown = false;
  static Timer? _diagTimer;
  static int _switchHolds = 0;

  static ModalRoute<dynamic>? get gliding => _gliding;
  static set gliding(ModalRoute<dynamic>? route) {
    if (identical(route, _gliding)) return;
    _gliding = route;
    SchedulerBinding.instance.scheduleFrame();
  }

  static ModalRoute<dynamic>? _gliding;

  static Rect? holeRect({int? playerId, ModalRoute<dynamic>? skip}) {
    for (final hole in _holes.reversed) {
      if (skip != null ? hole._route == skip : !hole.visible) continue;
      if (playerId != null && hole.widget.playerId != playerId) continue;
      final box = hole.renderBox;
      if (box == null || !box.attached || !box.hasSize) continue;
      return _globalRect(box);
    }
    return null;
  }

  static Rect _globalRect(RenderBox box) => MatrixUtils.transformRect(
      box.getTransformTo(null), Offset.zero & box.size);

  static VoidCallback retainForPlayerSwitch() {
    _switchHolds++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _switchHolds--;
      SchedulerBinding.instance.scheduleFrame();
    };
  }

  static void _register(_NativeVideoHoleState hole) {
    _holes.add(hole);
    if (!_hooked) {
      _hooked = true;

      SchedulerBinding.instance.addPersistentFrameCallback(_afterFrame);
    }
    SchedulerBinding.instance.scheduleFrame();
  }

  static void _unregister(_NativeVideoHoleState hole) {
    _holes.remove(hole);
    if (_holes.isEmpty) {
      _diagTimer?.cancel();
      _diagTimer = null;
    }
    SchedulerBinding.instance.scheduleFrame();
  }

  static void _afterFrame(Duration _) {
    _NativeVideoHoleState? top;
    final glide = gliding;
    if (glide != null) {
      for (final hole in _holes.reversed) {
        if (hole.visible && hole._route == glide) {
          top = hole;
          break;
        }
      }
    }

    if (top == null) {
      for (final hole in _holes.reversed) {
        if (hole.visible) {
          top = hole;
          break;
        }
      }
    }
    final box = top?.renderBox;
    if (top == null || box == null || !box.attached || !box.hasSize) {

      if (_shown &&
          (_switchHolds > 0 || _holes.any((hole) => hole.coveredByRoute))) {
        return;
      }
      if (_shown) {
        _shown = false;
        _sentRect = null;
        _invoke('hide');
      }
      return;
    }
    final id = top.widget.playerId;
    if (id != _attached) {
      _attached = id;
      debugPrint('NativeSurface: attach player $id');
      _invoke('attach', {'playerId': id});
      _diagTimer?.cancel();
      _diagTimer = Timer(const Duration(seconds: 5), logDiagnostics);
    }
    final dpr = top.devicePixelRatio;

    final at = glide != null && top._route == glide
        ? _globalRect(box)
        : box.localToGlobal(Offset.zero) & box.size;
    final rect = Rect.fromLTWH(
      (at.left * dpr).roundToDouble(),
      (at.top * dpr).roundToDouble(),
      (at.width * dpr).roundToDouble(),
      (at.height * dpr).roundToDouble(),
    );

    if (glide != null && top._route == glide) {
      _glideRects.add(rect);
      if (_glideRects.length <= 2 && _shown) return;
      final behind = _glideRects.removeAt(0);
      if (behind == _sentRect) return;
      _send(behind);
      return;
    }
    _glideRects.clear();
    if (rect == _sentRect && _shown) return;

    if ((_sentRect?.size != rect.size && glide == null) || !_shown) {
      debugPrint('NativeSurface: hole ${rect.width.toInt()}x'
          '${rect.height.toInt()} at ${rect.left.toInt()},${rect.top.toInt()}'
          ' (dpr $dpr)');
    }
    _send(rect);
  }

  static final List<Rect> _glideRects = [];

  static void _send(Rect rect) {
    _sentRect = rect;
    _shown = true;
    _invoke('setRect', {
      'left': rect.left.toInt(),
      'top': rect.top.toInt(),
      'width': rect.width.toInt(),
      'height': rect.height.toInt(),
    });
  }

  static void _invoke(String method, [Map<String, Object?>? args]) {
    unawaited(_channel.invokeMethod<Object?>(method, args).catchError((e) {
      debugPrint('NativeSurface: $method failed: $e');
      return null;
    }));
  }

  static Future<String> statusLine() async {
    if (!active) return 'off';
    try {
      final s = await _channel.invokeMapMethod<String, Object?>('status');
      if (s == null) return 'unknown';
      final transparent = s['windowTransparent'] == true;
      final attached = s['attached'];
      final line =
          'on · window ${transparent ? 'transparent' : 'NOT transparent'}'
          ' · video ${s['surfaceAdded'] == true && attached != -1 ? 'on native surface (${s['surface']})' : 'not playing on it yet'}';
      debugPrint('NativeSurface: status $line');
      return line;
    } catch (e) {
      return 'error: $e';
    }
  }

  static Future<void> logDiagnostics() async {
    try {
      final d = await _channel.invokeMapMethod<String, Object?>('diagnostics');
      if (d == null) return;
      for (final e in d.entries) {
        debugPrint('NativeSurface: ${e.key} = ${e.value}');
      }
    } catch (e) {
      debugPrint('NativeSurface: diagnostics failed: $e');
    }
  }
}

class NativeVideoHole extends StatefulWidget {
  const NativeVideoHole({super.key, required this.playerId});

  final int playerId;

  @override
  State<NativeVideoHole> createState() => _NativeVideoHoleState();
}

class _NativeVideoHoleState extends State<NativeVideoHole> {
  final _key = GlobalKey();
  bool _tickerOn = true;
  ModalRoute<dynamic>? _route;
  double devicePixelRatio = 1;

  RenderBox? get renderBox =>
      _key.currentContext?.findRenderObject() as RenderBox?;

  bool get visible => mounted && _tickerOn;

  bool get coveredByRoute {
    final route = _route;
    if (!mounted || route == null || !route.isActive) return false;
    return !route.isCurrent ||
        (route.secondaryAnimation?.value ?? 0) > 0 ||
        (route.secondaryAnimation?.isAnimating ?? false);
  }

  @override
  void initState() {
    super.initState();
    NativeVideoSurface._register(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    _tickerOn = TickerMode.valuesOf(context).enabled;
    _route = ModalRoute.of(context);
    devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    NativeVideoSurface._unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: _Hole(key: _key));
}

class _Hole extends LeafRenderObjectWidget {
  const _Hole({super.key});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHole();
}

class _RenderHole extends RenderBox {
  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    context.canvas
        .drawRect(offset & size, Paint()..blendMode = BlendMode.clear);
  }
}

class NativeMultiviewTiles {
  NativeMultiviewTiles._();

  static const _channel = MethodChannel('vespertv/multiview_tiles');

  static bool get enabled => NativeVideoSurface.active;

  static Future<void> nextIsTile({bool overlay = false}) =>
      _channel.invokeMethod<void>('nextIsTile', {'overlay': overlay});

  static Future<void> logNotes() async {
    try {
      final notes = await _channel.invokeListMethod<String>('notes');
      for (final note in notes ?? const <String>[]) {
        debugPrint('MultiviewTiles: $note');
      }
    } catch (_) {

    }
  }

  static Future<bool> adopt(int playerId) async {
    final ok = await _channel.invokeMethod<bool>(
            'adopt', {'playerId': playerId}).catchError((Object e) {
          debugPrint('Multiview: adopt failed: $e');
          return false;
        }) ??
        false;

    if (ok && NativeVideoSurface._attached == playerId) {
      NativeVideoSurface._attached = null;
    }
    return ok;
  }

  static Future<void> release(int playerId) =>
      _channel.invokeMethod<void>('release', {'playerId': playerId}).catchError(
          (Object e) => debugPrint('Multiview: release failed: $e'));

  static final _holes = <_NativeTileHoleState>[];
  static bool _hooked = false;
  static String? _sent;

  static void _register(_NativeTileHoleState hole) {
    _holes.add(hole);
    if (!_hooked) {
      _hooked = true;
      SchedulerBinding.instance.addPersistentFrameCallback(_afterFrame);
    }
    SchedulerBinding.instance.scheduleFrame();
  }

  static void _unregister(_NativeTileHoleState hole) {
    _holes.remove(hole);
    SchedulerBinding.instance.scheduleFrame();
  }

  static void _afterFrame(Duration _) {
    if (_holes.isEmpty && (_sent == null || _sent == '')) return;
    final tiles = <int, Map<String, int>>{};

    for (final hole in _holes) {
      if (!hole.visible) continue;
      final box = hole.renderBox;
      if (box == null || !box.attached || !box.hasSize) continue;
      final dpr = hole.devicePixelRatio;
      final origin = box.localToGlobal(Offset.zero);
      tiles[hole.widget.playerId] = {
        'playerId': hole.widget.playerId,
        'left': (origin.dx * dpr).round(),
        'top': (origin.dy * dpr).round(),
        'width': (box.size.width * dpr).round(),
        'height': (box.size.height * dpr).round(),
        'overlay': hole.widget.overlay ? 1 : 0,
      };
    }
    final list = tiles.values.toList();
    final key = list
        .map((t) => '${t['playerId']}:${t['left']},${t['top']},'
            '${t['width']}x${t['height']}${t['overlay'] == 1 ? '^' : ''}')
        .join(';');
    if (key == _sent) return;
    _sent = key;
    unawaited(_channel
        .invokeMethod<void>('setTiles', {'tiles': list})
        .then((_) => logNotes())
        .catchError((Object e) {
          debugPrint('Multiview: native tiles failed: $e');
        }));
  }
}

class NativeTileHole extends StatefulWidget {
  const NativeTileHole(
      {super.key, required this.playerId, this.overlay = false});

  final int playerId;

  final bool overlay;

  @override
  State<NativeTileHole> createState() => _NativeTileHoleState();
}

class _NativeTileHoleState extends State<NativeTileHole> {
  final _key = GlobalKey();
  bool _tickerOn = true;
  double devicePixelRatio = 1;

  RenderBox? get renderBox =>
      _key.currentContext?.findRenderObject() as RenderBox?;

  bool get visible => mounted && _tickerOn;

  @override
  void initState() {
    super.initState();
    NativeMultiviewTiles._register(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerOn = TickerMode.valuesOf(context).enabled;
    devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    NativeMultiviewTiles._unregister(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: _Hole(key: _key));
}
