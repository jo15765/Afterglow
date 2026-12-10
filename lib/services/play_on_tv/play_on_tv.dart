// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../utils/desktop_platform.dart';
import '../cloud_sync_service.dart';
import '../device_memory_service.dart' show DeviceTypeService;
import '../music/music_catalog.dart' show MusicCatalog;
import '../phone_pairing_service.dart' show kRelayAppHeaders;
import '../storage_service.dart';
import 'play_on_tv_protocol.dart';
import 'play_on_tv_receiver.dart';
import 'play_on_tv_sender.dart';

export 'play_on_tv_protocol.dart';
export 'play_on_tv_sender.dart' show PlayOnTvTv;

/// The app's Play on TV (play_on_tv_protocol.dart has the design): one per
/// app. On a TV box, an Apple TV or a computer it runs the
/// [PlayOnTvReceiver] while VesperTV is in front (Settings > Backup &
/// devices > Play on TV; on by default on TVs, off on computers). On a
/// phone or an iPhone it sends ([sender], the Play on TV sheet).
class PlayOnTv extends ChangeNotifier {
  PlayOnTv._();
  static final instance = PlayOnTv._();

  StorageService? _storage;
  CloudSyncService? _sync;
  PlayOnTvReceiver? _receiver;
  PlayOnTvSender? _sender;
  bool _foreground = true;
  String _name = '';
  String? _lanHost;

  /// Plays what a message asks for (play_on_tv_host.dart, set by the app).
  PlayOnTvHandler? handler;

  /// "Allow <phone> to play on this TV?" (play_on_tv_host.dart).
  PlayOnTvAsk? askAllow;

  /// Whether VesperTV can play now (past the splash, a profile chosen), and
  /// what to do when a phone asks while it can't. Set by the app.
  bool Function()? ready;
  void Function(String phoneName)? onNotReady;

  /// A TV box, an Apple TV or a computer: listens for phones.
  static bool get canReceive =>
      DeviceTypeService.television || isAppleTv || isDesktop;

  /// An Android phone / tablet or an iPhone / iPad: sends to TVs.
  static bool get canSend =>
      !DeviceTypeService.television && !isAppleTv && !isDesktop;

  /// The receiver switch: on by default on a TV, off on a computer (a
  /// listening app there brings up the firewall's question).
  bool get enabled =>
      canReceive &&
      (_storage?.getPlayOnTvOn() ??
          (DeviceTypeService.television || isAppleTv));

  List<PlayOnTvAllowed> get allowed =>
      PlayOnTvAllowed.listFrom(_storage?.getPlayOnTvAllowed());

  void attach(StorageService storage, CloudSyncService sync) {
    _storage = storage;
    _sync = sync;
    CloudSyncService.playOnTvLabel = _label;
    sync.addListener(_syncChanged);
    unawaited(sync.deviceName().then((n) => _name = n ?? _name));
    if (canReceive && enabled) unawaited(_start());
  }

  Future<void> setEnabled(bool on) async {
    final storage = _storage;
    if (storage == null) return;
    await storage.setPlayOnTvOn(on);
    debugPrint('PlayOnTv: receiver turned ${on ? 'on' : 'off'}');
    if (on) {
      await _start();
    } else {
      await _receiver?.stop();
    }
    notifyListeners();
  }

  /// Forgets every allowed phone: each asks again next time.
  Future<void> forgetAllowed() async {
    await _storage?.setPlayOnTvAllowed(null);
    debugPrint('PlayOnTv: allowed phones forgotten');
    notifyListeners();
  }

  void _changed() => notifyListeners();

  /// The app went to the background: nothing listens or polls.
  void pause() {
    _foreground = false;
    unawaited(_receiver?.stop());
  }

  void resume() {
    _foreground = true;
    if (canReceive && enabled) unawaited(_start());
  }

  Future<void> _start() async {
    if (!_foreground || _storage == null) return;
    final receiver = _receiver ??= PlayOnTvReceiver(
      identity: _identity,
      name: () => _name.isEmpty ? (isDesktop ? 'Computer' : 'TV') : _name,
      kind: isDesktop ? 'computer' : 'tv',
      features: _features,
      trust: _Trust(this),
      syncAccess: _access,
      handler: (message, {required via}) async {
        final h = handler;
        if (h == null) return const PlayOnTvAnswer(PlayOnTvResult.failed);
        return h(message, via: via);
      },
      askAllow: (phone) async => await askAllow?.call(phone),
      ready: () => ready?.call() ?? true,
      onNotReady: (phone) => onNotReady?.call(phone),
      appHeaders: kRelayAppHeaders,
    );
    if (_name.isEmpty) _name = await _sync?.deviceName() ?? '';
    _lanHost = await _localAddress();
    await _identity();
    await receiver.start();
    // The sync label now says where this TV listens.
    unawaited(_sync?.refreshPlayOnTvLabel());
  }

