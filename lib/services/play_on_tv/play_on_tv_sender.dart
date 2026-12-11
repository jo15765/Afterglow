// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'play_on_tv_protocol.dart';
import 'play_on_tv_receiver.dart' show isLocalAddress;

class PlayOnTvTv {
  PlayOnTvTv({
    required this.name,
    this.kind = 'tv',
    this.id,
    this.address,
    this.port,
    this.slot,
    this.synced = false,
    this.relayOnline = false,
    this.syncTag = '',
    this.features,
  });

  String name;
  String kind;

  String? id;

  InternetAddress? address;
  int? port;

  bool onWifi = false;

  String? slot;

  bool synced;

  bool relayOnline;
  String syncTag;

  List<String>? features;

  bool get playsMusic => features?.contains(kPlayOnTvMusicFeature) ?? false;

  bool get reachable => onWifi || relayOnline;

  String get key => id ?? slot ?? '${address?.address}:$port';
}

class PlayOnTvSyncedDevice {
  const PlayOnTvSyncedDevice({
    required this.slot,
    required this.name,
    required this.kind,
    this.receiverId,
    this.lanHost,
    this.lanPort,
    this.features,
    this.online = false,
  });
  final String slot, name, kind;
  final String? receiverId, lanHost;
  final int? lanPort;
  final List<String>? features;
  final bool online;
}

class PlayOnTvSender {
  PlayOnTvSender({
    required this.identity,
    required this.name,
    required this.syncAccess,
    required this.syncedDevices,
    required this.appHeaders,
    this.discoveryPort = kPlayOnTvDiscoveryPort,
    this.probeTargets,
    http.Client? client,
    this.log = _print,
  }) : _client = client ?? http.Client();

  final Future<PlayOnTvIdentity> Function() identity;

  final String Function() name;
  final Future<PlayOnTvSyncAccess?> Function() syncAccess;
  final Future<List<PlayOnTvSyncedDevice>> Function() syncedDevices;
  final Map<String, String> appHeaders;
  final int discoveryPort;

  final Future<List<InternetAddress>> Function()? probeTargets;
  final http.Client _client;
  final void Function(String line) log;

  static void _print(String line) => debugPrint(line);

