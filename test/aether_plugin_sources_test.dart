import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// third_party/vesper_aether: the plugin's Swift is the same file for iOS
/// and tvOS, and the selectors it calls are the ones the engine bridge has
/// (they only meet at run time, through the Objective-C runtime).
void main() {
  const plugin = 'third_party/vesper_aether/ios/Classes/VesperAetherPlugin.swift';
  const tvPlugin = 'third_party/vesper_aether/tvos/Classes/VesperAetherPlugin.swift';
  const bridge =
      'third_party/vesper_aether/engine/Sources/VesperAetherEngine/VesperAetherBridge.swift';

  String read(String path) =>
      File(path).readAsStringSync().replaceAll('\r\n', '\n');

  test('one plugin source for iOS and tvOS', () {
    expect(read(tvPlugin), read(plugin));
  });

  test("the plugin's protocol selectors are the bridge's", () {
    Set<String> selectors(String text) => {
          for (final m in RegExp(r'@objc\(([A-Za-z:]+)\)').allMatches(text))
            if (m[1] != 'VesperAetherBridge') m[1]!,
        };
    final calls = selectors(read(plugin));
    expect(calls, {
      'versionString',
      'setLogSink:',
      'create:events:',
      'call:method:args:reply:',
      'dispose:',
    });
    expect(selectors(read(bridge)), containsAll(calls));
    expect(read(bridge), contains('@objc(VesperAetherBridge)'));
    expect(read(plugin), contains('NSClassFromString("VesperAetherBridge")'));
  });

  test('every method the Dart player calls is handled', () {
    final dart = read('lib/services/aether/aether_player.dart');
    final swift = read(bridge) + read(plugin);
    final called = {
      for (final m in RegExp(r"_call\('([a-zA-Z]+)'").allMatches(dart)) m[1]!,
      for (final m in RegExp(r"invoke\('([a-zA-Z]+)'").allMatches(dart)) m[1]!,
    };
    expect(called, containsAll(['open', 'play', 'seek', 'dispose', 'frame']));
    for (final method in called) {
      expect(swift, contains('case "$method"'), reason: method);
    }
  });

  test('the engine is pinned to one version', () {
    expect(read('third_party/vesper_aether/engine/Package.swift'),
        contains('exact: "7.78.0"'));
  });
}
