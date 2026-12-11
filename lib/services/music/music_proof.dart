// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

class MusicProof {
  MusicProof._();

  static String lookup(String token, String nonce) =>
      Hmac(sha256, utf8.encode(token))
          .convert(utf8.encode('vmusik-lookup|$nonce'))
          .toString()
          .substring(0, 32);

  static String answer(String token, String nonce, String serverId) =>
      Hmac(sha256, utf8.encode(token))
          .convert(utf8.encode('vmusik-prove|$nonce|$serverId'))
          .toString();

  static final _nonce = RegExp(r'^[A-Za-z0-9_-]{16,128}$');
  static final _id = RegExp(r'^[0-9a-f]{32}$');

  static bool validNonce(String? n) => n != null && _nonce.hasMatch(n);
  static bool validTokenId(String? t) => t != null && _id.hasMatch(t);

  static String newNonce() {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static bool same(String a, String b) {
    final x = utf8.encode(a);
    final y = utf8.encode(b);
    var diff = x.length ^ y.length;
    for (var i = 0; i < x.length && i < y.length; i++) {
      diff |= x[i] ^ y[i];
    }
    return diff == 0;
  }
}
