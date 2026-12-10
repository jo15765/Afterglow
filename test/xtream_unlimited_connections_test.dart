import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/xtream_api_service.dart';

/// Owner, 2026-11-29: an Xtream account's `max_connections` "0" can be
/// counted as unlimited (the read-ahead's extra connections, LOG-88RB32).
void main() {
  Future<XtreamApiService> login(Object? maxConnections) async {
    final api = XtreamApiService(
        server: 'http://host:80',
        username: 'u',
        password: 'p',
        playlistId: 'pl');
    await http.runWithClient(
        api.authenticate,
        () => MockClient((_) async => http.Response(
            jsonEncode({
              'user_info': {
                'auth': 1,
                'status': 'Active',
                if (maxConnections != null) 'max_connections': maxConnections,
              },
            }),
            200)));
    return api;
  }

  test('"0" = unlimited, a number = that limit, nothing = unknown', () async {
    final zero = await login('0');
    expect(zero.maxConnections, isNull);
    expect(zero.unlimitedConnections, isTrue);

    final two = await login(2);
    expect(two.maxConnections, 2);
    expect(two.unlimitedConnections, isFalse);

    final none = await login(null);
    expect(none.maxConnections, isNull);
    expect(none.unlimitedConnections, isFalse);
  });

  test('the playlist keeps it (saved, copied, old saves = not unlimited)', () {
    final p = PlaylistProfile(
      id: 'pl',
      name: 'P',
      mode: 'xtream',
      sortOrder: 0,
      createdAt: DateTime(2026, 11, 29),
      unlimitedConnections: true,
    );
    final back = PlaylistProfile.fromJson(p.toJson());
    expect(back.unlimitedConnections, isTrue);
    expect(back.copyWith(name: 'Q').unlimitedConnections, isTrue);
    final old = Map<String, dynamic>.from(p.toJson())
      ..remove('unlimitedConnections');
    expect(PlaylistProfile.fromJson(old).unlimitedConnections, isFalse);
  });
}
