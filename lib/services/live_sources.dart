import 'dart:async';

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../widgets/live_source_drawer.dart';
import 'dispatcharr.dart';
import 'playback_service.dart' show ServerHold;
import 'playlist_manager.dart';
import 'tuliprox.dart';

typedef LiveSourceRow = (Channel, LiveSourceEntry);

Future<({List<LiveSourceRow> rows, bool canAdd})> liveSourceRows(
    PlaylistManager manager, Channel playing) async {
  final list = await _liveSourceRows(manager, playing);
  await Tuliprox.instance.joinableSettled(playing);

  final joins = _tuliproxJoinRows(manager, playing);

  final split = _tuliproxSplitRow(playing);
  if ((joins.isEmpty && split == null) || list.rows.isEmpty) return list;
  return (
    rows: [
      list.rows.first,
      if (split != null) split,
      ...joins,
      ...list.rows.skip(1)
    ],
    canAdd: list.canAdd
  );
}

LiveSourceRow? _tuliproxSplitRow(Channel playing) {
  if (!Tuliprox.instance.canSplit(playing)) return null;
  final row = Channel(
    id: playing.id,
    rawId: playing.rawId,
    playlistId: playing.playlistId,
    name: tr('Your own connection'),
    group: playing.group,
    url: '${playing.url}${Tuliprox.splitMark}',
    logoUrl: playing.logoUrl,
    httpHeaders: playing.httpHeaders,
  );
  return (
    row,
    LiveSourceEntry(
      channel: row,
      playlist:
          ['Tuliprox', tr('Uses one more provider connection')].join(' · '),
      current: false,
    )
  );
}

Future<({List<LiveSourceRow> rows, bool canAdd})> _liveSourceRows(
    PlaylistManager manager, Channel playing) async {
  final sources = manager.liveSourcesFor(playing);
  final app = <LiveSourceRow>[
    for (final c in sources)
      (
        c,
        LiveSourceEntry(
          channel: c,

          playlist: [
            manager.playlistNameFor(c.playlistId).trim(),
            if (manager.isEditorFallback(sources.first, c)) tr('Fallback'),
          ].where((s) => s.isNotEmpty).join(' · '),

          current: Tuliprox.sameStream(c.url, playing.url),

          quality: manager.measuredOf(c)?.label,
        )
      ),
  ];
  var canAdd = !manager.activeViewerRestricted;
  if (app.isEmpty) return (rows: app, canAdd: canAdd);

  final mode = Dispatcharr.instance.sources;

  final tuliprox = mode == DispatcharrSources.vesper
      ? null
      : await _tuliproxRows(app, playing, mode);
  if (tuliprox != null) {
    return (
      rows: tuliprox,
      canAdd: mode == DispatcharrSources.only ? false : canAdd
    );
  }
  final merged = mode == DispatcharrSources.vesper
      ? null
      : await Dispatcharr.instance.streamsFor(app.first.$1);
  if (merged == null) return (rows: app, canAdd: canAdd);
  final own = app.first.$1;
  final server = Dispatcharr.instance.login.value?.server ?? '';
  final key = Dispatcharr.instance.login.value?.apiKey;

  final format = dispatcharrOutputFormat(own.url);

  final onChannel = playing.url == own.url;
  final active =
      onChannel ? await Dispatcharr.instance.activeStreamOf(own) : null;
  final streams = <LiveSourceRow>[];
  for (final s in merged.streams) {

    final redirect = merged.redirects.contains(s.id);
    final direct = redirect ? s.url : null;
    final url = direct ??
        DispatcharrApi.streamUrl(server, s.hash,
            format: format, skipRedirect: redirect);
    if (redirect) {
      debugPrint('Dispatcharr: stream ${s.id} is on Redirect, plays '
          '${direct != null ? 'from ${Dispatcharr.hostOf(direct)}' : 'proxied (skip_redirect)'}');
    }
    Dispatcharr.instance.notePick(url, own, s.id);
    if (app.any((r) => r.$1.url == url)) continue;
    final c = Channel(
      id: own.id,
      rawId: own.rawId,
      playlistId: own.playlistId,
      name: s.name.isEmpty ? own.name : s.name,
      group: own.group,
      url: url,
      logoUrl: own.logoUrl,

      httpHeaders: {
        ...own.httpHeaders,
        if (direct == null && key != null && key.isNotEmpty) 'X-API-Key': key,
      },
    );
    streams.add((
      c,
      LiveSourceEntry(
        channel: c,
        playlist: [
          'Dispatcharr',
          if (merged.accounts[s.accountId] case final a?) a,
        ].join(' · '),
        current: url == playing.url || (onChannel && s.id == active),
        quality: s.quality,
      )
    ));
  }

  final first = app.first.$2;
  final ownRow = (
    own,
    LiveSourceEntry(
      channel: own,
      playlist: [first.playlist, tr('Automatic')]
          .where((s) => s.isNotEmpty)
          .join(' · '),
      current: first.current,
    )
  );
  final rows = arrangeDispatcharrSources(
      mode, [ownRow, ...app.skip(1)], streams, (r) => r.$2.current);

  if (mode == DispatcharrSources.only) canAdd = false;
  return (rows: rows, canAdd: canAdd);
}

