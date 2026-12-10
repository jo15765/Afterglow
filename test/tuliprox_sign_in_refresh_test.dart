import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/tuliprox.dart';

/// Owner's logs (2026-11-30 / 12-01): "Tuliprox: token refresh failed" at
/// every launch. Tuliprox refreshes only a token that is still valid (12 h
/// on his server then), and the Settings > Tuliprox sign-in was refreshed
/// only when Sources used it: a box left overnight lost it, and Sources fell
/// back to "Source 2". A playlist user's Player API sign-in the server no
/// longer took (new signing secret) stayed remembered for 20 minutes.
void main() {
  final t = Tuliprox.instance;
  final asked = <String>[];
  var capsRefused = 0;

  setUp(() {
    asked.clear();
    capsRefused = 0;
    t.api = TuliproxApi(client: MockClient((req) async {
      asked.add('${req.method} ${req.url.path}');
      if (req.url.path.endsWith('/auth/token')) {
        final body = jsonDecode(req.body) as Map;
        return http.Response(
            jsonEncode({'token': 'tok-${body['username']}-${asked.length}'}),
            200);
      }
      if (req.url.path.endsWith('/auth/refresh')) {
        return http.Response(jsonEncode({'token': 'refreshed'}), 200);
      }
      if (req.url.path.endsWith('/api/v1/me/capabilities')) {
        if (capsRefused > 0) {
          capsRefused--;
          return http.Response('', 401);
        }
        return http.Response(
            jsonEncode({
              'vesper_sync': true,
              'vesper_sync_path': '/admin/api/v1/me/vesper-sync',
            }),
            200);
      }
      return http.Response('', 404);
    }));
    t.noteServer('https://refresh.example.com/player_api.php', '/admin');
  });

  tearDown(() async {
    await t.save(null);
    t.api = TuliproxApi();
  });

  test('back on screen: an hour-old saved sign-in is refreshed', () async {
    await t.save(TuliproxLogin(
        base: 'https://refresh.example.com/admin',
        username: 'admin',
        token: 'old',
        issuedAt: DateTime.now().subtract(const Duration(hours: 2))));
    t.onResumed();
    await pumpEventQueue();
    expect(asked, contains('POST /admin/auth/refresh'));
    expect(t.login.value!.token, 'refreshed');

    asked.clear();
    t.onResumed();
    await pumpEventQueue();
    expect(asked, isEmpty, reason: 'a fresh token is left alone');
  });

  test('a refused player sign-in is forgotten: the next try signs in again',
      () async {
    const login =
        (server: 'https://refresh.example.com', user: 'viewer2', pass: 'p');
    capsRefused = 1;
    expect(await t.syncHomes([login]), isEmpty);
    final first = asked.where((a) => a.endsWith('/auth/token')).length;
    final homes = await t.syncHomes([login]);
    expect(asked.where((a) => a.endsWith('/auth/token')).length, first + 1,
        reason: 'signed in again instead of the refused token');
    expect(homes, hasLength(1));
  });
}
