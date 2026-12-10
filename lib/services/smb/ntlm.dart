// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// NTLMv2 sign-in for an SMB share (MS-NLMP), wrapped in SPNEGO the way
/// Windows and Samba expect it in SMB2 SESSION_SETUP. Only what a client
/// needs: NEGOTIATE out, CHALLENGE in, AUTHENTICATE out, and the session
/// key that signs the messages after it. No key exchange and no MIC: both
/// are optional, and Windows / Samba take a sign-in without them.
class Ntlm {
  Ntlm._();

  static const _signature = [
    0x4e,
    0x54,
    0x4c,
    0x4d,
    0x53,
    0x53,
    0x50,
    0
  ]; // NTLMSSP\0

  static const flagUnicode = 0x00000001;
  static const flagRequestTarget = 0x00000004;
  static const flagSign = 0x00000010;
  static const flagNtlm = 0x00000200;
  static const flagAnonymous = 0x00000800;
  static const flagAlwaysSign = 0x00008000;
  static const flagExtendedSessionSecurity = 0x00080000;
  static const flagTargetInfo = 0x00800000;
  static const flag128 = 0x20000000;
  static const flag56 = 0x80000000;

  static const negotiateFlags = flagUnicode |
      flagRequestTarget |
      flagSign |
      flagNtlm |
      flagAlwaysSign |
      flagExtendedSessionSecurity |
      flagTargetInfo |
      flag128 |
      flag56;

  /// NEGOTIATE_MESSAGE (type 1), no domain / workstation / version.
  static Uint8List negotiate() {
    final b = BytesBuilder();
    b.add(_signature);
    b.add(_u32(1));
    b.add(_u32(negotiateFlags));
    b.add(Uint8List(16)); // domain + workstation fields, empty
    return b.toBytes();
  }

  /// Reads a CHALLENGE_MESSAGE (type 2) found anywhere in [blob] (raw or
  /// inside SPNEGO). Null when there is none.
  static NtlmChallenge? readChallenge(Uint8List blob) {
    final at = _indexOf(blob, _signature);
    if (at < 0 || blob.length < at + 48) return null;
    final m = ByteData.sublistView(blob, at);
    if (m.getUint32(8, Endian.little) != 2) return null;
    final flags = m.getUint32(20, Endian.little);
    final challenge = Uint8List.fromList(blob.sublist(at + 24, at + 32));
    var info = Uint8List(0);
    final infoLen = m.getUint16(40, Endian.little);
    final infoOff = m.getUint32(44, Endian.little);
    if (infoLen > 0 && at + infoOff + infoLen <= blob.length) {
      info = Uint8List.fromList(
          blob.sublist(at + infoOff, at + infoOff + infoLen));
    }
    return NtlmChallenge(
        flags: flags, serverChallenge: challenge, targetInfo: info);
  }

  /// AUTHENTICATE_MESSAGE (type 3) for [user] / [password] in [domain],
  /// and the session key that signs what follows. An empty [user] = an
  /// anonymous sign-in (no key: nothing is signed).
  static ({Uint8List message, Uint8List? sessionKey}) authenticate(
    NtlmChallenge c, {
    required String user,
    required String password,
    String domain = '',
    String workstation = 'VESPERTV',
    Uint8List? clientChallenge,
    Uint8List? timestamp,
  }) {
    final anonymous = user.isEmpty;
    Uint8List lm;
    Uint8List nt;
    Uint8List? sessionKey;
    if (anonymous) {
      lm = Uint8List(1);
      nt = Uint8List(0);
    } else {
      final r = v2Response(
        user: user,
        password: password,
        domain: domain,
        serverChallenge: c.serverChallenge,
        targetInfo: c.targetInfo,
        clientChallenge: clientChallenge ?? _random(8),
        timestamp: timestamp ?? _avTimestamp(c.targetInfo) ?? _fileTimeNow(),
      );
      // With the server's own timestamp in the target info, LMv2 is
      // zeros (MS-NLMP 3.1.5.1.2).
      lm = _avTimestamp(c.targetInfo) != null ? Uint8List(24) : r.lm;
      nt = r.nt;
      sessionKey = r.sessionBaseKey;
    }
    final flags = (negotiateFlags & c.flags) |
        flagUnicode |
        flagNtlm |
        (anonymous ? flagAnonymous : 0);
    final domainB = _utf16(domain);
    final userB = _utf16(user);
    final wsB = _utf16(workstation);
    const head = 64;
    final payload = BytesBuilder();
    Uint8List field(Uint8List data) {
      final off = head + payload.length;
      payload.add(data);
      return Uint8List.fromList([
        ..._u16(data.length),
        ..._u16(data.length),
        ..._u32(off),
      ]);
    }

    final lmF = field(lm);
    final ntF = field(nt);
    final domF = field(domainB);
    final userF = field(userB);
    final wsF = field(wsB);
    final keyF = field(Uint8List(0));
    final b = BytesBuilder()
      ..add(_signature)
      ..add(_u32(3))
      ..add(lmF)
      ..add(ntF)
      ..add(domF)
      ..add(userF)
      ..add(wsF)
      ..add(keyF)
      ..add(_u32(flags))
      ..add(payload.toBytes());
    return (message: b.toBytes(), sessionKey: sessionKey);
  }