Future<List<LiveSourceRow>?> _tuliproxRows(
    List<LiveSourceRow> app, Channel playing, DispatcharrSources mode) async {
  final own = app.first.$1;
  if (Tuliprox.instance.refOf(own) == null ||
      !Tuliprox.sameStream(playing.url, own.url)) {
    return null;
  }

  final group = await Tuliprox.instance.groupFor(playing);
  if (group == null || group.members.length < 2) return null;
  final first = app.first.$2;
  final rows = <LiveSourceRow>[
    (
      own,
      LiveSourceEntry(
        channel: own,
        playlist: [first.playlist, tr('Automatic')]
            .where((s) => s.isNotEmpty)
            .join(' · '),
        current: first.current,
      )
    ),
  ];
  var n = 0;
  for (final m in group.members) {
    n++;
    final c = Channel(
      id: own.id,
      rawId: own.rawId,
      playlistId: own.playlistId,
      name: m.title.isEmpty ? own.name : m.title,
      group: own.group,
      url: Tuliprox.instance.notePick(own, group.uid, m, player: group.player),
      logoUrl: own.logoUrl,
      httpHeaders: own.httpHeaders,
    );
    rows.add((
      c,
      LiveSourceEntry(
        channel: c,

        playlist: [
          'Tuliprox',
          if (m.input.isNotEmpty)
            m.input
          else if (group.player != null)
            tr('Source {n}', {'n': '$n'}),
        ].join(' · '),
        current: m.vid == group.currentVid,
        quality: tuliproxMemberLabel(m),
      )
    ));
  }

  return arrangeDispatcharrSources(mode, [rows.first, ...app.skip(1)],
      rows.skip(1).toList(), (r) => r.$2.current);
}

List<LiveSourceRow> _tuliproxJoinRows(
    PlaylistManager manager, Channel playing) {
  final joinable = Tuliprox.instance.joinableFor(playing);
  final ref = Tuliprox.instance.refOf(playing);
  if (joinable.isEmpty || ref == null) return const [];
  final wanted = {for (final j in joinable) j.virtualId};
  final seen = <int>{};
  final rows = <LiveSourceRow>[];
  for (final c in manager.visibleChannels(category: 'tv')) {

    final last = c.url.substring(c.url.lastIndexOf('/') + 1);
    final dot = last.indexOf('.');
    final id = int.tryParse(dot < 0 ? last : last.substring(0, dot));
    if (id == null || !wanted.contains(id) || c.url == playing.url) continue;
    final r = Tuliprox.instance.refOf(c);
    if (r == null || r.username != ref.username || !seen.add(r.id)) continue;
    final row = c.copyWith(url: '${c.url}${Tuliprox.joinMark}');
    rows.add((
      row,
      LiveSourceEntry(
        channel: row,
        playlist: ['Tuliprox', tr('Playing now on the server')].join(' · '),
        current: false,
      )
    ));
    if (rows.length >= 12) break;
  }
  return rows;
}

Future<String?> playPickedLiveSource(
    Channel playing, Channel source, Future<void> Function(Channel source) play,
    {Future<void> Function(Channel channel)? playChannel,
    void Function(String? name)? onServerSwitch,
    Future<void> Function(Duration after, String name, ServerHold hold)?
        reconnect}) async {

  if (Tuliprox.instance.isJoin(source)) {
    await (playChannel ?? play)(Tuliprox.instance.joinTarget(source));
    return null;
  }

  if (Tuliprox.instance.isSplit(source)) {
    try {
      final url = await Tuliprox.instance.split(playing);
      await play(playing.copyWith(url: url));
      return tr(
          'On your own connection now. Pick a source in Sources to switch just for you.');
    } catch (e) {
      debugPrint('Tuliprox: split refused ($e)');
      return tuliproxSplitRefusalText(e);
    }
  }

  if (Tuliprox.instance.isPick(source)) {
    try {
      final name = await Tuliprox.instance.switchTo(source) ?? source.name;

      onServerSwitch?.call(name);
      return tr('Changing source to {stream}…', {'stream': name});
    } catch (e) {
      debugPrint('Tuliprox: switch refused ($e)');

      if (tuliproxSwitchReopened(e)) onServerSwitch?.call(null);
      return tuliproxRefusalText(e,
          canSplit: Tuliprox.instance.canSplit(playing));
    }
  }
  final channel = await Dispatcharr.instance.switchChannelTo(source);
  if (channel == null) {
    await play(source);
    return null;
  }
  if (playing.url != channel.url) {
    await play(channel);
  } else if (reconnect != null) {
    unawaited(() async {
      final after = await Dispatcharr.instance.reconnectDelay();
      await reconnect(after, source.name, Dispatcharr.instance.holdChannel);
    }());
  }
  return tr(
      'Dispatcharr switched the channel to {stream}.', {'stream': source.name});
}
