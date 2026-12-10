// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/music/music_library.dart';
import '../../services/music/music_models.dart';
import '../../services/music/music_player.dart';
import '../../services/music/music_video.dart';
import '../../services/music/spotify_import.dart';
import '../../services/play_on_tv/play_on_tv.dart';
import '../../services/play_on_tv/play_on_tv_music.dart';
import '../../services/music/ytm_client.dart' show MusicUnavailable;
import '../../widgets/glass_menu.dart';
import '../../widgets/hold_to_activate.dart';
import '../../widgets/mode_button.dart';
import '../../widgets/play_on_tv_sheet.dart';
import '../../widgets/top_notice_overlay.dart';
import '../../widgets/tv_dialog_option.dart';
import '../../widgets/tv_text_field_gate.dart';
import '../settings/phone_link_screen.dart';
import 'music_page_screen.dart';
import 'music_video_screen.dart';
import 'music_widgets.dart' show musicUnavailableText;

Widget _option(String label, IconData icon, VoidCallback onPressed,
        {bool autofocus = false, Key? key}) =>
    TvDialogOption(
      key: key,
      autofocus: autofocus,
      onPressed: onPressed,
      child: Row(children: [
        Icon(icon, size: 22),
        const SizedBox(width: 14),
        Expanded(child: Text(label)),
      ]),
    );

/// A phone with V-Musik sends music to a TV (Play on TV): its own, or an
/// iPhone's from a V-Musik server added in Media Hub.
bool get musicCanPlayOnTv => PlayOnTv.canSend && playOnTvMusicHere();

/// Now playing's Play on TV: the queue as it is, from where the song is;
/// the phone pauses once the TV plays.
Future<void> sendMusicQueueToTv(BuildContext context) async {
  final player = MusicPlayer.instance;
  final song = player.current;
  if (song == null) return;
  final answer = await showPlayOnTvSheet(context,
      PlayOnTvMusicItems.queue(player.queue, player.index, player.from),
      // Asked when sending: the song plays on while the TV is picked.
      positionNow: () =>
          player.current == song ? player.position.inMilliseconds : 0);
  if (answer?.result == PlayOnTvResult.playing) await player.pause();
}

/// Hold OK / long press on a song: everything a music app does with one.
/// [queueIndex]: the song's place in Up next; [playlistId]: the viewer's
/// playlist it's in; [inHistory]: from History.
Future<void> showSongMenu(BuildContext context, MusicTrack song,
    {int? queueIndex, String? playlistId, bool inHistory = false}) async {
  final player = MusicPlayer.instance;
  final library = MusicLibrary.instance;
  final liked = library?.isLiked(song.videoId) ?? false;
  final artist = song.artists.where((a) => a.id != null).firstOrNull;
  // Only a video already known (a music video, its YouTube Music pair, or
  // found for Now playing): the menu never waits on a lookup. Never for
  // kids profiles.
  final video = MusicVideos.instance.known(song);
  final choice = await showGlassMenu<String>(
    context: context,
    builder: (context) => SwallowHeldActivate(
      child: GlassMenuDialog(
        maxWidth: 440,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (song.artistLine.isNotEmpty)
              Text(song.artistLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: Colors.white60)),
          ],
        ),
        children: [
          if (queueIndex == null || queueIndex != player.index) ...[
            _option(tr('Play next'), Icons.playlist_play,
                () => Navigator.of(context).pop('next'),
                autofocus: true),
            if (queueIndex == null)
              _option(tr('Add to queue'), Icons.queue_music,
                  () => Navigator.of(context).pop('queue')),
          ],
          _option(tr('Start radio'), Icons.radio,
              () => Navigator.of(context).pop('radio'),
              autofocus: queueIndex != null && queueIndex == player.index),
          if (video != null)
            _option(tr('Watch the video'), Icons.smart_display_outlined,
                () => Navigator.of(context).pop('video')),
          if (musicCanPlayOnTv)
            _option(tr('Play on TV'), Icons.cast,
                () => Navigator.of(context).pop('tv')),
          if (library != null) ...[
            _option(
                liked ? tr('Remove from Liked songs') : tr('Like'),
                liked ? Icons.favorite : Icons.favorite_border,
                () => Navigator.of(context).pop('like')),
            _option(tr('Add to playlist…'), Icons.playlist_add,
                () => Navigator.of(context).pop('playlist')),
          ],
          if (song.albumId != null)
            _option(tr('Go to album'), Icons.album,
                () => Navigator.of(context).pop('album')),
          if (artist != null)
            _option(tr('Go to artist'), Icons.person,
                () => Navigator.of(context).pop('artist')),
          if (queueIndex != null && queueIndex != player.index)
            _option(tr('Remove from queue'), Icons.remove_circle_outline,
                () => Navigator.of(context).pop('unqueue')),
          if (playlistId != null)
            _option(tr('Remove from this playlist'), Icons.playlist_remove,
                () => Navigator.of(context).pop('unlist')),
          if (inHistory)
            _option(tr('Remove from history'), Icons.history_toggle_off,
                () => Navigator.of(context).pop('unplay')),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'next':
      await player.playNext(song);
      TopNotice.show(tr('{title} plays next', {'title': song.title}),
          duration: const Duration(seconds: 3));
    case 'queue':
      await player.addToQueue(song);
      TopNotice.show(tr('Added to the queue'),
          duration: const Duration(seconds: 3));
    case 'radio':
      await player.playSong(song,
          from: tr('{title} radio', {'title': song.title}));
    case 'video':
      await watchMusicVideo(context, song);
    case 'tv':
      if (queueIndex != null && queueIndex == player.index) {
        await sendMusicQueueToTv(context);
      } else {
        await showPlayOnTvSheet(context, PlayOnTvMusicItems.song(song));
      }
    case 'like':
      await library?.setLiked(song, !liked);
    case 'playlist':
      await showAddToPlaylist(context, [song]);
    case 'album':
      await openMusicPage(
          context,
          MusicCollection(
              id: song.albumId!,
              kind: MusicCollectionKind.album,
              title: song.album ?? ''));
    case 'artist':
      await openMusicPage(
          context,
          MusicCollection(
              id: artist!.id!,
              kind: MusicCollectionKind.artist,
              title: artist.name));
    case 'unqueue':
      await player.removeAt(queueIndex!);
    case 'unlist':
      await library?.removeFromPlaylist(playlistId!, song.videoId);
    case 'unplay':
      await library?.forgetPlays(song.videoId);
  }
}

