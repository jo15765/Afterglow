import 'dart:async';
import 'dart:io';
import 'package:url_launcher/url_launcher.dart';
import '../models/youtube_embed.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/media_file_info.dart';
import '../services/music/music_player.dart';
import '../services/desktop_mini_player.dart';
import '../services/playback_service.dart';
import 'youtube_player_screen.dart';
import '../utils/desktop_platform.dart';

Future<void> playYouTubeVideo(BuildContext context, String id, String title,
    {MediaFileInfo? mediaFileInfo}) async {
  // Linux has no web view plugin: the browser plays it.
  if (Platform.isLinux || (!Platform.isAndroid && !usesMediaKit)) {
    await launchUrl(YouTubeEmbedDocument(id).externalUrl,
        mode: LaunchMode.externalApplication);
    return;
  }
  // V-Musik: never music and a video together.
  if (MusicPlayer.supported || MusicPlayer.serverOnly) {
    unawaited(MusicPlayer.instance.pauseForVideo());
  }
  if (usesMediaKit) {
    await DesktopMiniPlayer.instance.controller?.player.pause();
  } else {
    await context.read<PlaybackService?>()?.controller?.pause();
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => YouTubePlayerScreen(
          videoId: id, title: title, mediaFileInfo: mediaFileInfo)));
}
