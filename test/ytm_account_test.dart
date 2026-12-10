// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/services/music/music_home.dart';
import 'package:nox_iptv/services/music/ytm_account.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/music/ytm_link.dart';
import 'package:nox_iptv/services/music/ytm_parser.dart';

/// V-Musik settings > YouTube Music account (owner, 2026-12-05: "Do option
/// one"): the sign-in's own storage, the signed-in requests, the TV <- phone
/// link over the Wi-Fi, and Home from the account.
class _MemoryStore implements SecretStore {
  String? text;

  @override
  Future<String?> read() async => text;

  @override
  Future<void> write(String? value) async => text = value;
}

const _cookies = {
  'SID': 'sid-value',
  'HSID': 'hsid',
  'SAPISID': 'abcDEF123/xyz',
  '__Secure-3PSID': 'p3',
};

YtmSignIn _signIn({bool history = true}) => YtmSignIn(
    cookies: _cookies,
    linked: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    name: 'Nox Q',
    history: history);

Map<String, Object?> _loggedIn(bool on) => {
      'responseContext': {
        'serviceTrackingParams': [
          {
            'service': 'GFEEDBACK',
            'params': [
              {'key': 'logged_in', 'value': on ? '1' : '0'}
            ]
          }
        ]
      }
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('YtmSignIn', () {
    test('SAPISIDHASH as music.youtube.com makes it', () {
      // sha1("1700000000 abcDEF123/xyz https://music.youtube.com")
      expect(_signIn().authorization(DateTime.utc(2023, 11, 14, 22, 13, 20)),
          'SAPISIDHASH 1700000000_7a820926189d9e131105ba87b11f5e06d66ba358');
    });

    test('a finished sign-in needs SAPISID and a SID', () {
      expect(YtmSignIn.signedIn(_cookies), isTrue);
      expect(YtmSignIn.signedIn({'SAPISID': 'x'}), isFalse);
      expect(YtmSignIn.signedIn({'SID': 'x', 'HSID': 'y'}), isFalse);
      expect(
          YtmSignIn.signedIn({'__Secure-3PAPISID': 'x', '__Secure-3PSID': 'y'}),
          isTrue);
    });

    test('cookie header both ways', () {
      expect(YtmSignIn.parseCookieHeader('a=1; b=two=2;  c = 3 ; bad'),
          {'a': '1', 'b': 'two=2', 'c': '3'});
      expect(_signIn().cookieHeader.split('; '),
          contains('SAPISID=abcDEF123/xyz'));
    });

    test('Set-Cookie: commas in dates, deleted cookies left out', () {
      final fresh = YtmSignIn.setCookies(
          'SIDCC=new1; expires=Thu, 01-Jan-2027 00:00:00 GMT; path=/; '
          'domain=.youtube.com, __Secure-3PSIDCC=new3; Path=/; Secure, '
          'GONE=x; Max-Age=0, OLD=y; expires=Thu, 01 Jan 1970 00:00:01 GMT');
      expect(fresh, {'SIDCC': 'new1', '__Secure-3PSIDCC': 'new3'});
      expect(YtmSignIn.setCookies(null), isEmpty);
    });

    test('saved and read back; an unfinished one is dropped', () {
      final back = YtmSignIn.fromJson(
          jsonDecode(jsonEncode(_signIn(history: false).toJson())));
      expect(back?.cookies, _cookies);
      expect(back?.name, 'Nox Q');
      expect(back?.history, isFalse);
      expect(back?.key, _signIn().key);
      expect(
          YtmSignIn.fromJson({
            'c': {'SID': 'x'},
            'l': 1
          }),
          isNull);
    });
  });

  group('YtmAccounts', () {
    test('one sign-in per profile, in its own store', () async {
      final store = _MemoryStore();
      var viewer = 'main';
      final accounts = YtmAccounts(store: store)..viewer = () => viewer;
      await accounts.link(_signIn());
      expect(accounts.active?.name, 'Nox Q');
      viewer = 'kids';
      expect(accounts.current, isNull);
      viewer = 'main';

      // Read back by another instance (the next start).
      final again = YtmAccounts(store: store)..viewer = () => 'main';
      await again.load();
      expect(again.active?.cookies, _cookies);

      await again.markExpired(again.active!);
      expect(again.active, isNull);
      expect(again.current?.expired, isTrue);

      await again.unlink();
      expect(again.current, isNull);
      expect(store.text, isNull);
    });

    test('renewed cookies are kept, quietly', () async {
      final store = _MemoryStore();
      final accounts = YtmAccounts(store: store)..viewer = () => 'main';
      await accounts.link(_signIn());
      var told = 0;
      accounts.addListener(() => told++);
      accounts.renewed(_signIn(), {'SIDCC': 'fresh'});
      expect(accounts.active?.cookies['SIDCC'], 'fresh');
      expect(told, 0);
      await accounts.debugFlush();
      expect(store.text, contains('fresh'));
      await accounts.forgetViewer('main');
      expect(accounts.current, isNull);
    });
  });

  group('YtmClient signed in', () {
    test('cookies + SAPISIDHASH, no anonymous visitor', () async {
      final asked = <http.Request>[];
      final client = MockClient((req) async {
        asked.add(req);
        return http.Response(
            jsonEncode({
              ..._loggedIn(true),
              'responseContext': {
                ...(_loggedIn(true)['responseContext'] as Map),
                'visitorData': 'anon-visitor',
              },
            }),
            200,
            headers: {'set-cookie': 'SIDCC=renewed; path=/'});
      });
      final renewed = <String, String>{};
      final ytm = YtmClient(
          client: client,
          country: () => 'CA',
          signIn: _signIn,
          renewed: (_, fresh) => renewed.addAll(fresh),
          expired: (_) => fail('not expired'),
          now: () => DateTime.utc(2023, 11, 14, 22, 13, 20));
      await ytm.home();
      await ytm.home();
      for (final req in asked) {
        expect(req.headers['cookie'], contains('SAPISID=abcDEF123/xyz'));
        expect(req.headers['authorization'],
            'SAPISIDHASH 1700000000_7a820926189d9e131105ba87b11f5e06d66ba358');
        expect(req.headers['x-goog-visitor-id'], isNull);
        final body = jsonDecode(req.body) as Map;
        expect(
            (body['context'] as Map)['client'], isNot(contains('visitorData')));
      }
      expect(renewed, {'SIDCC': 'renewed'});
    });

    test('Google answers signed out: the sign-in is marked, the page shown',
        () async {
      final ytm = YtmClient(
          client: MockClient(
              (_) async => http.Response(jsonEncode(_loggedIn(false)), 200)),
          country: () => 'US',
          signIn: _signIn,
          renewed: (_, __) {},
          expired: (s) => expect(s.name, 'Nox Q'));
      expect(await ytm.home(), isEmpty);
      await expectLater(ytm.library('FEmusic_liked_playlists'),
          throwsA(isA<MusicUnavailable>()));
    });

    test('HTTP 401: marked, then asked again signed out', () async {
      final asked = <bool>[];
      var expired = 0;
      final ytm = YtmClient(
          client: MockClient((req) async {
            final signed = req.headers.containsKey('authorization');
            asked.add(signed);
            return signed ? http.Response('{}', 401) : http.Response('{}', 200);
          }),
          country: () => 'US',
          signIn: _signIn,
          renewed: (_, __) {},
          expired: (_) => expired++);
      await ytm.moods();
      expect(asked, [true, false]);
      expect(expired, 1);
    });

    test('account-only calls need a sign-in', () async {
      final ytm = YtmClient(
          client: MockClient((_) async => fail('no request')),
          country: () => 'US',
          signIn: () => null);
      await expectLater(
          ytm.rate('abc', like: true), throwsA(isA<MusicUnavailable>()));
      await ytm.addToHistory('abc'); // signed out: nothing sent
    });

    test('history: the player answer\'s playback ping, signed in', () async {
      final asked = <Uri>[];
      final ytm = YtmClient(
          client: MockClient((req) async {
            asked.add(req.url);
            if (req.url.path.endsWith('/player')) {
              return http.Response(
                  jsonEncode({
                    ..._loggedIn(true),
                    'playbackTracking': {
                      'videostatsPlaybackUrl': {
                        'baseUrl':
                            'https://s.youtube.com/api/stats/playback?docid=abc&ns=yt'
                      }
                    }
                  }),
                  200);
            }
            expect(req.headers['cookie'], contains('SID=sid-value'));
            return http.Response('', 204);
          }),
          country: () => 'US',
          signIn: _signIn,
          renewed: (_, __) {},
          expired: (_) {});
      await ytm.addToHistory('abc');
      expect(asked, hasLength(2));
      final ping = asked.last;
      expect(ping.host, 'music.youtube.com');
      expect(ping.queryParameters['docid'], 'abc');
      expect(ping.queryParameters['ver'], '2');
      expect(ping.queryParameters['c'], 'WEB_REMIX');
      expect(ping.queryParameters['cpn'], hasLength(16));

      // History off: nothing.
      asked.clear();
      final quiet = YtmClient(
          client: MockClient((req) async => fail('no request')),
          country: () => 'US',
          signIn: () => _signIn(history: false));
      await quiet.addToHistory('abc');
    });
  });

  group('parsers', () {
    test('account menu', () {
      final json = {
        'actions': [
          {
            'openPopupAction': {
              'popup': {
                'multiPageMenuRenderer': {
                  'header': {
                    'activeAccountHeaderRenderer': {
                      'accountName': {
                        'runs': [
                          {'text': 'Nox Q'}
                        ]
                      },
                      'channelHandle': {
                        'runs': [
                          {'text': '@noxq'}
                        ]
                      },
                      'accountPhoto': {
                        'thumbnails': [
                          {'url': 'https://yt3.ggpht.com/a=s88', 'width': 88}
                        ]
                      },
                    }
                  }
                }
              }
            }
          }
        ]
      };
      final info = parseAccountMenu(json);
      expect(info?.name, 'Nox Q');
      expect(info?.handle, '@noxq');
      expect(info?.photo, startsWith('https://yt3.ggpht.com/'));
      expect(parseAccountMenu(const {'actions': []}), isNull);
      expect(loggedInOf(_loggedIn(true)), isTrue);
      expect(loggedInOf(_loggedIn(false)), isFalse);
      expect(loggedInOf(const {}), isNull);
    });

    test('library grid: playlists, no "New playlist" button', () {
      Map<String, Object?> card(String title, String id, String type) => {
            'musicTwoRowItemRenderer': {
              'title': {
                'runs': [
                  {'text': title}
                ]
              },
              'navigationEndpoint': {
                'browseEndpoint': {
                  'browseId': id,
                  'browseEndpointContextSupportedConfigs': {
                    'browseEndpointContextMusicConfig': {'pageType': type}
                  }
                }
              }
            }
          };
      final json = {
        'contents': {
          'sectionListRenderer': {
            'contents': [
              {
                'gridRenderer': {
                  'items': [
                    {
                      'musicTwoRowItemRenderer': {
                        'title': {
                          'runs': [
                            {'text': 'New playlist'}
                          ]
                        },
                        'navigationEndpoint': {
                          'createPlaylistServiceEndpoint': {}
                        }
                      }
                    },
                    card('Liked Music', 'VLLM', 'MUSIC_PAGE_TYPE_PLAYLIST'),
                    card('Road trip', 'VLPLabc', 'MUSIC_PAGE_TYPE_PLAYLIST'),
                    card('Road trip', 'VLPLabc', 'MUSIC_PAGE_TYPE_PLAYLIST'),
                  ],
                  'continuations': [
                    {
                      'nextContinuationData': {'continuation': 'more-please'}
                    }
                  ]
                }
              }
            ]
          }
        }
      };
      final page = parseLibrary(json);
      expect([for (final c in page.items.cast<dynamic>()) c.id],
          ['VLLM', 'VLPLabc']);
      expect(page.continuation, 'more-please');
    });
  });

  group('Use your phone', () {
    test('a link names only a home-network TV', () {
      final key = base64Url.encode(List.filled(32, 7)).replaceAll('=', '');
      final good = YtmLinkCode.parse(
          'vespertv-alpha://ytm?h=192.168.1.20:8934&t=abcdefghijklmnopqrstuvwx&k=$key&n=Homatics');
      expect(good?.host, '192.168.1.20:8934');
      expect(good?.tvName, 'Homatics');
      expect(good?.endpoint.toString(),
          'http://192.168.1.20:8934/y/abcdefghijklmnopqrstuvwx/in');
      for (final host in [
        '8.8.8.8:80',
        'evil.example:80',
        '127.0.0.1:8934',
        '172.32.0.1:80',
        '192.168.1.300:80',
      ]) {
        expect(
            YtmLinkCode.parse(
                'vespertv://ytm?h=$host&t=abcdefghijklmnopqrstuvwx&k=$key'),
            isNull,
            reason: host);
      }
      expect(YtmLinkCode.parse('vespertv://ytm?h=10.0.0.5:1&t=short&k=$key'),
          isNull);
      expect(
          YtmLinkCode.parse(
              'vespertv://ytm?h=10.0.0.5:1&t=abcdefghijklmnopqrstuvwx&k=AAAA'),
          isNull);
      expect(
          YtmLinkCode.parse('https://evil.example/ytm?h=10.0.0.5:1'), isNull);
    });

    test('sealed for one TV: another key or path opens nothing', () async {
      final code = YtmLinkCode(
          host: '10.0.0.5:8934',
          token: 'abcdefghijklmnopqrstuvwx',
          key: List.generate(32, (i) => i),
          tvName: 'TV');
      final box = await sealSignIn(code, _cookies);
      expect(await openSignIn(code.key, code.token, box), _cookies);
      expect(await openSignIn(List.filled(32, 1), code.token, box), isNull);
      expect(await openSignIn(code.key, 'another-token-abcdefgh', box), isNull);
      expect(await openSignIn(code.key, code.token, 'not-a-box'), isNull);
    });

    test('the TV serves its page and keeps the phone\'s sign-in', () async {
      HttpOverrides.global = null; // the test binding fakes HTTP otherwise
      final kept = <Map<String, String>>[];
      final server = YtmLinkServer(
        viewerId: 'main',
        tvName: 'Homatics',
        lanAddress: () async => InternetAddress('192.168.1.20'),
        link: (cookies) async {
          kept.add(cookies);
          return _signIn();
        },
      );
      final url = await server.start();
      addTearDown(server.stop);
      expect(url, startsWith('http://192.168.1.20:'));
      final qr = Uri.parse(url!);
      final local = 'http://127.0.0.1:${qr.port}${qr.path}';

      final page = await http.get(Uri.parse(local));
      expect(page.statusCode, 200);
      expect(page.body, contains('intent://ytm?'));
      expect(page.body, contains('Homatics'));

      final code = YtmLinkCode(
          host: '127.0.0.1:${qr.port}',
          token: server.debugToken,
          key: base64Url.decode(base64Url.normalize(qr.fragment)),
          tvName: 'Homatics');

      // Sealed with another key: refused, nothing kept.
      final wrong = YtmLinkCode(
          host: code.host,
          token: code.token,
          key: List.filled(32, 9),
          tvName: 'Homatics');
      await expectLater(
          sendSignInToTv(wrong, _cookies), throwsA(isA<YtmLinkRefused>()));
      expect(kept, isEmpty);

      expect(await sendSignInToTv(code, _cookies), 'Nox Q');
      expect(kept.single, _cookies);
      expect((await server.result)?.name, 'Nox Q');
    });
  });

  group('Home', () {
    test('signed in: the account\'s own Home, no rows made here', () async {
      final home =
          File('test/fixtures/music/FEmusic_home.json').readAsStringSync();
      final ytm = YtmClient(
          client: MockClient(
              (_) async => http.Response.bytes(utf8.encode(home), 200)),
          country: () => 'US',
          signIn: _signIn,
          renewed: (_, __) {},
          expired: (_) {});
      final data =
          await MusicHome(ytm: ytm, library: () => null, account: _signIn)
              .load();
      expect(data.signedIn, isTrue);
      expect(data.youtube, isNotEmpty);
      expect(data.quickPicks, isEmpty);

      final signedOut = await MusicHome(
          ytm: YtmClient(
              client: MockClient(
                  (_) async => http.Response.bytes(utf8.encode(home), 200)),
              country: () => 'US',
              signIn: () => null),
          library: () => null,
          account: () => null).load();
      expect(signedOut.signedIn, isFalse);
      expect(signedOut.youtube, isNotEmpty);
    });
  });
}
