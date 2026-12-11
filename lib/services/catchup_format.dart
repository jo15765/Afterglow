import 'package:flutter/foundation.dart';

import '../models/catchup.dart';
import '../models/channel.dart';
import 'catchup_session.dart';
import 'dispatcharr.dart';
import 'storage_service.dart';

class CatchupFormat {
  CatchupFormat(this._storage);

  final StorageService _storage;

  static const hlsPatience = Duration(seconds: 4);

  final Set<String> _learned = {};

  Set<String> _saved() {
    try {
      return _storage.getCatchupTsPlaylists();
    } catch (_) {
      return const {};
    }
  }

  bool usesTs(Channel live) =>
      _learned.contains(live.playlistId) ||
      _saved().contains(live.playlistId) ||
      Dispatcharr.instance.refOf(live) != null;

  String extFor(Channel live) => usesTs(live) ? 'ts' : 'm3u8';

  bool learnTs(String playlistId, String why) {
    final saved = _saved();
    if (_learned.contains(playlistId) || saved.contains(playlistId)) {
      return false;
    }
    _learned.add(playlistId);
    debugPrint('Catchup: this playlist asks .ts from now on ($why)');
    try {
      _storage.setCatchupTsPlaylists({...saved, playlistId});
    } catch (_) {}
    return true;
  }

  static bool isHls(CatchupSession s) =>
      s.live.catchupKind == CatchupKind.xc &&
      (Uri.tryParse(s.channel.url)?.path.endsWith('.m3u8') ?? false);

  static const backBuffer = Duration(seconds: 30);

  static bool seekInMemory(Duration position, Duration target, int? aheadMs) {
    if (aheadMs == null) return true;
    if (target >= position) {
      return target - position <=
          Duration(milliseconds: aheadMs) - const Duration(seconds: 1);
    }
    return position - target <= backBuffer - const Duration(seconds: 2);
  }

  static bool isArchiveLink(String url) =>
      Uri.tryParse(url)?.path.toLowerCase().contains('timeshift') ?? false;

  static String extOf(CatchupSession s) {
    final path = Uri.tryParse(s.channel.url)?.path ?? '';
    final dot = path.lastIndexOf('.');
    return dot < 0 || dot < path.lastIndexOf('/') ? '-' : path.substring(dot);
  }
}
