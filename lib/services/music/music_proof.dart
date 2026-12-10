// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// A V-Musik server proving it is the box an iPhone signed in to, without
/// the iPhone sending its sign-in (Julius / The Spartan's review,
/// 2026-12-07): before the iPhone uses another address of the box (its
/// Tailscale one away from home), it sends a random [nonce] and the
/// sign-in's [lookup] (keyed by the token over the nonce: new with every
/// ask, never the token) to
/// `/VesperMusic/v1/prove`; the box answers [answer] = HMAC-SHA256 keyed by
/// the sign-in's token over the nonce and its server id. Only a box that
/// issued that token can; the iPhone checks it itself and only then sends
/// the token there. A device on a café's Wi-Fi at the home address gets a
/// nonce and a hash, nothing it can use.
class MusicProof {
  MusicProof._();

  /// What the box finds the sign-in by for [nonce]: HMAC-SHA256 keyed by
  /// the token, cut to 32 hex. New with every nonce (a device that sees it
  /// on a café's Wi-Fi and again elsewhere can't tell it's the same phone)
  /// and never usable as the token. The box tries its kept sign-ins (at
  /// most 10 per profile).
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

  /// The same text, compared in a time that doesn't tell where it differs.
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
