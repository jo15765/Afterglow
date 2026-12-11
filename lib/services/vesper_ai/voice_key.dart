import 'package:flutter/services.dart';

class VoiceKey {
  VoiceKey._();

  static const voiceAssistKeyId = 0x11000000e7;

  static bool Function(KeyDownEvent event)? learning;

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

  static bool isVoice(KeyEvent event, {int? learned}) {
    final id = event.logicalKey.keyId;
    return event.logicalKey == LogicalKeyboardKey.browserSearch ||
        event.logicalKey == LogicalKeyboardKey.launchAssistant ||
        id == voiceAssistKeyId ||
        (learned != null && id == learned);
  }

  static String describe(int keyId) {
    final key = LogicalKeyboardKey.findKeyByKeyId(keyId);
    final label = key?.debugName ?? key?.keyLabel;
    if (label != null && label.isNotEmpty) return label;
    if (keyId >> 32 == 0x11) return 'Android key ${keyId & 0xffffffff}';
    return 'Key 0x${keyId.toRadixString(16)}';
  }
}
