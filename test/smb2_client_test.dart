// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/smb/ntlm.dart';
import 'package:nox_iptv/services/smb/smb2_client.dart';

Uint8List _hex(String s) => Uint8List.fromList([
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16)
    ]);

/// Live tests against a Samba server (dev-notes/downloads.md "Apple TV and
/// iPhone"): VESPER_SMB_TEST=host:port, user vesper / test1234, shares
/// Media (VesperTV folder with test files) and Open (guest).
/// VESPER_SMB_SIGNED=host:port = the same with signing required.
final _live = Platform.environment['VESPER_SMB_TEST'];
final _signed = Platform.environment['VESPER_SMB_SIGNED'];

Future<Smb2Client> _connect(String at,
    {String share = 'Media', String user = 'vesper', String pw = 'test1234'}) {
  final i = at.lastIndexOf(':');
  return Smb2Client.connect(
      host: at.substring(0, i),
      port: int.parse(at.substring(i + 1)),
      share: share,
      user: user,
      password: pw);
}

void main() {
  group('MD4 (RFC 1320)', () {
    test('test suite', () {
      expect(Ntlm.hex(md4([])), '31d6cfe0d16ae931b73c59d7e0c089c0');
      expect(
          Ntlm.hex(md4(ascii.encode('a'))), 'bde52cb31de33e46245e05fbdbd6fb24');
      expect(Ntlm.hex(md4(ascii.encode('abc'))),
          'a448017aaf21d8525fc10ae87aa6729d');
      expect(Ntlm.hex(md4(ascii.encode('message digest'))),
          'd9130a8164549fe818874806e1c7014b');
      expect(
          Ntlm.hex(md4(ascii.encode(
              '12345678901234567890123456789012345678901234567890123456789012345678901234567890'))),
          'e33b4ddc9c38f2199c3e7b164fcc0536');
    });
  });

  group('NTLMv2 (MS-NLMP 4.2.4)', () {
    // User / Domain / Password, server challenge 0123456789abcdef, client
    // challenge aa x8, time 0, target info Domain + Server.
    Uint8List av(int id, String v) {
      final b = Ntlm.utf16(v);
      return Uint8List.fromList([id, 0, b.length, 0, ...b]);
    }

    final info = Uint8List.fromList(
        [...av(2, 'Domain'), ...av(1, 'Server'), 0, 0, 0, 0]);
    final serverChallenge = _hex('0123456789abcdef');
    final clientChallenge = _hex('aaaaaaaaaaaaaaaa');

    test('NTOWFv2', () {
      expect(Ntlm.hex(Ntlm.ntowfv2('Password', 'User', 'Domain')),
          '0c868a403bfd7a93a3001ef22ef02e3f');
    });

    test('responses and session base key', () {
      final r = Ntlm.v2Response(
          user: 'User',
          password: 'Password',
          domain: 'Domain',
          serverChallenge: serverChallenge,
          targetInfo: info,
          clientChallenge: clientChallenge,
          timestamp: Uint8List(8));
      expect(
          Ntlm.hex(r.lm), '86c35097ac9cec102554764a57cccc19aaaaaaaaaaaaaaaa');
      expect(Ntlm.hex(r.nt.sublist(0, 16)), '68cd0ab851e51c96aabc927bebef6a1c');
      expect(Ntlm.hex(r.sessionBaseKey), '8de40ccadbc14a82f15cb0ad0de95ca3');
    });

    test('challenge found inside SPNEGO, authenticate fields', () {
      // A CHALLENGE as a server sends it, wrapped in a NegTokenResp.
      final ch = BytesBuilder()
        ..add('NTLMSSP'.codeUnits)
        ..add([0, 2, 0, 0, 0])
        ..add([0, 0, 0, 0, 56, 0, 0, 0]) // target name: empty
        ..add([0x15, 0x82, 0x88, 0xa2]) // flags
        ..add(serverChallenge)
        ..add(Uint8List(8))
        ..add([info.length, 0, info.length, 0, 56, 0, 0, 0])
        ..add(Uint8List(8)) // version
        ..add(info);
      final blob = Ntlm.spnegoResponse(ch.toBytes());
      final c = Ntlm.readChallenge(blob)!;
      expect(c.serverChallenge, serverChallenge);
      expect(c.targetInfo, info);
      final a = Ntlm.authenticate(c,
          user: 'User',
          password: 'Password',
          domain: 'Domain',
          clientChallenge: clientChallenge,
          timestamp: Uint8List(8));
      final m = ByteData.sublistView(a.message);
      expect(m.getUint32(8, Endian.little), 3);
      final userLen = m.getUint16(36, Endian.little);
      final userOff = m.getUint32(40, Endian.little);
      expect(Ntlm.fromUtf16(a.message.sublist(userOff, userOff + userLen)),
          'User');
      expect(Ntlm.hex(a.sessionKey!), '8de40ccadbc14a82f15cb0ad0de95ca3');
    });

    test('anonymous: no key, empty NT response', () {
      final c = NtlmChallenge(
          flags: Ntlm.negotiateFlags,
          serverChallenge: serverChallenge,
          targetInfo: Uint8List(0));
      final a = Ntlm.authenticate(c, user: '', password: '');
      expect(a.sessionKey, isNull);
      expect(ByteData.sublistView(a.message).getUint16(20, Endian.little), 0);
    });
  });

  test('directory listing entries (MS-FSCC FileDirectoryInformation)', () {
    Uint8List entry(String name,
        {int size = 0, bool dir = false, int next = 0}) {
      final n = Ntlm.utf16(name);
      final b = ByteData(64 + n.length);
      b.setUint32(0, next, Endian.little);
      b.setUint64(24, (1764374400000 + 11644473600000) * 10000, Endian.little);
      b.setUint64(40, size, Endian.little);
      b.setUint32(56, dir ? 0x10 : 0x20, Endian.little);
      b.setUint32(60, n.length, Endian.little);
      b.buffer.asUint8List().setRange(64, 64 + n.length, n);
      return b.buffer.asUint8List();
    }

    final a = entry('.', dir: true, next: 72);
    final b = entry('Été à Montréal.mp4', size: 2599459376, next: 104);
    final c = entry('Shows', dir: true);
    final buf = Uint8List(72 + 104 + c.length)
      ..setRange(0, a.length, a)
      ..setRange(72, 72 + b.length, b)
      ..setRange(176, 176 + c.length, c);
    final list = Smb2Client.parseDirectoryInfo(buf);
    expect(list.map((e) => e.name), ['Été à Montréal.mp4', 'Shows']);
    expect(list[0].size, 2599459376);
    expect(list[0].directory, isFalse);
    expect(list[1].directory, isTrue);
    expect(list[0].modified.toUtc(), DateTime.utc(2025, 11, 29));
  });

  group('live Samba', () {
    test('signs in, lists, reads ranges, space', () async {
      final c = await _connect(_live!);
      try {
        final top = await c.list('VesperTV');
        expect(
            top.map((e) => e.name).toSet(),
            containsAll([
              '.vespertv',
              'Shows',
              '2026-11-29_Occupation_Double_homlpt8t1z.ts',
              'Été à Montréal.mp4',
              'notes.txt',
            ]));
        final ts = top.firstWhere((e) => e.name.endsWith('.ts'));
        expect(ts.size, 3 * 1024 * 1024 + 123);
        final h = await c
            .openFile('VesperTV\\2026-11-29_Occupation_Double_homlpt8t1z.ts');
        expect(h.size, ts.size);
        int at(int i) => (i * 7 + 3) % 251;
        // A whole read, one in the middle, one past the end.
        final first = await c.read(h, 0, 1024 * 1024);
        expect(first.length, greaterThan(60000));
        for (var i = 0; i < first.length; i += 4099) {
          expect(first[i], at(i));
        }
        final mid = await c.read(h, 2000001, 5000);
        expect(mid.length, 5000);
        expect(mid[0], at(2000001));
        expect(mid[4999], at(2000001 + 4999));
        final tail = await c.read(h, ts.size - 10, 100);
        expect(tail.length, 10);
        expect(await c.read(h, ts.size, 100), isEmpty);
        // Side by side on one connection.
        final both = await Future.wait(
            [c.read(h, 100, 64), c.read(h, 3000000, 64), c.read(h, 5, 64)]);
        expect(both[1][0], at(3000000));
        await c.closeFile(h);
        expect(await c.folderExists('VesperTV\\Shows'), isTrue);
        expect(await c.folderExists('Nope'), isFalse);
        final s = await c.space();
        expect(s!.total, greaterThan(0));
      } finally {
        await c.close();
      }
    }, skip: _live == null ? 'set VESPER_SMB_TEST=host:port' : false);

    test('wrong password and wrong share say so', () async {
      await expectLater(
          _connect(_live!, pw: 'nope'),
          throwsA(isA<SmbException>()
              .having((e) => e.wrongLogin, 'wrongLogin', isTrue)));
      await expectLater(
          _connect(_live!, share: 'Nothing'),
          throwsA(isA<SmbException>()
              .having((e) => e.status, 'status', SmbException.badNetworkName)));
    }, skip: _live == null ? 'set VESPER_SMB_TEST=host:port' : false);

    test('guest share without a user', () async {
      final c = await _connect(_live!, share: 'Open', user: '', pw: '');
      try {
        expect((await c.list('')).map((e) => e.name), contains('guest.mkv'));
      } finally {
        await c.close();
      }
    }, skip: _live == null ? 'set VESPER_SMB_TEST=host:port' : false);

    test('server that requires signing', () async {
      final c = await _connect(_signed!);
      try {
        final top = await c.list('VesperTV');
        expect(top.map((e) => e.name), contains('Shows'));
        final h = await c
            .openFile('VesperTV\\2026-11-29_Occupation_Double_homlpt8t1z.ts');
        expect((await c.read(h, 7, 3)).length, 3);
        await c.closeFile(h);
      } finally {
        await c.close();
      }
    }, skip: _signed == null ? 'set VESPER_SMB_SIGNED=host:port' : false);
  });
}
