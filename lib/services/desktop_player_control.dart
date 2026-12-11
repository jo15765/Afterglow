import 'package:media_kit/media_kit.dart';

import '../models/channel.dart';
import 'archive_playback_sources.dart';
import 'desktop_mini_player.dart';

abstract class DesktopPlayerControl {

  static final List<DesktopPlayerControl> _screens = [];

  static void register(DesktopPlayerControl c) {
    _screens.remove(c);
    _screens.add(c);
  }

  static void unregister(DesktopPlayerControl c) => _screens.remove(c);

  static DesktopPlayerControl? get current {
    if (_screens.isNotEmpty) return _screens.last;
    final mini = DesktopMiniPlayer.instance;
    return mini.channel.value != null && mini.player != null
        ? _MiniControl(mini)
        : null;
  }

  Channel get channel;
  Player get player;
  bool get fullScreen;
  bool get inCatchup;

  Channel? get nextEpisode;
  Channel? get previousEpisode;

  ArchivePlaybackSources? get sources;

  String get playingId => channel.id;

  Future<void> pause() => player.pause();
  Future<void> resume() => player.play();
  Future<void> stop();

  Future<void> seekBy(Duration amount);

  Future<bool> catchupFrom(DateTime at);
  Future<void> backToLive();

  Future<void> playOther(Channel channel);

  Future<void> replaceStream(Channel replacement);
}

class _MiniControl extends DesktopPlayerControl {
  _MiniControl(this.mini);
  final DesktopMiniPlayer mini;

  @override
  Channel get channel => mini.channel.value!;
  @override
  Player get player => mini.player!;
  @override
  bool get fullScreen => false;
  @override
  bool get inCatchup => false;
  @override
  Channel? get nextEpisode => null;
  @override
  Channel? get previousEpisode => null;
  @override
  ArchivePlaybackSources? get sources => null;

  @override
  Future<void> stop() async => mini.clear();

  @override
  Future<void> seekBy(Duration amount) async {
    final target = player.state.position + amount;
    await player.seek(target < Duration.zero ? Duration.zero : target);
  }

  @override
  Future<bool> catchupFrom(DateTime at) async => false;

  @override
  Future<void> backToLive() async {}

  @override
  Future<void> playOther(Channel channel) async => mini.play(channel);

  @override
  Future<void> replaceStream(Channel replacement) async =>
      mini.play(replacement);
}
