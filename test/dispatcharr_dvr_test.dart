import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/models/m3u_group.dart';
import 'package:nox_iptv/screens/recordings_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/dispatcharr.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/programme_reminders.dart';
import 'package:nox_iptv/services/recording_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/programme_actions.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

/// Dispatcharr's DVR ("Record on the server" for a channel of the viewer's
/// Dispatcharr, its recordings in Recordings). Answers shaped like a real
/// Dispatcharr 0.34.1: recorded from the PC's throwaway test server
/// (vespertv-dispatcharr-dvr) on 2026-12-03.
const _server = 'http://10.0.0.5:9191';
const _uuid = 'e61e5685-bf5d-4c33-b9de-382300f36189';
const _key = 'test-key';

http.Response _json(Object? body, [int status = 200]) =>
    http.Response(body == null ? '' : jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

Channel _ch(String url, {String id = '1', String playlist = 'p1'}) => Channel(
    id: '$playlist::$id',
    rawId: id,
    playlistId: playlist,
    name: 'VesperTV DVR test',
    group: 'News',
    url: url);

Map<String, Object?> _me({int level = 1, String? dvr}) => {
      'id': 2,
      'username': 'vrecorder',
      'user_level': level,
      'channel_profiles': [],
      'custom_properties': {if (dvr != null) 'dvr_access': dvr},
    };

/// Recordings as 0.34.1 lists them: one recording now, one finished, one
/// interrupted, two airings a series rule scheduled, one that never ran.
List<Map<String, Object?>> _recordings(DateTime now) {
  String t(Duration d) => now.add(d).toUtc().toIso8601String();
  return [
    {
      'id': 1,
      'start_time': t(const Duration(hours: -2)),
      'end_time': t(const Duration(hours: -1, minutes: -50)),
      'task_id': 'dvr-recording-1',
      'custom_properties': {
        'status': 'completed',
        'program': {
          'title': 'VesperTV DVR check',
          'tvg_id': 'vesper.test',
          'start_time': t(const Duration(hours: -2)),
          'end_time': t(const Duration(hours: -1, minutes: -50)),
        },
        'file_url': '/api/channels/recordings/1/file/',
        'bytes_written': 21094728,
        'remux_success': true,
      },
      'channel': 1,
    },
    {
      'id': 2,
      'start_time': t(const Duration(minutes: -5)),
      'end_time': t(const Duration(minutes: 5)),
      'custom_properties': {
        'status': 'recording',
        'program': {'title': 'Live now', 'tvg_id': 'vesper.test'},
        'file_url': '/api/channels/recordings/2/hls/index.m3u8',
      },
      'channel': 1,
    },
    {
      'id': 3,
      'start_time': t(const Duration(hours: 1)),
      'end_time': t(const Duration(hours: 1, minutes: 10)),
      'custom_properties': {
        'season': 1,
        'episode': 7,
        'program': {
          'id': 44,
          'title': 'VesperTV Test Show',
          'sub_title': 'Episode 7',
          'tvg_id': 'vesper.test',
          'epg_source_id': 1,
        },
      },
      'channel': 1,
    },
    {
      'id': 4,
      'start_time': t(const Duration(hours: 2)),
      'end_time': t(const Duration(hours: 2, minutes: 10)),
      'custom_properties': {
        'program': {
          'title': 'VesperTV Test Show',
          'sub_title': 'Episode 9',
          'tvg_id': 'vesper.test',
        },
      },
      'channel': 1,
    },
    {
      'id': 5,
      'start_time': t(const Duration(hours: -5)),
      'end_time': t(const Duration(hours: -4)),
      'custom_properties': {
        'status': 'interrupted',
        'program': {'title': 'Cut short', 'tvg_id': 'vesper.test'},
        'bytes_written': 5000000,
      },
      'channel': 1,
    },
    {
      'id': 6,
      'start_time': t(const Duration(hours: -8)),
      'end_time': t(const Duration(hours: -7)),
      'custom_properties': {
        'program': {'title': 'Never ran'},
      },
      'channel': 1,
    },
  ];
}

const _rules = {
  'rules': [
    {
      'mode': 'new',
      'title': 'VesperTV Test Show',
      'tvg_id': 'vesper.test',
      'channel_id': 1,
      'title_mode': 'exact',
      'description': '',
      'epg_source_id': 1,
      'description_mode': 'contains',
    }
  ]
};

/// A fake Dispatcharr: [me] is users/me, [calls] what was asked.
class _Server {
  _Server({Map<String, Object?>? me, this.guide = true})
      : me = me ?? _me(dvr: 'manage');

  Map<String, Object?> me;
  bool guide;
  final calls = <String>[];
  final bodies = <String, Object?>{};
  final keys = <String?>[];
  DateTime now = DateTime.now();
  List<Map<String, Object?>>? recordings;
  http.Response Function(http.Request)? onCreate;

  /// Dispatcharr's System Settings time zone.
  String zone = 'America/Toronto';

  /// What POST recurring-rules makes: these recordings (server times).
  List<Map<String, Object?>> Function(Map body)? weeklyMakes;
  final weekly = <Map<String, Object?>>[];

  DispatcharrApi api() => DispatcharrApi(client: MockClient((req) async {
        final path = req.url.path;
        final call = '${req.method} $path'
            '${req.url.hasQuery ? '?${req.url.query}' : ''}';
        calls.add(call);
        keys.add(req.headers['X-API-Key']);
        if (req.body.isNotEmpty) bodies[call] = jsonDecode(req.body);
        switch (call) {
          case 'GET /api/accounts/users/me/':
            return _json(me);
          case 'GET /api/channels/channels/1/':
            return _json({
              'id': 1,
              'name': 'VesperTV DVR test',
              'uuid': _uuid,
              'epg_data_id': guide ? 1 : null,
              'effective_name': 'VesperTV DVR test',
              'effective_epg_data_id': guide ? 1 : null,
            });
          case 'GET /api/epg/epgdata/1/':
            return _json({
              'id': 1,
              'tvg_id': 'vesper.test',
              'name': 'VesperTV DVR test',
              'epg_source': 1,
            });
          case 'POST /api/channels/channels/by-uuids/':
            return _json([
              {'id': 1, 'uuid': _uuid}
            ]);
          case 'POST /api/channels/recordings/':
            final made = onCreate?.call(req);
            if (made != null) return made;
            final body = jsonDecode(req.body) as Map;
            return _json({'id': 7, 'task_id': 'dvr-recording-7', ...body}, 201);
          case 'GET /api/channels/recordings/':
            return _json(recordings ?? _recordings(now));
          case 'GET /api/core/settings/':
            return _json([
              {
                'id': 16,
                'key': 'system_settings',
                'name': 'System Settings',
                'value': {'time_zone': zone, 'preferred_region': 'us'},
              },
              {
                'id': 7,
                'key': 'proxy_settings',
                'name': 'Proxy Settings',
                'value': {'new_client_behind_seconds': 5},
              },
            ]);
          case 'GET /api/channels/recurring-rules/':
            if (me['user_level'] != 10 &&
                (me['custom_properties'] as Map)['dvr_access'] != 'manage') {
              return _json({'detail': 'You do not have permission.'}, 403);
            }
            return _json(weekly);
          case 'POST /api/channels/recurring-rules/':
            final body = jsonDecode(req.body) as Map;
            final rule = <String, Object?>{
              'id': 1,
              ...body,
              'created_at': '2026-12-03T20:44:12Z',
              'updated_at': '2026-12-03T20:44:12Z',
            };
            weekly.add(rule);
            recordings = [
              ...(recordings ?? _recordings(now)),
              ...?weeklyMakes?.call(body),
            ];
            return _json(rule, 201);
          case 'GET /api/channels/series-rules/':
            return _json(_rules);
          case 'POST /api/channels/series-rules/':
            return _json({'success': true, ..._rules});
          case 'POST /api/channels/series-rules/evaluate/':
            return _json({
              'success': true,
              'scheduled': 25,
              'details': [
                {'tvg_id': 'vesper.test', 'status': 'ok', 'created': 25}
              ]
            });
        }
        if (req.method == 'DELETE') return _json(null, 204);
        if (call.endsWith('/stop/')) {
          return _json({'success': true, 'status': 'stopped'});
        }
        return _json({'detail': 'Not found.'}, 404);
      }));
}

void _signIn(_Server s) {
  final d = Dispatcharr.instance;
  d.api = s.api();
  d.login.value = const DispatcharrLogin(
      server: _server, apiKey: _key, username: 'vrecorder');
}

Future<void> _signOut() async {
  Dispatcharr.instance.login.value = null;
  DispatcharrDvr.instance.resetForTest();
  Dispatcharr.instance.api = DispatcharrApi();
}

void main() {
  final xtream = _ch('$_server/live/vrecorder/xc/1.ts');
  final m3u = _ch('$_server/proxy/ts/stream/$_uuid', id: 'ch_1');
  final dvr = DispatcharrDvr.instance;

  tearDown(_signOut);

  group('DispatcharrDvrAccess.of (users/me)', () {
    test('admins manage, streamers have none', () {
      expect(
          DispatcharrDvrAccess.of(_me(level: 10)), DispatcharrDvrAccess.manage);
      expect(DispatcharrDvrAccess.of(_me(level: 0, dvr: 'manage')),
          DispatcharrDvrAccess.none);
    });

    test("a standard user views unless the admin said otherwise", () {
      expect(DispatcharrDvrAccess.of(_me()), DispatcharrDvrAccess.view);
      expect(DispatcharrDvrAccess.of(_me(dvr: 'manage')),
          DispatcharrDvrAccess.manage);
      expect(
          DispatcharrDvrAccess.of(_me(dvr: 'none')), DispatcharrDvrAccess.none);
      expect(
          DispatcharrDvrAccess.of(_me(dvr: 'odd')), DispatcharrDvrAccess.view);
    });
  });

  group('Record on the server', () {
    test('the menu learns once, then offers the rows at once', () async {
      final s = _Server();
      _signIn(s);
      expect(dvr.canRecordNow(xtream), isFalse);
      expect(dvr.needsWarm(xtream), isTrue);
      await dvr.warm(xtream);
      expect(dvr.canRecordNow(xtream), isTrue);
      expect(dvr.canRecordSeriesNow(xtream), isTrue);
      expect(dvr.needsWarm(xtream), isFalse);
      // Not a channel of this server: nothing.
      expect(dvr.canRecordNow(_ch('http://other.example.com/live/a/b/1.ts')),
          isFalse);
      expect(s.keys.toSet(), {_key});
    });

    test('a user who may only watch gets no rows', () async {
      final s = _Server(me: _me());
      _signIn(s);
      await dvr.warm(xtream);
      expect(dvr.canRecordNow(xtream), isFalse);
      expect(dvr.needsWarm(xtream), isFalse);
      await expectLater(
          dvr.recordOnce(xtream,
              title: 'X',
              start: DateTime.now().add(const Duration(minutes: 5)),
              end: DateTime.now().add(const Duration(minutes: 35))),
          throwsA(isA<DispatcharrDvrError>()
              .having((e) => e.code, 'code', 'forbidden')));
      expect(s.calls, isNot(contains('POST /api/channels/recordings/')));
    });

    test('sends the programme the way Dispatcharr\'s own guide does', () async {
      final s = _Server();
      _signIn(s);
      final start = DateTime.utc(2026, 12, 3, 20, 20);
      final end = DateTime.utc(2026, 12, 3, 20, 30);
      var changed = 0;
      void bump() => changed++;
      dvr.recordingsChanged.addListener(bump);
      addTearDown(() => dvr.recordingsChanged.removeListener(bump));
      final made = await dvr.recordOnce(xtream,
          title: 'VesperTV Test Show',
          start: start.toLocal(),
          end: end.toLocal(),
          description: 'Test episode 37.');
      expect(made?.id, 7);
      expect(changed, 1);
      expect(s.bodies['POST /api/channels/recordings/'], {
        'channel': 1,
        'start_time': '2026-12-03T20:20:00.000Z',
        'end_time': '2026-12-03T20:30:00.000Z',
        'custom_properties': {
          'program': {
            'title': 'VesperTV Test Show',
            'description': 'Test episode 37.',
            'tvg_id': 'vesper.test',
            'epg_source_id': 1,
            'start_time': '2026-12-03T20:20:00.000Z',
            'end_time': '2026-12-03T20:30:00.000Z',
          }
        },
      });
    });

    test('an M3U channel is found by its uuid first', () async {
      final s = _Server();
      _signIn(s);
      await dvr.recordOnce(m3u,
          title: 'A',
          start: DateTime.now().add(const Duration(minutes: 1)),
          end: DateTime.now().add(const Duration(minutes: 31)));
      expect(s.calls, contains('POST /api/channels/channels/by-uuids/'));
      expect((s.bodies['POST /api/channels/recordings/'] as Map)['channel'], 1);
    });

    test('the server\'s refusals say why', () async {
      final s = _Server();
      _signIn(s);
      s.onCreate = (_) => _json({
            'non_field_errors': ['End time must be in the future.']
          }, 400);
      final now = DateTime.now();
      Future<void> record() => dvr.recordOnce(xtream,
          title: 'A',
          start: now.subtract(const Duration(hours: 2)),
          end: now.subtract(const Duration(hours: 1)));
      await expectLater(
          record(),
          throwsA(isA<DispatcharrDvrError>()
              .having((e) => e.code, 'code', 'ended')));
      s.onCreate = (_) => _json(
          {'detail': 'You do not have permission to perform this action.'},
          403);
      await expectLater(
          record(),
          throwsA(isA<DispatcharrDvrError>()
              .having((e) => e.code, 'code', 'forbidden')));
      s.onCreate = (_) => _json('oops', 500);
      await expectLater(
          record(),
          throwsA(isA<DispatcharrDvrError>()
              .having((e) => e.code, 'code', 'refused')));
      expect(dispatcharrRecordingErrorText(DispatcharrDvrError('ended')),
          'This show has already ended or has no times in the guide.');
      expect(dispatcharrRecordingErrorText(DispatcharrDvrError('forbidden')),
          'This account may not record on the server.');
      expect(dispatcharrRecordingErrorText(StateError('x')),
          "The server didn't take the recording.");
    });
  });

  group('Record every episode on the server', () {
    test('a series rule on the server\'s guide channel, then matched',
        () async {
      final s = _Server();
      _signIn(s);
      final n = await dvr.recordSeries(xtream,
          title: 'VesperTV Test Show', newOnly: true);
      expect(n, 25);
      expect(s.bodies['POST /api/channels/series-rules/'], {
        'tvg_id': 'vesper.test',
        'title': 'VesperTV Test Show',
        'title_mode': 'exact',
        'mode': 'new',
        'channel_id': 1,
        'epg_source_id': 1,
      });
      expect(s.bodies['POST /api/channels/series-rules/evaluate/'],
          {'tvg_id': 'vesper.test'});
    });

    test('no guide on the server: said, and no rule', () async {
      final s = _Server(guide: false);
      _signIn(s);
      await dvr.warm(xtream);
      expect(dvr.canRecordNow(xtream), isTrue);
      expect(dvr.canRecordSeriesNow(xtream), isFalse);
      await expectLater(
          dvr.recordSeries(xtream, title: 'A'),
          throwsA(isA<DispatcharrDvrError>()
              .having((e) => e.code, 'code', 'no_guide')));
      expect(s.calls, isNot(contains('POST /api/channels/series-rules/')));
    });
  });

  group('Recordings', () {
    test('reads recordings, rules and channel names', () async {
      final s = _Server();
      _signIn(s);
      final at = await dvr.serverRecordings([xtream]);
      expect(at, isNotNull);
      expect(at!.access, DispatcharrDvrAccess.manage);
      expect(at.recordings.map((r) => r.id), [1, 2, 3, 4, 5, 6]);
      expect(at.channelNames, {1: 'VesperTV DVR test'});
      final now = s.now;
      final byId = {for (final r in at.recordings) r.id: r};
      expect(byId[1]!.finished, isTrue);
      expect(byId[1]!.bytes, 21094728);
      expect(byId[2]!.running, isTrue);
      expect(byId[3]!.upcoming(now), isTrue);
      expect(byId[3]!.subtitle, 'Episode 7');
      expect(byId[5]!.finished, isTrue);
      expect(byId[6]!.failed(now), isTrue);
      final rule = at.rules.single;
      expect(rule.newOnly, isTrue);
      expect(at.recordings.where(rule.covers).map((r) => r.id), [3, 4]);
    });

    test(
        'an account without the DVR: nothing listed, only why; '
        'no playlist there: nothing', () async {
      final none = _Server(me: _me(dvr: 'none'));
      _signIn(none);
      final at = await dvr.serverRecordings([xtream]);
      expect(at?.access, DispatcharrDvrAccess.none);
      expect(at?.recordings, isEmpty);
      expect(none.calls, isNot(contains('GET /api/channels/recordings/')));
      await _signOut();
      _signIn(_Server());
      expect(
          await dvr.serverRecordings(
              [_ch('http://other.example.com/live/a/b/1.ts')]),
          isNull);
    });

    test('plays with the API key: the file, or the HLS while it records',
        () async {
      final s = _Server();
      _signIn(s);
      final at = (await dvr.serverRecordings([xtream]))!;
      final done = dvr.recordingChannel(at, at.recordings[0]);
      expect(done.url, '$_server/api/channels/recordings/1/file/');
      expect(done.httpHeaders, {'X-API-Key': _key});
      expect(done.playlistId, 'p1');
      expect(done.isLive, isFalse);
      expect(done.name, 'VesperTV DVR check');
      final now = dvr.recordingChannel(at, at.recordings[1]);
      expect(now.url, '$_server/api/channels/recordings/2/hls/index.m3u8');
      // Stopped a moment ago: the file isn't made yet, the HLS still is.
      final justStopped = DispatcharrRecording.fromJson({
        'id': 8,
        'start_time': '2026-12-03T20:13:00Z',
        'end_time': '2026-12-03T20:16:00Z',
        'custom_properties': {'status': 'stopped'},
        'channel': 1,
      });
      expect(justStopped.finished, isTrue);
      expect(dvr.recordingChannel(at, justStopped).url,
          '$_server/api/channels/recordings/8/hls/index.m3u8');
    });

    test('delete, stop and stop a rule', () async {
      final s = _Server();
      _signIn(s);
      final at = (await dvr.serverRecordings([xtream]))!;
      await dvr.delete(at, at.recordings[2]);
      await dvr.stop(at, at.recordings[1]);
      await dvr.deleteRule(at, at.rules.single);
      expect(s.calls, contains('DELETE /api/channels/recordings/3/'));
      expect(s.calls, contains('POST /api/channels/recordings/2/stop/'));
      expect(
          s.calls,
          contains('DELETE /api/channels/series-rules/'
              '?tvg_id=vesper.test&title=VesperTV+Test+Show&epg_source_id=1'));
    });
  });

  group('the Recordings row on Apple TV / iPhone / computers', () {
    test('on once the account may watch and a playlist plays from it',
        () async {
      final s = _Server(me: _me());
      _signIn(s);
      await dvr.checkOnce([xtream]);
      expect(dvr.serverDvr.value, isTrue);
      s.calls.clear();
      await dvr.checkOnce([xtream]);
      expect(s.calls, isEmpty);
    });

    test('off without a playlist on that server, or without the DVR', () async {
      _signIn(_Server());
      await dvr.checkOnce([_ch('http://other.example.com/live/a/b/1.ts')]);
      expect(dvr.serverDvr.value, isFalse);
      await _signOut();
      _signIn(_Server(me: _me(level: 0)));
      await dvr.checkOnce([xtream]);
      expect(dvr.serverDvr.value, isFalse);
    });
  });

  group('ready / stopped early / failed notices', () {
    late List<String> told;
    void listen() => told.add(TopNotice.current.value?.text ?? '');
    setUp(() {
      told = [];
      TopNotice.current.value = null;
      TopNotice.current.addListener(listen);
    });
    tearDown(() {
      TopNotice.current.removeListener(listen);
      DispatcharrDvr.debugForeground = null;
    });

    Map<String, Object?> rec(int id, DateTime start, DateTime end,
            {String status = '', bool rule = false}) =>
        {
          'id': id,
          'start_time': start.toUtc().toIso8601String(),
          'end_time': end.toUtc().toIso8601String(),
          'custom_properties': {
            if (status.isNotEmpty) 'status': status,
            if (rule)
              'rule': {'id': 4, 'type': 'recurring', 'name': 'Weekly show'},
            'program': {'title': 'Weekly show'},
          },
          'channel': 1,
        };
    int lists(_Server s) =>
        s.calls.where((c) => c == 'GET /api/channels/recordings/').length;

    test('a weekly rule\'s recording: recording, then completed = one notice',
        () async {
      final s = _Server(me: _me()); // may only watch: still told
      _signIn(s);
      final now = DateTime.now();
      final start = now.subtract(const Duration(minutes: 5));
      final end = now.add(const Duration(minutes: 5));
      s.recordings = [rec(70, start, end, status: 'recording', rule: true)];
      await dvr.checkOnce([xtream]);
      expect(lists(s), 1);
      expect(told, isEmpty);
      s.recordings = [rec(70, start, end, status: 'completed', rule: true)];
      await dvr.checkRecordings(now: end.add(const Duration(minutes: 1)));
      expect(told, ['A recording on the Dispatcharr server is ready.']);
      // Told once.
      await dvr.checkRecordings(now: end.add(const Duration(minutes: 4)));
      expect(told, hasLength(1));
    });

    test('old finished ones at launch: no notice', () async {
      final s = _Server();
      _signIn(s);
      final now = DateTime.now();
      s.recordings = [
        rec(1, now.subtract(const Duration(days: 2)),
            now.subtract(const Duration(days: 2, minutes: -30)),
            status: 'completed'),
        rec(5, now.subtract(const Duration(hours: 5)),
            now.subtract(const Duration(hours: 4)),
            status: 'interrupted'),
        rec(6, now.subtract(const Duration(hours: 8)),
            now.subtract(const Duration(hours: 7))),
      ];
      await dvr.checkOnce([xtream]);
      await dvr.checkRecordings(now: now.add(const Duration(minutes: 3)));
      expect(told, isEmpty);
    });

    test('an account without the DVR: no looks at all', () async {
      final s = _Server(me: _me(dvr: 'none'));
      _signIn(s);
      await dvr.checkOnce([xtream]);
      await dvr.checkRecordings();
      expect(lists(s), 0);
    });

    test('asked here: told when it ends, not while it writes the file',
        () async {
      final s = _Server();
      _signIn(s);
      final start = DateTime.now().add(const Duration(minutes: 1));
      final end = start.add(const Duration(minutes: 10));
      s.recordings = [rec(9, start, end)];
      s.onCreate = (_) => _json(rec(9, start, end), 201);
      await dvr.recordOnce(xtream, title: 'A', start: start, end: end);
      await pumpEventQueue();
      s.recordings = [rec(9, start, end, status: 'recording')];
      await dvr.checkRecordings(now: end.add(const Duration(minutes: 2)));
      expect(told, isEmpty);
      s.recordings = [rec(9, start, end, status: 'completed')];
      await dvr.checkRecordings(now: end.add(const Duration(minutes: 3)));
      expect(told, ['A recording on the Dispatcharr server is ready.']);
    });

    test('stopped early, or never ran', () async {
      final s = _Server();
      _signIn(s);
      final now = DateTime.now();
      final end = now.add(const Duration(minutes: 1));
      s.recordings = [rec(11, now, end), rec(12, now, end)];
      await dvr.checkOnce([xtream]); // both start now: followed
      s.recordings = [
        rec(11, now, end, status: 'interrupted'),
        rec(12, now, end)
      ];
      await dvr.checkRecordings(now: now.add(const Duration(minutes: 5)));
      expect(told, [
        startsWith('A recording on the Dispatcharr server stopped early.'),
        'A recording on the Dispatcharr server failed.',
      ]);
    });
  });

  group('how often it looks', () {
    tearDown(() => DispatcharrDvr.debugForeground = null);

    int lists(_Server s) =>
        s.calls.where((c) => c == 'GET /api/channels/recordings/').length;
    Map<String, Object?> rec(int id, Duration from, Duration to,
            {String status = ''}) =>
        {
          'id': id,
          'start_time': DateTime.now().add(from).toUtc().toIso8601String(),
          'end_time': DateTime.now().add(to).toUtc().toIso8601String(),
          'custom_properties': {
            if (status.isNotEmpty) 'status': status,
            'program': {'title': 'A'},
          },
          'channel': 1,
        };

    testWidgets('nothing recording or coming: one look, then none',
        (tester) async {
      final s = _Server();
      _signIn(s);
      s.recordings = [
        rec(1, const Duration(days: -1), const Duration(hours: -23),
            status: 'completed')
      ];
      await dvr.checkOnce([xtream]);
      expect(lists(s), 1);
      await tester.pump(const Duration(hours: 2));
      expect(lists(s), 1);
      await _signOut();
    });

    testWidgets(
        'one recording: a look every 150 s while on screen, none off screen',
        (tester) async {
      final s = _Server();
      _signIn(s);
      s.recordings = [
        rec(2, const Duration(minutes: -5), const Duration(hours: 2),
            status: 'recording')
      ];
      await dvr.checkOnce([xtream]);
      expect(lists(s), 1);
      await tester.pump(DispatcharrDvr.pollEvery);
      await tester.pump();
      expect(lists(s), 2);
      await tester.pump(DispatcharrDvr.pollEvery);
      await tester.pump();
      expect(lists(s), 3);
      DispatcharrDvr.debugForeground = () => false;
      await tester.pump(DispatcharrDvr.pollEvery * 3);
      await tester.pump();
      expect(lists(s), 3);
      DispatcharrDvr.debugForeground = null;
      await tester.pump(DispatcharrDvr.pollEvery);
      await tester.pump();
      expect(lists(s), 4);
      await _signOut();
    });

    testWidgets('next one in an hour: no look until 10 min before',
        (tester) async {
      final s = _Server();
      _signIn(s);
      s.recordings = [
        rec(3, const Duration(hours: 1), const Duration(hours: 2))
      ];
      await dvr.checkOnce([xtream]);
      expect(lists(s), 1);
      await tester.pump(const Duration(minutes: 48));
      expect(lists(s), 1);
      await tester.pump(const Duration(minutes: 3));
      await tester.pump();
      expect(lists(s), 2);
      await _signOut();
    });
  });

  group("the guide's programme menu (channel schedule)", () {
    testWidgets('Record on the server, and every episode: new ones only',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final reminders = ProgrammeReminders(storage);
      final recordings = _NoRecorder();
      addTearDown(() => {reminders.dispose(), recordings.dispose()});
      final s = _Server();
      _signIn(s);
      await tester.runAsync(() => dvr.warm(xtream));
      final start = DateTime.now().add(const Duration(minutes: 20));
      final show = EpgProgram(
          channelId: '1',
          title: 'VesperTV Test Show',
          start: start,
          stop: start.add(const Duration(minutes: 10)));
      tester.view.physicalSize = const Size(960, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      child: const Text('Open'),
                      onPressed: () => showProgrammeActions(context,
                          channel: xtream,
                          programme: show,
                          reminders: reminders,
                          recordings: recordings))))));
      Future<void> settle() async {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('programme-dispatcharr-record')),
          findsOneWidget);
      await tester
          .tap(find.byKey(const ValueKey('programme-dispatcharr-series')));
      await tester.pumpAndSettle();
      expect(find.text('Every airing'), findsOneWidget);
      await tester.tap(find.text('New episodes only'));
      await settle();
      expect(
          (s.bodies['POST /api/channels/series-rules/'] as Map)['mode'], 'new');
      expect(
          find.text(
              'The server records the new episodes of VesperTV Test Show.'),
          findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.text('Open')))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('programme-dispatcharr-record')));
      await settle();
      expect(s.calls, contains('POST /api/channels/recordings/'));
      expect(
          find.text('The server records VesperTV Test Show.'), findsOneWidget);
      // Signing out stops the "ready" check this recording armed.
      await _signOut();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Record weekly: 3 months first, then the rule', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final reminders = ProgrammeReminders(storage);
      final recordings = _NoRecorder();
      addTearDown(() => {reminders.dispose(), recordings.dispose()});
      DispatcharrDvr.debugDeviceZone =
          DispatcharrDvr.zoneNamed('America/Toronto');
      addTearDown(() => DispatcharrDvr.debugDeviceZone = null);
      final s = _Server();
      _signIn(s);
      await tester.runAsync(() => dvr.warm(xtream));
      final start = DateTime.now().add(const Duration(hours: 2));
      final show = EpgProgram(
          channelId: '1',
          title: 'VesperTV Test Show',
          start: start,
          stop: start.add(const Duration(minutes: 10)));
      tester.view.physicalSize = const Size(960, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      child: const Text('Open'),
                      onPressed: () => showProgrammeActions(context,
                          channel: xtream,
                          programme: show,
                          reminders: reminders,
                          recordings: recordings))))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('programme-dispatcharr-weekly')));
      await tester.pumpAndSettle();
      expect(find.text('For 1 month'), findsOneWidget);
      expect(find.text('For 6 months'), findsOneWidget);
      final three = find.byKey(const ValueKey('dispatcharr-weekly-3'));
      expect(
          Focus.of(tester.element(find.text('For 3 months'))).hasFocus, isTrue);
      await tester.tap(three);
      // The dialog closes, then the requests go.
      for (var i = 0; i < 3; i++) {
        await tester.pumpAndSettle();
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      }
      await tester.pumpAndSettle();
      final body = s.bodies['POST /api/channels/recurring-rules/'] as Map;
      expect(body['days_of_week'], hasLength(1));
      expect(find.textContaining('The server records VesperTV Test Show every'),
          findsOneWidget);
      await _signOut();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no rows for an account that may only watch', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final reminders = ProgrammeReminders(storage);
      final recordings = _NoRecorder();
      addTearDown(() => {reminders.dispose(), recordings.dispose()});
      _signIn(_Server(me: _me()));
      await tester.runAsync(() => dvr.warm(xtream));
      final start = DateTime.now().add(const Duration(minutes: 20));
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      child: const Text('Open'),
                      onPressed: () => showProgrammeActions(context,
                          channel: xtream,
                          programme: EpgProgram(
                              channelId: '1',
                              title: 'A',
                              start: start,
                              stop: start.add(const Duration(minutes: 10))),
                          reminders: reminders,
                          recordings: recordings))))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('programme-dispatcharr-record')),
          findsNothing);
      expect(find.byKey(const ValueKey('programme-dispatcharr-series')),
          findsNothing);
      expect(find.byKey(const ValueKey('programme-dispatcharr-weekly')),
          findsNothing);
      // One line instead: what recording there needs.
      expect(find.byKey(const ValueKey('dispatcharr-needs-manage')),
          findsOneWidget);
      expect(
          find.text(
              'Recording on the Dispatcharr server needs DVR Access: Manage. Ask your Dispatcharr admin.'),
          findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Record weekly on the server (Dispatcharr recurring rules)', () {
    late tz.Location toronto;
    setUpAll(() {
      toronto = DispatcharrDvr.zoneNamed('America/Toronto')!;
    });
    setUp(() => DispatcharrDvr.debugDeviceZone = toronto);
    tearDown(() => DispatcharrDvr.debugDeviceZone = null);

    DateTime at(tz.Location zone, int y, int m, int d, int h, int mi) =>
        tz.TZDateTime(zone, y, m, d, h, mi);

    test('same clock as the server: the day, times and 1 / 3 / 6 months', () {
      final start = at(toronto, 2026, 12, 3, 18, 20);
      final end = at(toronto, 2026, 12, 3, 18, 30);
      for (final (months, last) in [
        (1, DateTime.utc(2027, 1, 3)),
        (3, DateTime.utc(2027, 3, 3)),
        (6, DateTime.utc(2027, 6, 3)),
      ]) {
        final plan = dispatcharrWeeklyPlan(
            start: start,
            end: end,
            server: toronto,
            device: toronto,
            months: months)!;
        expect(plan.weekday, 3, reason: 'Thursday = 3 (Monday = 0)');
        expect(plan.startTime, '18:20:00');
        expect(plan.endTime, '18:30:00');
        expect(plan.startDate, DateTime.utc(2026, 12, 3));
        expect(plan.endDate, last);
        expect(plan.clipped, isFalse);
      }
    });

    test(
        'a server on UTC: its clock, and the rule ends before the device '
        'changes to summer time', () {
      final utc = DispatcharrDvr.zoneNamed('UTC')!;
      final start = at(toronto, 2026, 12, 3, 18, 20);
      final end = at(toronto, 2026, 12, 3, 18, 30);
      String? why;
      final three = dispatcharrWeeklyPlan(
          start: start, end: end, server: utc, device: toronto, months: 3)!;
      expect(three.startTime, '23:20:00');
      expect(three.weekday, 3);
      expect(three.endDate, DateTime.utc(2027, 3, 3));
      expect(three.clipped, isFalse);
      final six = dispatcharrWeeklyPlan(
          start: start,
          end: end,
          server: utc,
          device: toronto,
          months: 6,
          why: (w) => why = w)!;
      // Toronto moves its clocks on Sunday 14 March 2027: from Thursday
      // 18 March, 23:20 UTC would be 19:20 there.
      expect(six.endDate, DateTime.utc(2027, 3, 11));
      expect(six.clipped, isTrue);
      expect(why, contains('change on different dates'));
    });

    test('a show past midnight, a short month, a day-long show', () {
      final late = dispatcharrWeeklyPlan(
          start: at(toronto, 2027, 1, 31, 23, 30),
          end: at(toronto, 2027, 2, 1, 0, 30),
          server: toronto,
          device: toronto,
          months: 1)!;
      expect(late.startTime, '23:30:00');
      expect(late.endTime, '00:30:00');
      expect(late.weekday, 6, reason: 'Sunday');
      expect(late.endDate, DateTime.utc(2027, 2, 28));
      expect(
          dispatcharrWeeklyPlan(
              start: at(toronto, 2027, 1, 1, 0, 0),
              end: at(toronto, 2027, 1, 2, 0, 0),
              server: toronto,
              device: toronto,
              months: 1),
          isNull);
    });

    test('the row: an account that records, once the server clock is read',
        () async {
      final s = _Server();
      _signIn(s);
      final start = DateTime.now().add(const Duration(hours: 1));
      final end = start.add(const Duration(minutes: 30));
      expect(dvr.weeklyPlanNow(xtream, start: start, end: end), isNull);
      expect(dvr.needsWarm(xtream), isTrue);
      await dvr.warm(xtream);
      expect(s.calls, contains('GET /api/core/settings/'));
      expect(dvr.weeklyPlanNow(xtream, start: start, end: end), isNotNull);
      // A zone the IANA rules don't know: no row.
      await _signOut();
      DispatcharrDvr.debugDeviceZone = toronto;
      _signIn(_Server()..zone = 'Mars/Olympus');
      await dvr.warm(xtream);
      expect(dvr.canRecordNow(xtream), isTrue);
      expect(dvr.weeklyPlanNow(xtream, start: start, end: end), isNull);
    });

    test('asks for the rule on the server\'s clock and checks what it made',
        () async {
      final s = _Server();
      _signIn(s);
      final start = at(toronto, 2026, 12, 10, 18, 20);
      final end = at(toronto, 2026, 12, 10, 18, 30);
      s.weeklyMakes = (body) => [
            for (var k = 0; k < 4; k++)
              {
                'id': 40 + k,
                'start_time':
                    start.add(Duration(days: 7 * k)).toUtc().toIso8601String(),
                'end_time':
                    end.add(Duration(days: 7 * k)).toUtc().toIso8601String(),
                'custom_properties': {
                  'rule': {
                    'id': 1,
                    'name': 'VesperTV Test Show',
                    'type': 'recurring',
                    'days_of_week': [3],
                  },
                  'status': 'scheduled',
                  'program': {'title': 'VesperTV Test Show'},
                },
                'channel': 1,
              }
          ];
      final plan = await dvr.recordWeekly(xtream,
          title: 'VesperTV Test Show', start: start, end: end, months: 1);
      expect(plan.endDate, DateTime.utc(2027, 1, 10));
      expect(s.bodies['POST /api/channels/recurring-rules/'], {
        'channel': 1,
        'days_of_week': [3],
        'start_time': '18:20:00',
        'end_time': '18:30:00',
        'start_date': '2026-12-10',
        'end_date': '2027-01-10',
        'name': 'VesperTV Test Show',
        'enabled': true,
      });
      expect(
          s.calls, isNot(contains('DELETE /api/channels/recurring-rules/1/')));
      final listed = (await dvr.serverRecordings([xtream]))!;
      expect(listed.weekly.single.days, [3]);
      expect(listed.recordings.where((r) => r.ruleId == 1).length, 4);
    });

    test('recordings an hour off: the rule is removed again', () async {
      final s = _Server();
      _signIn(s);
      final start = at(toronto, 2026, 12, 10, 18, 20);
      final end = at(toronto, 2026, 12, 10, 18, 30);
      s.weeklyMakes = (body) => [
            {
              'id': 50,
              'start_time':
                  start.add(const Duration(hours: 1)).toUtc().toIso8601String(),
              'end_time':
                  end.add(const Duration(hours: 1)).toUtc().toIso8601String(),
              'custom_properties': {
                'rule': {'id': 1, 'type': 'recurring'},
                'status': 'scheduled',
              },
              'channel': 1,
            }
          ];
      await expectLater(
          dvr.recordWeekly(xtream,
              title: 'A', start: start, end: end, months: 1),
          throwsA(isA<DispatcharrDvrError>()
              .having((e) => e.code, 'code', 'clock')));
      expect(s.calls, contains('DELETE /api/channels/recurring-rules/1/'));
      expect(dispatcharrRecordingErrorText(DispatcharrDvrError('clock')),
          startsWith("The server's clock doesn't match this device's"));
    });

    test('a user who may only watch: no weekly rules asked', () async {
      final s = _Server(me: _me());
      _signIn(s);
      final listed = (await dvr.serverRecordings([xtream]))!;
      expect(listed.weekly, isEmpty);
      expect(s.calls, isNot(contains('GET /api/channels/recurring-rules/')));
    });
  });

  group('the Recordings page', () {
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(
              'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
              (_) async => const StandardMessageCodec().encodeMessage([null]));
    });

    Future<void> pumpPage(WidgetTester tester, _Server s) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      final playlist = _Live(storage, [xtream]);
      final playback = PlaybackService(storage, playlist);
      _signIn(s);
      await tester.pumpWidget(MultiProvider(providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
        ChangeNotifierProvider.value(value: playback),
      ], child: const MaterialApp(home: RecordingsScreen())));
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        playback.dispose();
        playlist.dispose();
        prefs.dispose();
        await tester.pump(const Duration(seconds: 31));
      });
    }

    testWidgets('lists the server part: the rule card, then the recordings',
        (tester) async {
      final s = _Server();
      await pumpPage(tester, s);
      expect(find.text('ON THE DISPATCHARR SERVER'), findsOneWidget);
      expect(find.text('2 scheduled'), findsOneWidget);
      expect(
          find.textContaining('VesperTV Test Show · New episodes only\nNext:'),
          findsOneWidget);
      // The rule's airings are on its card, not one by one.
      expect(find.text('VesperTV Test Show · Episode 7'), findsNothing);
      expect(find.text('VesperTV DVR check'), findsOneWidget);
      expect(find.text('Live now'), findsOneWidget);
      expect(find.text('REC'), findsOneWidget);
      expect(find.text('Cut short'), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
    });

    testWidgets('hold OK: delete for a recording account, play only to watch',
        (tester) async {
      final s = _Server();
      await pumpPage(tester, s);
      await tester.longPress(find.text('VesperTV DVR check'));
      await tester.pumpAndSettle();
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Delete from the server'), findsOneWidget);
      await tester.tap(find.text('Delete from the server'));
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(s.calls, contains('DELETE /api/channels/recordings/1/'));
    });

    testWidgets('watching only: no delete, and what recording needs',
        (tester) async {
      final s = _Server(me: _me());
      await pumpPage(tester, s);
      expect(find.byKey(const ValueKey('dispatcharr-needs-manage')),
          findsOneWidget);
      await tester.longPress(find.text('VesperTV DVR check'));
      await tester.pumpAndSettle();
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Delete from the server'), findsNothing);
    });

    testWidgets('a weekly rule: its card, its recordings on it, OK stops it',
        (tester) async {
      final s = _Server();
      final now = DateTime.now();
      s.weekly.add({
        'id': 1,
        'channel': 1,
        'days_of_week': [3],
        'start_time': '18:20:00',
        'end_time': '18:30:00',
        'start_date': '2026-12-03',
        'end_date': '2027-03-03',
        'name': 'Weekly show',
        'enabled': true,
      });
      s.recordings = [
        ..._recordings(now),
        for (var k = 1; k <= 3; k++)
          {
            'id': 60 + k,
            'start_time':
                now.add(Duration(days: 7 * k)).toUtc().toIso8601String(),
            'end_time': now
                .add(Duration(days: 7 * k, minutes: 10))
                .toUtc()
                .toIso8601String(),
            'custom_properties': {
              'rule': {'id': 1, 'type': 'recurring', 'name': 'Weekly show'},
              'status': 'scheduled',
              'program': {'title': 'Weekly show'},
            },
            'channel': 1,
          },
      ];
      await pumpPage(tester, s);
      expect(
          find.byKey(const ValueKey('dispatcharr-needs-manage')), findsNothing);
      expect(find.text('3 scheduled'), findsOneWidget);
      expect(find.textContaining('Weekly show · Every '), findsOneWidget);
      expect(find.textContaining('Until '), findsOneWidget);
      // Its recordings are on the card, not one by one.
      expect(find.text('Weekly show'), findsNothing);
      await tester.tap(find.text('3 scheduled'));
      await tester.pumpAndSettle();
      expect(find.text('Stop weekly recording'), findsOneWidget);
      expect(find.text('Cancels 3 scheduled. Recordings made stay.'),
          findsOneWidget);
      await tester.tap(find.text('Stop weekly recording'));
      await tester
          .runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(s.calls, contains('DELETE /api/channels/recurring-rules/1/'));
    });
  });
}

class _Live extends PlaylistManager {
  _Live(StorageService storage, this.list) : super(storage, CatalogDatabase());

  final List<Channel> list;

  @override
  List<Channel> get channels => list;

  @override
  List<M3uGroup> get tvGroups =>
      [M3uGroup(title: 'News', playlistId: 'p1', channels: list)];

  @override
  Future<void> ensureLiveChannelsLoaded() async {}

  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      list;
}

/// No local recorder (the rows under test are the server's).
class _NoRecorder extends RecordingService {
  _NoRecorder() : super.forTesting(Directory('.'));
  @override
  Future<void> init() async {}
  @override
  RecordingEntry? entryForProgramme(Channel c, EpgProgram p) => null;
  @override
  RecordingEntry? programmeConflict(
          Channel c, EpgProgram p, int maxConnections) =>
      null;
  @override
  SeriesRule? seriesFor(Channel channel, String title) => null;
}