  /// NTLMv2 (MS-NLMP 3.3.2): the NT and LM responses and the session base
  /// key.
  static ({Uint8List nt, Uint8List lm, Uint8List sessionBaseKey}) v2Response({
    required String user,
    required String password,
    required String domain,
    required Uint8List serverChallenge,
    required Uint8List targetInfo,
    required Uint8List clientChallenge,
    required Uint8List timestamp,
  }) {
    final key = ntowfv2(password, user, domain);
    final temp = BytesBuilder()
      ..add(const [1, 1, 0, 0, 0, 0, 0, 0])
      ..add(timestamp)
      ..add(clientChallenge)
      ..add(Uint8List(4))
      ..add(targetInfo)
      ..add(Uint8List(4));
    final tempB = temp.toBytes();
    final proof = _hmacMd5(key, [...serverChallenge, ...tempB]);
    final lm = Uint8List.fromList([
      ..._hmacMd5(key, [...serverChallenge, ...clientChallenge]),
      ...clientChallenge,
    ]);
    return (
      nt: Uint8List.fromList([...proof, ...tempB]),
      lm: lm,
      sessionBaseKey: _hmacMd5(key, proof),
    );
  }

  /// NTOWFv2 = HMAC_MD5(MD4(UTF-16LE(password)), UTF-16LE(UPPER(user) + domain)).
  static Uint8List ntowfv2(String password, String user, String domain) =>
      _hmacMd5(md4(_utf16(password)), _utf16(user.toUpperCase() + domain));

  /// SPNEGO NegTokenInit offering NTLMSSP, with [token] as its mechToken.
  static Uint8List spnegoInit(Uint8List token) {
    const spnegoOid = [0x06, 0x06, 0x2b, 0x06, 0x01, 0x05, 0x05, 0x02];
    const ntlmOid = [
      0x06, 0x0a, 0x2b, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x02, 0x02, 0x0a //
    ];
    final mechTypes = _der(0xa0, _der(0x30, ntlmOid));
    final mechToken = _der(0xa2, _der(0x04, token));
    final init = _der(0xa0, _der(0x30, [...mechTypes, ...mechToken]));
    return Uint8List.fromList(_der(0x60, [...spnegoOid, ...init]));
  }

  /// SPNEGO NegTokenResp carrying [token] (the AUTHENTICATE message).
  static Uint8List spnegoResponse(Uint8List token) =>
      Uint8List.fromList(_der(0xa1, _der(0x30, _der(0xa2, _der(0x04, token)))));

  static List<int> _der(int tag, List<int> body) {
    final n = body.length;
    final len = n < 0x80
        ? [n]
        : n < 0x100
            ? [0x81, n]
            : n < 0x10000
                ? [0x82, n >> 8, n & 0xff]
                : [0x83, n >> 16, (n >> 8) & 0xff, n & 0xff];
    return [tag, ...len, ...body];
  }

  static Uint8List? _avTimestamp(Uint8List info) {
    var i = 0;
    while (i + 4 <= info.length) {
      final id = info[i] | (info[i + 1] << 8);
      final len = info[i + 2] | (info[i + 3] << 8);
      if (id == 0) return null;
      if (id == 7 && len == 8 && i + 12 <= info.length) {
        return Uint8List.fromList(info.sublist(i + 4, i + 12));
      }
      i += 4 + len;
    }
    return null;
  }

  static Uint8List _fileTimeNow() {
    final ft = (DateTime.now().millisecondsSinceEpoch + 11644473600000) * 10000;
    final b = ByteData(8)..setUint64(0, ft, Endian.little);
    return b.buffer.asUint8List();
  }

