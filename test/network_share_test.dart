// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/network_files.dart';
import 'package:nox_iptv/services/network_share.dart';
import 'package:nox_iptv/services/smb/smb2_client.dart';

/// Live part: VESPER_SMB_TEST=host:port (see smb2_client_test.dart).
final _live = Platform.environment['VESPER_SMB_TEST'];

void main() {
  test('smb:// places', () {
    final p = SmbPlace.parse('smb://10.0.0.5/Media/VesperTV/a b/c.mkv')!;
    expect((p.host, p.port, p.share, p.path),
        ('10.0.0.5', 445, 'Media', r'VesperTV\a b\c.mkv'));
    final q = SmbPlace.parse('smb://nas:4445/Share')!;
    expect((q.host, q.port, q.share, q.path), ('nas', 4445, 'Share', ''));
    expect(SmbPlace.parse('smb://host'), isNull);
    expect(SmbPlace.parse('http://x/y/z'), isNull);
    expect(
        NetworkShare.baseOf(
            {'host': 'h', 'share': 'Media', 'folder': 'VesperTV'}),
        'smb://h/Media/VesperTV');
  });

  test('byte ranges', () {
    expect(NetworkShare.parseRange(null, 100), (0, 100));
    expect(NetworkShare.parseRange('bytes=0-', 100), (0, 100));
    expect(NetworkShare.parseRange('bytes=10-19', 100), (10, 20));
    expect(NetworkShare.parseRange('bytes=90-500', 100), (90, 100));
    expect(NetworkShare.parseRange('bytes=-10', 100), (90, 100));
    expect(NetworkShare.parseRange('bytes=100-', 100), isNull);
    expect(NetworkShare.parseRange('bytes=5-2', 100), isNull);
    expect(NetworkShare.parseRange('bytes=0-1, 5-6', 100), (0, 2));
    expect(NetworkShare.mimeOf('x/a.TS'), 'video/mp2t');
    expect(NetworkShare.mimeOf('x/a.mkv'), 'video/x-matroska');
  });

  test('reasons the user reads', () {
    expect(
        NetworkShare.describe(
            SmbException('sign-in', status: SmbException.logonFailure)),
        'Wrong user name or password, or no access to this folder');
    expect(
        NetworkShare.describe(
            SmbException('tree connect', status: SmbException.badNetworkName)),
        'No shared folder with that name');
    expect(NetworkShare.describe(SmbException('open', status: 0xC0000034)),
        NetworkShare.folderMissing);
    expect(NetworkShare.describe(SmbException('negotiate', status: 0)),
        NetworkShare.needsSmb3);
    expect(
        NetworkShare.describe(SmbException('read', status: 0, timedOut: true)),
        "The computer didn't answer");
    expect(NetworkShare.describe(const SocketException('Connection refused')),
        "Can't reach the computer (is it on, and sharing turned on?)");
    expect(
        NetworkShare.describe(
            const SocketException('Failed host lookup: nas.local')),
        'Address not found');
  });

  group('live Samba', () {
    late NetworkShare share;
    late Map<String, String> config;

    setUp(() async {
      share = NetworkShare();
      config = {
        'host': _live!,
        'share': 'Media',
        'folder': 'VesperTV',
        'user': 'vesper',
        'password': 'test1234',
      };
      await share.invoke('networkFolder', {'config': jsonEncode(config)});
    });

    test('test, list with details, play with seeks', () async {
      final t = await share
          .invoke('testNetworkFolder', {'config': jsonEncode(config)}) as Map;
      expect(t['ok'], isTrue);
      expect(t['free'], isA<int>());

      final r = await share.invoke('networkList', {}) as Map;
      expect(r['error'], isNull);
      final files = [
        for (final m in jsonDecode(r['files'] as String) as List)
          NetworkFile.fromJson(m as Map)!
      ];
      final names = files.map((f) => f.name).toSet();
      expect(names, {
        '2026-11-29_Occupation_Double_homlpt8t1z.ts',
        'Episode 1.mkv',
        'Été à Montréal.mp4',
      });
      final ts = files.firstWhere((f) => f.name.endsWith('.ts'));
      expect(ts.title, 'Occupation Double');
      expect(ts.group, 'Noovo');
      expect(ts.ready, isTrue);
      expect(ts.path,
          'smb://$_live/Media/VesperTV/2026-11-29_Occupation_Double_homlpt8t1z.ts');
      final ep = files.firstWhere((f) => f.name == 'Episode 1.mkv');
      expect(
          ep.path, 'smb://$_live/Media/VesperTV/Shows/Season1/Episode 1.mkv');

      final url = await share.invoke('playUrl', {'path': ts.path}) as String;
      expect(url, startsWith('http://127.0.0.1:'));
      expect(url, endsWith('.ts'));
      final http = HttpClient();
      try {
        int at(int i) => (i * 7 + 3) % 251;
        // The whole file, as a player's first open reads it.
        var req = await http.getUrl(Uri.parse(url));
        var res = await req.close();
        expect(res.statusCode, 200);
        expect(res.contentLength, 3 * 1024 * 1024 + 123);
        expect(res.headers.value('accept-ranges'), 'bytes');
        var body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
        expect(body.length, 3 * 1024 * 1024 + 123);
        for (var i = 0; i < body.length; i += 9973) {
          expect(body[i], at(i), reason: 'byte $i');
        }
        expect(body.last, at(body.length - 1));
        // A seek: a range from the middle.
        req = await http.getUrl(Uri.parse(url));
        req.headers.set('Range', 'bytes=2500000-2500099');
        res = await req.close();
        expect(res.statusCode, 206);
        expect(res.headers.value('content-range'),
            'bytes 2500000-2500099/${3 * 1024 * 1024 + 123}');
        body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
        expect(body.length, 100);
        expect(body.first, at(2500000));
        // A player closing the connection mid-file (a seek) is fine.
        req = await http.getUrl(Uri.parse(url));
        req.headers.set('Range', 'bytes=10-');
        res = await req.close();
        final first = await res.first;
        expect(first.first, at(10));
        // Past the end.
        req = await http.getUrl(Uri.parse(url));
        req.headers.set('Range', 'bytes=999999999-');
        res = await req.close();
        expect(res.statusCode, 416);
        await res.drain<void>();
        // A token nobody was given.
        res = await (await http.getUrl(
                Uri.parse(url.replaceFirst(RegExp(r'smb/\w+'), 'smb/nope'))))
            .close();
        expect(res.statusCode, 404);
        await res.drain<void>();
      } finally {
        http.close(force: true);
      }
    });

    test('wrong password and missing folder', () async {
      var t = await share.invoke('testNetworkFolder', {
        'config': jsonEncode({...config, 'password': 'nope'})
      }) as Map;
      expect(t['ok'], isFalse);
      expect(t['error'],
          'Wrong user name or password, or no access to this folder');
      t = await share.invoke('testNetworkFolder', {
        'config': jsonEncode({...config, 'folder': 'NotThere'})
      }) as Map;
      expect(t['error'], NetworkShare.folderMissing);
    });

    test('delete from the guest share', () async {
      // The Open share is guest: no saved login for it.
      final ok = await share.invoke('deleteFile', {
        'path': 'smb://$_live/Open/delete-me.mkv',
      });
      expect(ok, isTrue);
    });
  }, skip: _live == null ? 'set VESPER_SMB_TEST=host:port' : false);

  test('a player server that stopped answering is noticed (LOG-44HN2X)',
      () async {
    // tvOS took the listening socket back while the app was in the
    // background: the next play must not hand the player that address.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    server.listen((req) => req.response.close());
    expect(await NetworkShare.answers(port), isTrue);
    await server.close(force: true);
    expect(await NetworkShare.answers(port), isFalse);
  });

  group('the next play after the background (LOG-44HN2X)', () {
    int portOf(String url) => Uri.parse(url).port;

    Future<int> deadPort() async {
      final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = s.port;
      await s.close();
      return port;
    }

    // A share nothing answers for: the app's server takes the request,
    // knows the file and says it couldn't reach the share (502). A dead
    // address would fail to connect instead.
    late String file;
    setUp(() async =>
        file = 'smb://127.0.0.1:${await deadPort()}/rec/Alertes.mkv');

    Future<void> expectServes(String url) async {
      expect(await NetworkShare.answers(portOf(url)), isTrue);
      final client = HttpClient();
      try {
        final res = await (await client.getUrl(Uri.parse(url))).close();
        await res.drain<void>();
        expect(res.statusCode, HttpStatus.badGateway);
      } finally {
        client.close(force: true);
      }
    }

    test('a live server is used again', () async {
      final share = NetworkShare();
      final first = await share.playUrl(file);
      await expectServes(first);
      expect(portOf(await share.playUrl(file)), portOf(first));
    });

    test('tvOS took the socket back: the object still looks open', () async {
      final share = NetworkShare();
      await share.playUrl(file);
      final dead = await deadPort();
      share.debugServer = _ServerTvosTookBack(dead);
      final next = await share.playUrl(file);
      expect(portOf(next), isNot(dead));
      await expectServes(next);
    });

    test('a server Dart closed (port throws) is replaced too', () async {
      final share = NetworkShare();
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      await closed.close(force: true);
      share.debugServer = closed;
      await expectServes(await share.playUrl(file));
    });

    test('two opens at once share one new server', () async {
      final share = NetworkShare();
      share.debugServer = _ServerTvosTookBack(await deadPort());
      final both =
          await Future.wait([share.playUrl(file), share.playUrl('$file?2')]);
      expect(portOf(both[0]), portOf(both[1]));
      await expectServes(both[0]);
    });
  });
}

/// The player server as tvOS leaves it after the background: Dart still
/// holds an open server, nothing listens on its port any more.
class _ServerTvosTookBack implements HttpServer {
  _ServerTvosTookBack(this.port);

  @override
  final int port;

  @override
  Future<void> close({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