  Future<List<PlayOnTvTv>> discover(
      {Duration wait = const Duration(milliseconds: 1500)}) async {
    final found = <String, PlayOnTvTv>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;
      final done = Completer<void>();
      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = socket!.receive();
        if (d == null || !isLocalAddress(d.address)) return;
        final b = PlayOnTvBeacon.decode(d.data);
        if (b == null) return;
        found[b.id] = PlayOnTvTv(
            name: b.name,
            kind: b.kind,
            id: b.id,
            address: d.address,
            port: b.port,
            syncTag: b.syncTag,
            features: b.features)
          ..onWifi = true;

      }, onError: (Object _) {});
      final probe = PlayOnTvBeacon.probe();
      final targets = await (probeTargets ?? _defaultTargets)();
      var sent = 0;
      for (final t in targets) {
        try {
          socket.send(probe, t, discoveryPort);
        } catch (_) {

        }

        if (++sent % 32 == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 4));
        }
      }
      Timer(wait, () {
        if (!done.isCompleted) done.complete();
      });
      await done.future;
      await sub.cancel();
    } catch (e) {
      log('PlayOnTv: discovery failed (${e.runtimeType})');
    } finally {
      socket?.close();
    }
    log('PlayOnTv: ${found.length} TV(s) answered on the Wi-Fi');
    return found.values.toList();
  }

  static Future<List<InternetAddress>> _defaultTargets() async {
    final out = <InternetAddress>[InternetAddress('255.255.255.255')];
    final List<NetworkInterface> interfaces;
    try {
      interfaces = await NetworkInterface.list(
          includeLoopback: false, type: InternetAddressType.IPv4);
    } catch (_) {
      return out;
    }
    final nets = <String>{};
    for (final i in interfaces) {
      for (final a in i.addresses) {
        if (a.isLoopback || a.isLinkLocal || !isLocalAddress(a)) continue;
        final b = a.rawAddress;
        nets.add('${b[0]}.${b[1]}.${b[2]}|${b[3]}');
      }
    }

    for (final net in nets.take(2)) {
      final parts = net.split('|');
      out.add(InternetAddress('${parts[0]}.255'));
      for (var i = 1; i < 255; i++) {
        if ('$i' == parts[1]) continue;
        out.add(InternetAddress('${parts[0]}.$i'));
      }
    }
    return out;
  }

  Future<List<PlayOnTvTv>> targets(
      {void Function(List<PlayOnTvTv>)? onUpdate}) async {
    final byKey = <String, PlayOnTvTv>{};
    final access = await syncAccess().catchError((Object _) => null);
    List<PlayOnTvTv> list() {
      final l = byKey.values.toList()
        ..sort((a, b) {
          if (a.reachable != b.reachable) return a.reachable ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
      return l;
    }

    void merge(PlayOnTvTv tv) {
      final existing = byKey[tv.key] ??
          (tv.id == null
              ? null
              : byKey.values.where((t) => t.id == tv.id).firstOrNull) ??

          byKey.values
              .where((t) =>
                  t.synced &&
                  tv.synced &&
                  (t.slot == null) != (tv.slot == null) &&
                  (t.slot == null ? tv.id : t.id) == null &&
                  t.name.toLowerCase() == tv.name.toLowerCase())
              .firstOrNull;
      if (existing == null) {
        byKey[tv.key] = tv;
        return;
      }
      if (tv.onWifi) {
        existing
          ..onWifi = true
          ..address = tv.address
          ..port = tv.port
          ..syncTag = tv.syncTag
          ..features = tv.features;
      } else if (!existing.onWifi) {
        existing.features ??= tv.features;
      }
      existing
        ..slot ??= tv.slot
        ..synced = existing.synced || tv.synced
        ..relayOnline = existing.relayOnline || tv.relayOnline;
      if (tv.slot != null) existing.name = tv.name;
      if (existing.id == null && tv.id != null) existing.id = tv.id;
    }

    final wifi = discover();
    final synced = access == null
        ? Future.value(const <PlayOnTvSyncedDevice>[])
        : syncedDevices().catchError((Object e) {
            log('PlayOnTv: sync devices unavailable (${e.runtimeType})');
            return const <PlayOnTvSyncedDevice>[];
          });

    unawaited(synced.then((devices) {
      for (final d in devices) {
        if (d.kind != 'tv' && d.kind != 'computer') continue;
        final host =
            d.lanHost == null ? null : InternetAddress.tryParse(d.lanHost!);
        merge(PlayOnTvTv(
            name: d.name,
            kind: d.kind,
            id: d.receiverId,
            address: host,
            port: d.lanPort,
            slot: d.slot,
            synced: true,
            features: d.features,
            relayOnline: d.online && access?.relayRoot != null));
      }
      onUpdate?.call(list());
    }));
    for (final tv in await wifi) {
      if (access != null &&
          tv.id != null &&
          tv.syncTag.isNotEmpty &&
          tv.syncTag == access.keys.tagFor(tv.id!)) {
        tv.synced = true;
      }
      merge(tv);
    }
    await synced;
    final result = list();
    onUpdate?.call(result);
    log('PlayOnTv: ${result.length} TV(s): '
        '${result.where((t) => t.onWifi).length} on the Wi-Fi, '
        '${result.where((t) => t.slot != null).length} on the sync, '
        '${result.where((t) => t.relayOnline).length} open through the sync');
    return result;
  }

  Future<PlayOnTvAnswer> send(PlayOnTvTv tv, PlayOnTvItem item,
      {int? positionMs, VoidCallback? asking}) async {
    final message =
        PlayOnTvMessage(item: item, fromName: name(), positionMs: positionMs);
    final access = await syncAccess().catchError((Object _) => null);
    if (tv.address != null && tv.port != null) {
      final answer = await _sendLan(tv, message, access, asking: asking);
      if (answer != null) {
        log('PlayOnTv: sent over the Wi-Fi: ${answer.result.name}');
        return answer;
      }
    }
    final root = access?.relayRoot;

    if (item.kind == PlayOnTvKind.music && !tv.playsMusic) {
      return PlayOnTvAnswer(
          !tv.reachable ? PlayOnTvResult.offline : _noMusic(tv.features));
    }
    if (tv.slot != null && access != null && root != null) {
      final answer = await _sendRelay(tv.slot!, message, access, root);
      log('PlayOnTv: sent through the sync: ${answer.result.name}');
      return answer;
    }
    log('PlayOnTv: no way to reach the TV');
    return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
  }

  static PlayOnTvResult _noMusic(List<String>? features) =>
      features == null ? PlayOnTvResult.update : PlayOnTvResult.nomusic;

  Future<PlayOnTvAnswer?> _sendLan(
      PlayOnTvTv tv, PlayOnTvMessage message, PlayOnTvSyncAccess? access,
      {VoidCallback? asking}) async {
    final base = Uri(
        scheme: 'http', host: tv.address!.address, port: tv.port, path: '/');
    final Map<String, Object?> hello;
    try {
      final res = await _client
          .get(base.resolve('vtv-play/hello'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      hello = (jsonDecode(res.body) as Map).cast<String, Object?>();
    } catch (_) {
      return null;
    }
    final id = hello['id'], challenge = hello['c'];
    if (id is! String || challenge is! String) return null;

    if (tv.id != null && tv.id != id) return null;

    if (message.item.kind == PlayOnTvKind.music) {
      final features = playOnTvFeatures(hello['f']);
      if (!(features?.contains(kPlayOnTvMusicFeature) ?? false)) {
        return PlayOnTvAnswer(_noMusic(features));
      }
    }
    final tag = hello['st'];
    final sync =
        access != null && tag is String && tag == access.keys.tagFor(id);
    final Map<String, Object?> body;
    if (sync) {
      body = {
        'm': 'sync',
        'c': challenge,
        'b': await sealPlayOnTvJson(access.keys.key, message.toJson(),
            PlayOnTvAad.lan('sync', id, challenge)),
      };
    } else {
      final tvKey = decodePlayOnTvB64(hello['pub']);
      if (tvKey == null || tvKey.length != 32) return null;
      final me = await identity();
      final key = await me.pairKey(tvKey);
      body = {
        'm': 'pair',
        'c': challenge,
        'pk': me.publicKeyText,
        'b': await sealPlayOnTvJson(
            key, message.toJson(), PlayOnTvAad.lan('pair', id, challenge)),
      };
    }

    final hint = sync || asking == null
        ? null
        : Timer(const Duration(milliseconds: 1500), asking);
    try {
      final res = await _client
          .post(base.resolve('vtv-play/send'),
              headers: {'content-type': 'application/json'},
              body: jsonEncode(body))
          .timeout(Duration(seconds: sync ? 30 : 80));
      if (res.statusCode != 200) return null;
      return PlayOnTvAnswer.fromJson(jsonDecode(res.body));
    } catch (_) {
      return null;
    } finally {
      hint?.cancel();
    }
  }

  Future<PlayOnTvAnswer> _sendRelay(String slot, PlayOnTvMessage message,
      PlayOnTvSyncAccess access, String root) async {
    try {
      final sealed = await sealPlayOnTv(access.keys.key,
          utf8.encode(jsonEncode(message.toJson())), PlayOnTvAad.relay(slot));
      final res = await _client
          .post(Uri.parse('$root/${access.syncId}/play/$slot'),
              headers: {
                ...access.headers(appHeaders),
                'content-type': 'application/octet-stream'
              },
              body: sealed)
          .timeout(const Duration(seconds: 70));
      if (res.statusCode == 200) {
        final clear = await openPlayOnTv(
            access.keys.key, res.bodyBytes, PlayOnTvAad.answer(message.id));
        if (clear == null) return const PlayOnTvAnswer(PlayOnTvResult.failed);
        return PlayOnTvAnswer.fromJson(jsonDecode(utf8.decode(clear)));
      }
      final why = res.headers['x-play-error'];
      if (res.statusCode == 409 && why == 'offline') {
        return const PlayOnTvAnswer(PlayOnTvResult.offline);
      }

      if (res.statusCode == 504) {
        return const PlayOnTvAnswer(PlayOnTvResult.failed);
      }
      return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    } catch (_) {
      return const PlayOnTvAnswer(PlayOnTvResult.unreachable);
    }
  }
}