  /// This device's place on its sync; null = not syncing.
  Future<PlayOnTvSyncAccess?> _access() async => await _sync?.playOnTvAccess();

  void _syncChanged() => _receiver?.syncChanged();

  /// Music only where V-Musik is, and only while its tab is shown.
  List<String> _features() => [
        if (playOnTvMusicHere(hidden: _storage?.getHideMusic() ?? false))
          kPlayOnTvMusicFeature
      ];

  ({String id, String? host, int? port, List<String> features})? _label() {
    final receiver = _receiver;
    final id = _identityId;
    if (receiver == null || !receiver.running || id == null) return null;
    return (id: id, host: _lanHost, port: receiver.port, features: _features());
  }

  String? _identityId;
  Future<PlayOnTvIdentity>? _identityFuture;

  Future<PlayOnTvIdentity> _identity() => _identityFuture ??= () async {
        final storage = _storage!;
        String? id;
        List<int>? seed;
        try {
          final m = jsonDecode(storage.getPlayOnTvIdentity() ?? '');
          if (m is Map && m['id'] is String) {
            id = m['id'] as String;
            seed = decodePlayOnTvB64(m['seed']);
          }
        } catch (_) {}
        if (id == null || seed == null || seed.length != 32) {
          id = randomPlayOnTvId();
          seed = PlayOnTvIdentity.newSeed();
          await storage.setPlayOnTvIdentity(jsonEncode(
              {'id': id, 'seed': base64Url.encode(seed).replaceAll('=', '')}));
        }
        _identityId = id;
        return PlayOnTvIdentity.fromSeed(id, seed);
      }();

  /// The phone side, built on first use.
  PlayOnTvSender get sender => _sender ??= PlayOnTvSender(
        identity: _identity,
        name: () => _name.isEmpty ? 'Phone' : _name,
        syncAccess: _access,
        syncedDevices: _syncedDevices,
        appHeaders: kRelayAppHeaders,
      );

  /// Refreshes this phone's name (the sheet opens before [attach] read it).
  Future<void> ensureName() async {
    if (_name.isEmpty) _name = await _sync?.deviceName() ?? '';
  }

  Future<List<PlayOnTvSyncedDevice>> _syncedDevices() async {
    final sync = _sync;
    if (sync == null) return const [];
    final slots = await sync.devices();
    return [
      for (final d in slots.devices)
        if (!d.you && d.label != null)
          PlayOnTvSyncedDevice(
            slot: d.id,
            name: d.label!.name,
            kind: d.label!.kind,
            receiverId: d.label!.playId,
            lanHost: d.label!.lanHost,
            lanPort: d.label!.lanPort,
            features: d.label!.features,
            online: d.playOnline,
          ),
    ];
  }

  /// The TV's address on its home network (the label's): the first private
  /// IPv4 address.
  static Future<String?> _localAddress() async {
    try {
      final interfaces = await NetworkInterface.list(
          includeLoopback: false, type: InternetAddressType.IPv4);
      for (final i in interfaces) {
        for (final a in i.addresses) {
          if (!a.isLinkLocal && isLocalAddress(a)) return a.address;
        }
      }
    } catch (_) {}
    return null;
  }
}

class _Trust implements PlayOnTvTrust {
  _Trust(this.owner);
  final PlayOnTv owner;

  @override
  List<PlayOnTvAllowed> load() => owner.allowed;

  @override
  Future<void> save(List<PlayOnTvAllowed> allowed) async {
    await owner._storage?.setPlayOnTvAllowed(PlayOnTvAllowed.listTo(allowed));
    owner._changed();
  }
}

/// V-Musik plays on this device, for Play on TV (a phone sending, a TV
/// taking music): its own V-Musik (Android, computers), or an iPhone /
/// Apple TV while a V-Musik server is added in Media Hub
/// ([MusicCatalog.available]); never while its tab is hidden ([hidden]).
bool playOnTvMusicHere({bool hidden = false}) =>
    MusicCatalog.available && !hidden;