  static final _rng = Random.secure();
  static Uint8List _random(int n) =>
      Uint8List.fromList(List.generate(n, (_) => _rng.nextInt(256)));

  static Uint8List _hmacMd5(List<int> key, List<int> data) =>
      Uint8List.fromList(Hmac(md5, key).convert(data).bytes);

  static Uint8List _utf16(String s) {
    final b = BytesBuilder();
    for (final u in s.codeUnits) {
      b.add([u & 0xff, u >> 8]);
    }
    return b.toBytes();
  }

  static List<int> _u16(int v) => [v & 0xff, (v >> 8) & 0xff];
  static List<int> _u32(int v) =>
      [v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff];

  static int _indexOf(Uint8List hay, List<int> needle) {
    outer:
    for (var i = 0; i + needle.length <= hay.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (hay[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  /// UTF-16LE, as SMB writes names and paths.
  static Uint8List utf16(String s) => _utf16(s);

  /// UTF-16LE bytes back to text.
  static String fromUtf16(List<int> b) {
    final units = <int>[];
    for (var i = 0; i + 1 < b.length; i += 2) {
      units.add(b[i] | (b[i + 1] << 8));
    }
    return String.fromCharCodes(units);
  }

  /// For tests: a hex string of [b].
  static String hex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
}

/// What the server's CHALLENGE message says.
class NtlmChallenge {
  const NtlmChallenge({
    required this.flags,
    required this.serverChallenge,
    required this.targetInfo,
  });

  final int flags;
  final Uint8List serverChallenge;
  final Uint8List targetInfo;
}

/// MD4 (RFC 1320): only for NTLM's password hash; `package:crypto` has none.
Uint8List md4(List<int> message) {
  final ml = message.length;
  final padLen = ((ml + 8) ~/ 64 + 1) * 64;
  final m = Uint8List(padLen)..setRange(0, ml, message);
  m[ml] = 0x80;
  final bits = ByteData(8)..setUint64(0, ml * 8, Endian.little);
  m.setRange(padLen - 8, padLen, bits.buffer.asUint8List());
  var a = 0x67452301, b = 0xefcdab89, c = 0x98badcfe, d = 0x10325476;
  int rotl(int x, int s) =>
      ((x << s) | ((x & 0xffffffff) >> (32 - s))) & 0xffffffff;
  final data = ByteData.sublistView(m);
  final x = List<int>.filled(16, 0);
  for (var off = 0; off < padLen; off += 64) {
    for (var i = 0; i < 16; i++) {
      x[i] = data.getUint32(off + i * 4, Endian.little);
    }
    final aa = a, bb = b, cc = c, dd = d;
    int f(int x, int y, int z) => (x & y) | ((~x & 0xffffffff) & z);
    int g(int x, int y, int z) => (x & y) | (x & z) | (y & z);
    int h(int x, int y, int z) => x ^ y ^ z;
    const s1 = [3, 7, 11, 19];
    for (var i = 0; i < 16; i++) {
      final t = rotl((a + f(b, c, d) + x[i]) & 0xffffffff, s1[i % 4]);
      a = d;
      d = c;
      c = b;
      b = t;
    }
    const k2 = [0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15];
    const s2 = [3, 5, 9, 13];
    for (var i = 0; i < 16; i++) {
      final t = rotl(
          (a + g(b, c, d) + x[k2[i]] + 0x5a827999) & 0xffffffff, s2[i % 4]);
      a = d;
      d = c;
      c = b;
      b = t;
    }
    const k3 = [0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15];
    const s3 = [3, 9, 11, 15];
    for (var i = 0; i < 16; i++) {
      final t = rotl(
          (a + h(b, c, d) + x[k3[i]] + 0x6ed9eba1) & 0xffffffff, s3[i % 4]);
      a = d;
      d = c;
      c = b;
      b = t;
    }
    a = (a + aa) & 0xffffffff;
    b = (b + bb) & 0xffffffff;
    c = (c + cc) & 0xffffffff;
    d = (d + dd) & 0xffffffff;
  }
  final out = ByteData(16)
    ..setUint32(0, a, Endian.little)
    ..setUint32(4, b, Endian.little)
    ..setUint32(8, c, Endian.little)
    ..setUint32(12, d, Endian.little);
  return out.buffer.asUint8List();
}