/// Picks one of the viewer's playlists (or a new one) for [songs].
Future<void> showAddToPlaylist(
    BuildContext context, List<MusicTrack> songs) async {
  final library = MusicLibrary.instance;
  if (library == null || songs.isEmpty) return;
  final lists = library.playlists;
  final choice = await showGlassMenu<String>(
    context: context,
    builder: (context) => GlassMenuDialog(
      maxWidth: 440,
      title: Text(tr('Add to playlist')),
      children: [
        _option(
            tr('New playlist…'), Icons.add, () => Navigator.of(context).pop(''),
            autofocus: true),
        for (final p in lists)
          _option(
              p.name, Icons.queue_music, () => Navigator.of(context).pop(p.id),
              key: ValueKey('music-add-${p.id}')),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice.isEmpty) {
    final name = await askMusicName(context,
        title: tr('New playlist'), label: tr('Playlist name'));
    if (name == null || name.isEmpty) return;
    await library.createPlaylist(name, songs: songs);
    TopNotice.show(tr('Added to {name}', {'name': name}),
        duration: const Duration(seconds: 3));
    return;
  }
  await library.addToPlaylist(choice, songs);
  final name = library.playlist(choice)?.name ?? '';
  TopNotice.show(tr('Added to {name}', {'name': name}),
      duration: const Duration(seconds: 3));
}

/// A name (new playlist, rename): null = cancelled.
Future<String?> askMusicName(BuildContext context,
    {required String title, required String label, String initial = ''}) async {
  final controller = TextEditingController(text: initial);
  final entered = await showGlassMenu<String>(
    context: context,
    builder: (context) => GlassMenuDialog(
      title: Text(title),
      content: FocusNodeOwner(
        builder: (context, node) => TvTextFieldGate(
          focusNode: node,
          builder: (context, readOnly) => TextField(
            controller: controller,
            focusNode: node,
            readOnly: readOnly,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: label),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
        ),
      ),
      actions: [
        ModeButton(
          label: tr('Cancel'),
          selected: false,
          onTap: () => Navigator.of(context).pop(),
        ),
        ModeButton(
          label: tr('Save'),
          selected: false,
          onTap: () => Navigator.of(context).pop(controller.text),
        ),
      ],
    ),
  );
  // The menu still draws the field while it closes.
  Future.delayed(const Duration(seconds: 1), controller.dispose);
  return entered?.trim();
}

/// Library > Import from Spotify: a public playlist's / album's link (typed,
/// pasted, or sent from the phone on a TV), its songs found on YouTube
/// Music, saved as the viewer's playlist (owner: "Spotify import only").
Future<void> importFromSpotify(BuildContext context, {required bool tv}) async {
  String? link;
  if (tv) {
    final how = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 460,
        title: Text(tr('Import from Spotify')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
                tr('A public Spotify playlist or album: its songs are found on YouTube Music and saved as your playlist.'),
                style: const TextStyle(fontSize: 14, color: Colors.white70)),
          ),
          _option(tr('Send the link from your phone'), Icons.qr_code,
              () => Navigator.of(context).pop('phone'),
              autofocus: true),
          _option(tr('Type the link'), Icons.keyboard,
              () => Navigator.of(context).pop('type')),
        ],
      ),
    );
    if (how == null || !context.mounted) return;
    link = how == 'phone'
        ? await PhoneLinkScreen.open(context, title: tr('Spotify link'))
        : await askMusicName(context,
            title: tr('Import from Spotify'),
            label: tr('Spotify playlist or album link'));
  } else {
    link = await askMusicName(context,
        title: tr('Import from Spotify'),
        label: tr('Spotify playlist or album link'));
  }
  if (link == null || link.trim().isEmpty || !context.mounted) return;
  final parsed = SpotifyImporter.parseLink(link);
  if (parsed == null) {
    TopNotice.show(tr("That isn't a Spotify playlist or album link."));
    return;
  }
  final progress = ValueNotifier<String>(tr('Reading the playlist…'));
  final importer = SpotifyImporter();
  // The progress dialog is closed by its route, whatever happens: a blind
  // pop() after the awaits was skipped by any error but SpotifyUnavailable
  // (the dialog stayed, nothing closed it) and hit the wrong route when
  // another page opened meanwhile (alpha 1195 review; the same rule as
  // runBehindProgressPage, catalog_sync_screen.dart). showGlassMenu's look,
  // with a route kept by reference.
  final navigator = Navigator.of(context, rootNavigator: true);
  final frost = GlassFrost.capture(context);
  final progressRoute = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black38,
    builder: (context) => frost.scope(PopScope(
      canPop: false,
      child: GlassMenuDialog(
        maxWidth: 420,
        title: Text(tr('Import from Spotify')),
        content: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: 18),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: progress,
                builder: (context, text, _) =>
                    Text(text, style: const TextStyle(fontSize: 16)),
              ),
            ),
          ]),
        ),
      ),
    )),
  );
  final dialog = frost.during(navigator.push(progressRoute));
  SpotifyImport? result;
  String? failed;
  String? message;
  try {
    final list = await importer.read(parsed.kind, parsed.id);
    progress.value = tr('Finding songs: {done} of {total}',
        {'done': '0', 'total': '${list.songs.length}'});
    result = await importer.match(list,
        progress: (done, total) => progress.value = tr(
            'Finding songs: {done} of {total}',
            {'done': '$done', 'total': '$total'}));
    if (result.found.isNotEmpty) {
      await MusicLibrary.instance
          ?.createPlaylist(result.name, songs: result.found, source: list.link);
    }
  } on SpotifyUnavailable catch (e) {
    failed = e.why;
  } on MusicUnavailable catch (e) {
    failed = e.why;
    message = musicUnavailableText();
  } catch (e) {
    failed = '$e';
    message = tr('Something went wrong: {p}', {'p': '${e.runtimeType}'});
  } finally {
    if (navigator.mounted && progressRoute.isActive) {
      if (progressRoute.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(progressRoute);
      }
    }
  }
  await dialog;
  progress.dispose();
  if (failed != null || result == null) {
    debugPrint('Music: Spotify import failed: $failed');
    TopNotice.show(message ??
        tr("Couldn't read that Spotify link. Is the playlist public?"));
    return;
  }
  final total = result.found.length + result.missing.length;
  final found = tr('{name}: {found} of {total} songs found', {
    'name': result.name,
    'found': '${result.found.length}',
    'total': '$total',
  });
  // Spotify's embed page lists 100 songs at most (2026-12-04).
  TopNotice.show(
      total >= 100 && parsed.kind == 'playlist'
          ? '$found. ${tr("Spotify shows a playlist's first 100 songs: the rest weren't imported.")}'
          : found,
      duration: const Duration(seconds: 8));
  final made = MusicLibrary.instance?.playlists.firstOrNull;
  if (made != null && result.found.isNotEmpty && context.mounted) {
    await openMusicLocal(context, MusicLocalKind.playlist, playlistId: made.id);
  }
}
