import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../utils/desktop_platform.dart';

class VoiceEvent {
  const VoiceEvent(this.type, {this.text = '', this.level = 0, this.code});

  final String type;
  final String text;
  final double level;

  final String? code;
}

class VoiceInput {
  VoiceInput._();
  static final instance = VoiceInput._();

  static const _channel = MethodChannel('vespertv/voice');
  static const _events = EventChannel('vespertv/voice/events');

  Stream<VoiceEvent>? _stream;
  bool? _available;

  bool Function() speakReplies = () => false;

  VoidCallback? onAssist;

  static bool get _native =>
      Platform.isAndroid || (Platform.isIOS && !isAppleTv);

  static bool get _speaks => _native || isAppleTv;

  bool _handlerSet = false;
  void _ensureHandler() {
    if (_handlerSet || !(Platform.isAndroid || isAppleTv)) return;
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'assist' && await takeAssist()) onAssist?.call();

      if (call.method == 'speech') debugPrint('Speech: ${call.arguments}');
      return null;
    });
  }

  Future<bool> takeAssist() async {
    if (!Platform.isAndroid) return false;
    _ensureHandler();
    try {
      return await _channel.invokeMethod<bool>('takeAssist') ?? false;
    } catch (_) {
      return false;
    }
  }

  void start() => _ensureHandler();

  Future<bool> get available async {
    if (!_native) return false;
    if (_available != null) return _available!;
    try {
      _available = await _channel.invokeMethod<bool>('available') ?? false;
    } catch (_) {
      _available = false;
    }
    return _available!;
  }

  Future<bool> ensurePermission() async {
    if (!_native) return false;
    try {
      if (await _channel.invokeMethod<bool>('hasPermission') ?? false) {
        return true;
      }
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static String get language => switch (L10n.code) {
        'fr' => 'fr-CA',
        'es' => 'es-ES',
        'it' => 'it-IT',
        'de' => 'de-DE',
        'el' => 'el-GR',
        'pl' => 'pl-PL',
        'pt' => 'pt-PT',
        _ => 'en-US',
      };

  Stream<VoiceEvent> listen() {
    final controller = StreamController<VoiceEvent>();
    StreamSubscription<dynamic>? sub;
    controller.onListen = () {
      _stream ??= _events.receiveBroadcastStream().map((raw) {
        final m = raw is Map ? raw : const {};
        return VoiceEvent('${m['type'] ?? ''}',
            text: '${m['text'] ?? ''}',
            level: (m['value'] as num?)?.toDouble() ?? 0,
            code: m['code'] as String?);
      }).asBroadcastStream();
      sub = _stream!.listen((e) {
        if (controller.isClosed) return;
        controller.add(e);
        if (e.type == 'end') {
          sub?.cancel();
          controller.close();
        }
      });
      _channel.invokeMethod<void>('start', {'lang': language}).catchError((_) {
        if (!controller.isClosed) {
          controller.add(const VoiceEvent('error', code: 'unavailable'));
          controller.add(const VoiceEvent('end'));
          controller.close();
        }
      });
    };
    controller.onCancel = () {
      sub?.cancel();
      unawaited(cancel());
    };
    return controller.stream;
  }

  Future<void> stop() async {
    if (!_native) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }

  Future<void> cancel() async {
    if (!_native) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  Future<void> speak(String text) async {
    if (!_speaks) {
      debugPrint('Speech: not read aloud (no text-to-speech on this device)');
      return;
    }
    if (text.trim().isEmpty) return;
    _ensureHandler();
    debugPrint('Speech: speak lang=$language chars=${text.length}');
    try {
      final answer = await _channel
          .invokeMethod<Object?>('speak', {'text': text, 'lang': language});
      if (answer != null) debugPrint('Speech: $answer');
    } catch (e) {
      debugPrint('Speech: speak failed: $e');
    }
  }

  Future<void> speakIfWanted(String text) async {
    if (speakReplies()) {
      await speak(text);
    } else {
      debugPrint('Speech: not read aloud (Read replies aloud is off)');
    }
  }

  Future<void> stopSpeaking() async {
    if (!_speaks) return;
    debugPrint('Speech: stopSpeaking');
    try {
      final answer = await _channel.invokeMethod<Object?>('stopSpeaking');
      if (answer != null) debugPrint('Speech: $answer');
    } catch (e) {
      debugPrint('Speech: stopSpeaking failed: $e');
    }
  }
}
