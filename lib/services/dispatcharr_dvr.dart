part of 'dispatcharr.dart';

enum DispatcharrDvrAccess {
  none,
  view,
  manage;

  bool get canView => this != none;
  bool get canRecord => this == manage;

  static DispatcharrDvrAccess of(Map<dynamic, dynamic> me) {
    final level = me['user_level'];
    if (level is num && level >= 10) return manage;
    if (level is! num || level < 1) return none;
    final props = me['custom_properties'];
    return switch (props is Map ? props['dvr_access'] : null) {
      'none' => none,
      'manage' => manage,
      _ => view,
    };
  }
}

class DispatcharrRecording {
  const DispatcharrRecording({
    required this.id,
    required this.channelId,
    required this.start,
    required this.end,
    this.status = '',
    this.title = '',
    this.subtitle = '',
    this.tvgId = '',
    this.bytes = 0,
    this.ruleType = '',
    this.ruleId,
    this.finalizing = false,
  });

  factory DispatcharrRecording.fromJson(Map<String, dynamic> j) {
    final cp = j['custom_properties'];
    final props = cp is Map ? cp : const {};
    final program = props['program'];
    final p = program is Map ? program : const {};
    final rule = props['rule'];
    String text(Object? v) => v is String ? v.trim() : '';
    final bytes = props['bytes_written'];
    return DispatcharrRecording(
      id: (j['id'] as num).toInt(),
      channelId: (j['channel'] as num?)?.toInt() ?? 0,
      start: DateTime.tryParse('${j['start_time']}')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      end: DateTime.tryParse('${j['end_time']}')?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
      status: text(props['status']),
      title: text(p['title']).isNotEmpty
          ? text(p['title'])
          : rule is Map
              ? text(rule['name'])
              : '',
      subtitle: text(p['sub_title']),
      tvgId: text(p['tvg_id']),
      bytes: bytes is num ? bytes.toInt() : 0,
      ruleType: rule is Map ? text(rule['type']) : '',
      ruleId: rule is Map && rule['type'] == 'recurring' && rule['id'] is num
          ? (rule['id'] as num).toInt()
          : null,
      finalizing: text(props['status']) == 'stopped' &&
          !props.containsKey('remux_success'),
    );
  }

  final int id;
  final int channelId;
  final DateTime start;
  final DateTime end;

  final String status;
  final String title;
  final String subtitle;

  final String tvgId;

  final int bytes;

  final String ruleType;

  final int? ruleId;

  final bool finalizing;

  bool get finished =>
      status == 'completed' || status == 'stopped' || status == 'interrupted';
  bool get running => status == 'recording';
  bool upcoming(DateTime now) => !finished && !running && end.isAfter(now);

  bool failed(DateTime now) =>
      status == 'failed' || (!finished && !running && !end.isAfter(now));
}

class DispatcharrSeriesRule {
  const DispatcharrSeriesRule({
    required this.tvgId,
    required this.title,
    this.newOnly = false,
    this.exactTitle = true,
    this.channelId,
    this.epgSourceId,
  });

  static DispatcharrSeriesRule? fromJson(Object? j) {
    if (j is! Map) return null;
    final title = '${j['title'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    return DispatcharrSeriesRule(
      tvgId: '${j['tvg_id'] ?? ''}'.trim(),
      title: title,
      newOnly: j['mode'] == 'new',
      exactTitle: (j['title_mode'] ?? 'exact') == 'exact',
      channelId: (j['channel_id'] as num?)?.toInt(),
      epgSourceId: j['epg_source_id'] is num
          ? (j['epg_source_id'] as num).toInt()
          : int.tryParse('${j['epg_source_id'] ?? ''}'),
    );
  }

  final String tvgId;
  final String title;
  final bool newOnly;

  final bool exactTitle;
  final int? channelId;
  final int? epgSourceId;

  bool covers(DispatcharrRecording r) =>
      exactTitle &&
      (tvgId.isEmpty || r.tvgId == tvgId) &&
      r.title.toLowerCase() == title.toLowerCase();
}

class DispatcharrRecurringRule {
  const DispatcharrRecurringRule({
    required this.id,
    required this.channelId,
    required this.days,
    required this.startTime,
    required this.endTime,
    this.startDate,
    this.endDate,
    this.name = '',
    this.enabled = true,
  });

  static DispatcharrRecurringRule? fromJson(Object? j) {
    if (j is! Map || j['id'] is! num) return null;
    DateTime? day(Object? v) => v is String ? DateTime.tryParse(v) : null;
    return DispatcharrRecurringRule(
      id: (j['id'] as num).toInt(),
      channelId: (j['channel'] as num?)?.toInt() ?? 0,
      days: [
        for (final d in j['days_of_week'] is List ? j['days_of_week'] : [])
          if (d is num) d.toInt()
      ],
      startTime: '${j['start_time'] ?? ''}',
      endTime: '${j['end_time'] ?? ''}',
      startDate: day(j['start_date']),
      endDate: day(j['end_date']),
      name: '${j['name'] ?? ''}'.trim(),
      enabled: j['enabled'] != false,
    );
  }

  final int id;
  final int channelId;
  final List<int> days;
  final String startTime;
  final String endTime;
  final DateTime? startDate;
  final DateTime? endDate;
  final String name;
  final bool enabled;
}

typedef DispatcharrWeeklyPlan = ({
  int weekday,
  String startTime,
  String endTime,
  DateTime startDate,
  DateTime endDate,
  bool clipped,
});

DispatcharrWeeklyPlan? dispatcharrWeeklyPlan(
    {required DateTime start,
    required DateTime end,
    required tz.Location server,
    required int months,
    tz.Location? device,
    void Function(String why)? why}) {
  final length = end.difference(start);
  if (length <= Duration.zero || length >= const Duration(days: 1)) {
    why?.call('the show lasts ${length.inMinutes} min');
    return null;
  }
  final s = tz.TZDateTime.from(start, server);
  final e = tz.TZDateTime.from(end, server);
  String two(int n) => n.toString().padLeft(2, '0');
  String clock(tz.TZDateTime t) =>
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  final first = DateTime.utc(s.year, s.month, s.day);

  final lastOfMonth = DateTime.utc(s.year, s.month + months + 1, 0).day;
  final wanted = DateTime.utc(
      s.year, s.month + months, s.day > lastOfMonth ? lastOfMonth : s.day);
  final here =
      device == null ? start.toLocal() : tz.TZDateTime.from(start, device);
  final hereEnd =
      device == null ? end.toLocal() : tz.TZDateTime.from(end, device);
  DateTime onDevice(DateTime t, int days) => device == null
      ? DateTime(t.year, t.month, t.day + days, t.hour, t.minute, t.second)
      : tz.TZDateTime(
          device, t.year, t.month, t.day + days, t.hour, t.minute, t.second);
  var last = first;
  var clipped = false;
  for (var k = 0;; k++) {
    final day = DateTime.utc(first.year, first.month, first.day + 7 * k);
    if (day.isAfter(wanted)) break;
    final onServer = tz.TZDateTime(
        server, day.year, day.month, day.day, s.hour, s.minute, s.second);
    var onServerEnd = tz.TZDateTime(
        server, day.year, day.month, day.day, e.hour, e.minute, e.second);
    if (!onServerEnd.isAfter(onServer)) {
      onServerEnd = tz.TZDateTime(
          server, day.year, day.month, day.day + 1, e.hour, e.minute, e.second);
    }
    if (!onServer.isAtSameMomentAs(onDevice(here, 7 * k)) ||
        !onServerEnd.isAtSameMomentAs(onDevice(hereEnd, 7 * k))) {
      if (k == 0) {
        why?.call("the server's clock (${server.name}) doesn't give the "
            "show's time");
        return null;
      }
      why?.call("the server's clock (${server.name}) and this device's "
          'change on different dates: the rule ends '
          '${last.toIso8601String().substring(0, 10)}');
      clipped = true;
      break;
    }
    last = day;
  }
  return (
    weekday: s.weekday - 1,
    startTime: clock(s),
    endTime: clock(e),
    startDate: first,
    endDate: clipped ? last : wanted,
    clipped: clipped,
  );
}

class DispatcharrDvrError extends DispatcharrException {
  DispatcharrDvrError(this.code, {super.status}) : super(code);
  final String code;
}

String dispatcharrRecordingErrorText(Object error) {
  final code = error is DispatcharrDvrError ? error.code : '';
  return switch (code) {
    'forbidden' => tr('This account may not record on the server.'),
    'ended' => tr('This show has already ended or has no times in the guide.'),
    'no_guide' => tr(
        "Dispatcharr has no guide for this channel, so it can't find the episodes."),
    'clock' => tr(
        "The server's clock doesn't match this device's, so a weekly recording would start at the wrong time."),
    _ => tr("The server didn't take the recording."),
  };
}

String dispatcharrNeedsManageText() => tr(
    'Recording on the Dispatcharr server needs DVR Access: Manage. Ask your Dispatcharr admin.');

class DispatcharrServerRecordings {
  const DispatcharrServerRecordings({
    required this.login,
    required this.access,
    required this.server,
    required this.recordings,
    required this.rules,
    required this.channel,
    required this.channelNames,
    this.weekly = const [],
  });
  final DispatcharrLogin login;
  final DispatcharrDvrAccess access;

  final String server;
  final List<DispatcharrRecording> recordings;
  final List<DispatcharrSeriesRule> rules;

  final List<DispatcharrRecurringRule> weekly;

  final Channel channel;

  final Map<int, String> channelNames;
}

extension DispatcharrDvrApi on DispatcharrApi {

  Future<dynamic> _dvr(String method, DispatcharrLogin l, String path,
      {Object? body}) async {
    final req = http.Request(method, Uri.parse('${l.server}$path'))
      ..headers.addAll(DispatcharrApi._headers(apiKey: l.apiKey));
    if (body != null) req.body = jsonEncode(body);
    final r = await _client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(DispatcharrApi._timeout);
    if (r.statusCode == 401) throw DispatcharrLoginException();
    final text = utf8.decode(r.bodyBytes, allowMalformed: true);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw DispatcharrException(
          'HTTP ${r.statusCode}${text.isEmpty ? '' : ': ${text.length > 200 ? text.substring(0, 200) : text}'}',
          status: r.statusCode);
    }
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      throw DispatcharrException('not Dispatcharr');
    }
  }

  Future<List<DispatcharrRecording>> recordings(DispatcharrLogin l) async {
    final j = await _dvr('GET', l, '/api/channels/recordings/');
    final list = j is List ? j : (j is Map ? j['results'] : null);
    if (list is! List) return const [];
    return [
      for (final r in list)
        if (r is Map<String, dynamic> && r['id'] is num)
          DispatcharrRecording.fromJson(r),
    ];
  }

  Future<DispatcharrRecording?> createRecording(DispatcharrLogin l,
      {required int channelId,
      required DateTime start,
      required DateTime end,
      required Map<String, Object?> program}) async {
    final j = await _dvr('POST', l, '/api/channels/recordings/', body: {
      'channel': channelId,
      'start_time': start.toUtc().toIso8601String(),
      'end_time': end.toUtc().toIso8601String(),
      'custom_properties': {'program': program},
    });
    return j is Map<String, dynamic> && j['id'] is num
        ? DispatcharrRecording.fromJson(j)
        : null;
  }

  Future<void> deleteRecording(DispatcharrLogin l, int id) =>
      _dvr('DELETE', l, '/api/channels/recordings/$id/');

  Future<void> stopRecording(DispatcharrLogin l, int id) =>
      _dvr('POST', l, '/api/channels/recordings/$id/stop/', body: const {});

  Future<List<DispatcharrSeriesRule>> seriesRules(DispatcharrLogin l) async {
    final j = await _dvr('GET', l, '/api/channels/series-rules/');
    final list = j is Map ? j['rules'] : j;
    if (list is! List) return const [];
    return [
      for (final r in list)
        if (DispatcharrSeriesRule.fromJson(r) case final rule?) rule,
    ];
  }

  Future<void> addSeriesRule(DispatcharrLogin l, DispatcharrSeriesRule rule) =>
      _dvr('POST', l, '/api/channels/series-rules/', body: {
        'tvg_id': rule.tvgId,
        'title': rule.title,
        'title_mode': 'exact',
        'mode': rule.newOnly ? 'new' : 'all',
        if (rule.channelId != null) 'channel_id': rule.channelId,
        if (rule.epgSourceId != null) 'epg_source_id': rule.epgSourceId,
      });

  Future<int> evaluateSeriesRules(DispatcharrLogin l, String tvgId) async {
    final j = await _dvr('POST', l, '/api/channels/series-rules/evaluate/',
        body: {'tvg_id': tvgId});
    final n = j is Map ? j['scheduled'] : null;
    return n is num ? n.toInt() : 0;
  }

  Future<void> deleteSeriesRule(
      DispatcharrLogin l, DispatcharrSeriesRule rule) {
    final q = Uri(queryParameters: {
      'tvg_id': rule.tvgId,
      'title': rule.title,
      if (rule.epgSourceId != null) 'epg_source_id': '${rule.epgSourceId}',
    }).query;
    return _dvr('DELETE', l, '/api/channels/series-rules/?$q');
  }

  Future<String?> serverTimeZone(DispatcharrLogin l) async {
    final j = await _dvr('GET', l, '/api/core/settings/');
    final list = j is List ? j : (j is Map ? j['results'] : null);
    if (list is! List) return null;
    for (final row in list) {
      if (row is! Map || row['key'] != 'system_settings') continue;
      var value = row['value'];
      if (value is String) {
        try {
          value = jsonDecode(value);
        } catch (_) {
          value = null;
        }
      }
      final zone = value is Map ? value['time_zone'] : null;
      return zone is String && zone.trim().isNotEmpty ? zone.trim() : 'UTC';
    }
    return 'UTC';
  }

  Future<List<DispatcharrRecurringRule>> recurringRules(
      DispatcharrLogin l) async {
    final j = await _dvr('GET', l, '/api/channels/recurring-rules/');
    final list = j is List ? j : (j is Map ? j['results'] : null);
    if (list is! List) return const [];
    return [
      for (final r in list)
        if (DispatcharrRecurringRule.fromJson(r) case final rule?) rule,
    ];
  }

  Future<DispatcharrRecurringRule?> createRecurringRule(DispatcharrLogin l,
      {required int channelId,
      required DispatcharrWeeklyPlan plan,
      required String name}) async {
    String date(DateTime d) => d.toIso8601String().substring(0, 10);
    final j = await _dvr('POST', l, '/api/channels/recurring-rules/', body: {
      'channel': channelId,
      'days_of_week': [plan.weekday],
      'start_time': plan.startTime,
      'end_time': plan.endTime,
      'start_date': date(plan.startDate),
      'end_date': date(plan.endDate),
      'name': name,
      'enabled': true,
    });
    return DispatcharrRecurringRule.fromJson(j);
  }

  Future<void> deleteRecurringRule(DispatcharrLogin l, int id) =>
      _dvr('DELETE', l, '/api/channels/recurring-rules/$id/');

  Future<({String name, int? epgDataId})?> channelDetails(
      DispatcharrLogin l, int id) async {
    final j = await _dvr('GET', l, '/api/channels/channels/$id/');
    if (j is! Map) return null;
    final name = j['effective_name'] ?? j['name'];
    final epg = j['effective_epg_data_id'] ?? j['epg_data_id'];
    return (
      name: name is String ? name.trim() : '',
      epgDataId: epg is num ? epg.toInt() : null,
    );
  }

  Future<({String tvgId, int? sourceId})?> epgData(
      DispatcharrLogin l, int id) async {
    final j = await _dvr('GET', l, '/api/epg/epgdata/$id/');
    if (j is! Map) return null;
    final tvg = '${j['tvg_id'] ?? ''}'.trim();
    if (tvg.isEmpty) return null;
    final source = j['epg_source'];
    return (tvgId: tvg, sourceId: source is num ? source.toInt() : null);
  }

  static String recordingUrl(String server, DispatcharrRecording r) =>
      r.running || r.finalizing
          ? '$server/api/channels/recordings/${r.id}/hls/index.m3u8'
          : '$server/api/channels/recordings/${r.id}/file/';
}

class DispatcharrDvr {
  DispatcharrDvr._() {
    _d.login.addListener(_loginChanged);
  }
  static final instance = DispatcharrDvr._();

  Dispatcharr get _d => Dispatcharr.instance;

  final serverDvr = ValueNotifier<bool>(false);

  final recordingsChanged = ValueNotifier<int>(0);

  Future<DispatcharrDvrAccess>? _access;
  DispatcharrDvrAccess? _known;

  final Map<int, ({String name, int? epgDataId})?> _details = {};
  final Map<int, ({String tvgId, int? sourceId})?> _guides = {};

  bool _checked = false;

  List<Channel> _firstOfEach = const [];

  Future<tz.Location?>? _zoneLookup;
  tz.Location? _zone;
  bool _zoneRead = false;

  final Set<String> _weeklyHidden = {};

  final Map<int, DispatcharrRecording> _tracked = {};

  final Set<int> _told = {};
  Timer? _pollTimer;

  bool _watching = false;
  int _pollFailures = 0;

  void _loginChanged() {
    _access = null;
    _known = null;
    _details.clear();
    _guides.clear();
    _zoneLookup = null;
    _zone = null;
    _zoneRead = false;
    _weeklyHidden.clear();
    _tracked.clear();
    _told.clear();
    _pollTimer?.cancel();
    _pollTimer = null;
    _watching = false;
    _pollFailures = 0;
    serverDvr.value = false;
    if (_checked && _d.login.value != null) {
      _checked = false;
      unawaited(checkOnce(_firstOfEach));
    }
  }

  @visibleForTesting
  void resetForTest() {
    _loginChanged();
    _checked = false;
    _firstOfEach = const [];
  }

  Future<DispatcharrDvrAccess> access() {
    final l = _d.login.value;
    if (l == null) return Future.value(DispatcharrDvrAccess.none);
    return _access ??= _d.api.check(l).then((a) {
      _known = a.dvr;
      debugPrint('DispatcharrDvr: this account may '
          '${a.dvr == DispatcharrDvrAccess.manage ? 'record' : a.dvr == DispatcharrDvrAccess.view ? 'watch recordings' : 'not use the DVR'}');
      return a.dvr;
    }).catchError((Object e) {
      debugPrint('DispatcharrDvr: account check failed ($e)');
      _access = null;
      return DispatcharrDvrAccess.none;
    });
  }

  List<Channel> onePerPlaylist(Iterable<Channel> channels) {
    if (_d.login.value == null) return const [];
    final checked = <String>{};
    return [
      for (final c in channels)
        if (checked.add(c.playlistId) && _d.refOf(c) != null) c
    ];
  }

  Future<void> checkOnce(Iterable<Channel> channels) async {
    if (_checked) return;
    _checked = true;
    final seen = <String>{};
    _firstOfEach = [
      for (final c in channels)
        if (seen.add(c.playlistId)) c
    ];
    final mine = onePerPlaylist(_firstOfEach);
    if (mine.isEmpty) {
      if (_d.login.value != null) {
        debugPrint('DispatcharrDvr: no playlist plays from '
            '${Dispatcharr.hostOf(_d.login.value!.server)}');
      }
      return;
    }
    final a = await access();
    serverDvr.value = a.canView && _d.login.value != null;
    debugPrint('DispatcharrDvr: ${mine.length} playlist(s) on the server, '
        'serverDvr=${serverDvr.value}');

    if (serverDvr.value && !_watching) {
      _watching = true;
      await checkRecordings();
    }
  }

  int? _idNow(DispatcharrChannelRef ref) =>
      ref.id ?? (ref.uuid == null ? null : _d._uuidIds[ref.uuid]);

  Future<int?> _idOf(DispatcharrLogin l, DispatcharrChannelRef ref) async {
    if (ref.id != null) return ref.id;
    final uuid = ref.uuid;
    if (uuid == null) return null;
    if (!_d._uuidIds.containsKey(uuid)) {
      _d._uuidIds[uuid] = await _d.api.channelIdForUuid(l, uuid);
    }
    return _d._uuidIds[uuid];
  }

  Future<({String name, int? epgDataId})?> _detailsOf(
      DispatcharrLogin l, int id) async {
    if (!_details.containsKey(id)) {
      _details[id] = await _d.api.channelDetails(l, id);
    }
    return _details[id];
  }

  Future<({String tvgId, int? sourceId})?> _guideOf(
      DispatcharrLogin l, int id) async {
    if (_guides.containsKey(id)) return _guides[id];
    final epg = (await _detailsOf(l, id))?.epgDataId;
    final guide = epg == null ? null : await _d.api.epgData(l, epg);
    return _guides[id] = guide;
  }

  bool canRecordNow(Channel channel) =>
      _known == DispatcharrDvrAccess.manage &&
      channel.isLive &&
      !channel.transientPlayback &&
      _d.refOf(channel) != null;

  bool canRecordSeriesNow(Channel channel) {
    if (!canRecordNow(channel)) return false;
    final id = _idNow(_d.refOf(channel)!);
    return id != null && _guides[id] != null;
  }

  bool needsWarm(Channel channel) {
    final ref = _d.refOf(channel);
    if (ref == null || !channel.isLive) return false;
    if (_known == null) return true;
    if (_known != DispatcharrDvrAccess.manage) return false;
    if (!_zoneRead) return true;
    final id = _idNow(ref);
    return id == null || !_guides.containsKey(id);
  }

  bool recordNeedsAccess(Channel channel) =>
      _known != null &&
      !_known!.canRecord &&
      channel.isLive &&
      !channel.transientPlayback &&
      _d.refOf(channel) != null;

  Future<void> warm(Channel channel) async {
    final l = _d.login.value;
    final ref = _d.refOf(channel);
    if (l == null || ref == null) return;
    if (!(await access()).canRecord) return;
    await _serverZone(l);
    try {
      final id = await _idOf(l, ref);
      if (id != null) await _guideOf(l, id);
    } catch (e) {
      debugPrint('DispatcharrDvr: channel $ref not read ($e)');
    }
  }

  static bool _tzLoaded = false;

  @visibleForTesting
  static tz.Location? debugDeviceZone;

  @visibleForTesting
  static tz.Location? zoneNamed(String name) {
    if (!_tzLoaded) {
      tzdata.initializeTimeZones();
      _tzLoaded = true;
    }

    final upper = name.toUpperCase();
    if (upper == 'UTC' ||
        upper == 'ETC/UTC' ||
        upper == 'GMT' ||
        upper == 'Z') {
      return tz.UTC;
    }
    try {
      return tz.getLocation(name);
    } catch (_) {
      return null;
    }
  }

  static DateTime _here(DateTime t) {
    final zone = debugDeviceZone;
    return zone == null ? t.toLocal() : tz.TZDateTime.from(t, zone);
  }

  Future<tz.Location?> _serverZone(DispatcharrLogin l) =>
      _zoneLookup ??= () async {
        String? name;
        try {
          name = await _d.api.serverTimeZone(l);
        } catch (e) {
          debugPrint('DispatcharrDvr: server time zone not read ($e)');
        }
        tz.Location? zone;
        if (name != null) {
          zone = zoneNamed(name);
          if (zone == null) {
            debugPrint('DispatcharrDvr: server time zone "$name" unknown');
          }
        }
        if (zone != null) {
          debugPrint('DispatcharrDvr: server time zone ${zone.name}');
        }
        _zone = zone;
        _zoneRead = true;
        return zone;
      }();

  DispatcharrWeeklyPlan? weeklyPlanNow(Channel channel,
      {required DateTime start, required DateTime end, int months = 1}) {
    final zone = _zone;
    if (!canRecordNow(channel) || !_zoneRead) return null;
    final key = '${channel.id}|${start.millisecondsSinceEpoch}';
    if (zone == null) {
      if (_weeklyHidden.add(key)) {
        debugPrint('DispatcharrDvr: no weekly row: the server\'s time zone '
            'is unknown');
      }
      return null;
    }
    return dispatcharrWeeklyPlan(
        start: start,
        end: end,
        server: zone,
        months: months,
        device: debugDeviceZone,
        why: (why) {
          if (_weeklyHidden.add('$key|$months')) {
            debugPrint('DispatcharrDvr: weekly ($months month(s)): $why');
          }
        });
  }

  Future<DispatcharrWeeklyPlan> recordWeekly(Channel channel,
      {required String title,
      required DateTime start,
      required DateTime end,
      required int months}) async {
    final at = await _recordable(channel);
    final zone = await _serverZone(at.login);
    final plan = zone == null
        ? null
        : dispatcharrWeeklyPlan(
            start: start,
            end: end,
            server: zone,
            months: months,
            device: debugDeviceZone,
            why: (why) => debugPrint('DispatcharrDvr: weekly: $why'));
    if (plan == null) throw DispatcharrDvrError('clock');
    debugPrint('DispatcharrDvr: weekly on channel ${at.id}: day '
        '${plan.weekday} ${plan.startTime}-${plan.endTime} (${zone!.name}) '
        'until ${plan.endDate.toIso8601String().substring(0, 10)}'
        '${plan.clipped ? ' (shortened: clock change)' : ''}');
    final DispatcharrRecurringRule? rule;
    try {
      rule = await _d.api.createRecurringRule(at.login,
          channelId: at.id, plan: plan, name: title);
    } on DispatcharrException catch (e) {
      debugPrint('DispatcharrDvr: weekly refused (HTTP ${e.status})');
      throw _refusal(e);
    }
    if (rule == null) throw DispatcharrDvrError('refused');

    try {
      final all = await _d.api.recordings(at.login);
      _watching = true;
      _observe(all, bump: false);
      final made = [
        for (final r in all)
          if (r.ruleId == rule.id) r
      ];
      final here = _here(start);
      final wrong = made.where((r) {
        final at = _here(r.start);
        return at.weekday != here.weekday ||
            at.hour != here.hour ||
            at.minute != here.minute;
      });
      debugPrint('DispatcharrDvr: weekly rule ${rule.id} made '
          '${made.length} recording(s)'
          '${wrong.isEmpty ? '' : ', ${wrong.length} not at the show\'s time'}');
      if (wrong.isNotEmpty) {
        await _d.api.deleteRecurringRule(at.login, rule.id);
        throw DispatcharrDvrError('clock');
      }
    } on DispatcharrDvrError {
      recordingsChanged.value++;
      rethrow;
    } catch (e) {
      debugPrint('DispatcharrDvr: weekly rule ${rule.id} not checked ($e)');
    }
    recordingsChanged.value++;
    return plan;
  }

  Future<({DispatcharrLogin login, int id})> _recordable(
      Channel channel) async {
    final l = _d.login.value;
    final ref = _d.refOf(channel);
    if (l == null || ref == null) throw DispatcharrDvrError('not_found');
    if (!(await access()).canRecord) {
      debugPrint('DispatcharrDvr: this account may not record');
      throw DispatcharrDvrError('forbidden', status: 403);
    }
    final id = await _idOf(l, ref);
    if (id == null) throw DispatcharrDvrError('not_found');
    return (login: l, id: id);
  }

  DispatcharrDvrError _refusal(DispatcharrException e) {
    if (e is DispatcharrDvrError) return e;
    if (e.status == 403) return DispatcharrDvrError('forbidden', status: 403);
    if (e.status == 400 &&
        RegExp(r'future|after start', caseSensitive: false)
            .hasMatch(e.message)) {
      return DispatcharrDvrError('ended', status: 400);
    }
    return DispatcharrDvrError('refused', status: e.status);
  }

  Future<DispatcharrRecording?> recordOnce(Channel channel,
      {required String title,
      required DateTime start,
      required DateTime end,
      String? description}) async {
    final at = await _recordable(channel);
    ({String tvgId, int? sourceId})? guide;
    try {
      guide = await _guideOf(at.login, at.id);
    } catch (_) {

    }
    debugPrint('DispatcharrDvr: record once channel ${at.id}: '
        '${end.difference(start).inMinutes} min, starts in '
        '${start.difference(DateTime.now()).inMinutes} min'
        '${guide == null ? ' (no server guide)' : ''}');
    final DispatcharrRecording? made;
    try {
      made = await _d.api.createRecording(at.login,
          channelId: at.id,
          start: start,
          end: end,
          program: {
            'title': title,
            if (description != null && description.trim().isNotEmpty)
              'description': description.trim(),
            if (guide != null) 'tvg_id': guide.tvgId,
            if (guide?.sourceId != null) 'epg_source_id': guide!.sourceId,
            'start_time': start.toUtc().toIso8601String(),
            'end_time': end.toUtc().toIso8601String(),
          });
    } on DispatcharrException catch (e) {
      debugPrint('DispatcharrDvr: record once refused (HTTP ${e.status})');
      throw _refusal(e);
    }
    debugPrint('DispatcharrDvr: recording ${made?.id} scheduled');
    if (made != null) {

      _tracked[made.id] = made;
      _watching = true;
      unawaited(checkRecordings());
    }
    recordingsChanged.value++;
    return made;
  }

  Future<int> recordSeries(Channel channel,
      {required String title, bool newOnly = false}) async {
    final at = await _recordable(channel);
    final ({String tvgId, int? sourceId})? guide;
    try {
      guide = await _guideOf(at.login, at.id);
    } on DispatcharrException catch (e) {
      throw _refusal(e);
    }
    if (guide == null) {
      debugPrint('DispatcharrDvr: channel ${at.id} has no server guide');
      throw DispatcharrDvrError('no_guide');
    }
    try {
      await _d.api.addSeriesRule(
          at.login,
          DispatcharrSeriesRule(
              tvgId: guide.tvgId,
              title: title,
              newOnly: newOnly,
              channelId: at.id,
              epgSourceId: guide.sourceId));
    } on DispatcharrException catch (e) {
      debugPrint('DispatcharrDvr: series rule refused (HTTP ${e.status})');
      throw _refusal(e);
    }
    var scheduled = 0;
    try {
      scheduled = await _d.api.evaluateSeriesRules(at.login, guide.tvgId);
    } catch (e) {

      debugPrint('DispatcharrDvr: series rule saved, not matched yet ($e)');
    }
    debugPrint('DispatcharrDvr: series rule on channel ${at.id} '
        '(${newOnly ? 'new' : 'all'}): $scheduled scheduled');
    recordingsChanged.value++;

    _watching = true;
    unawaited(checkRecordings());
    return scheduled;
  }

  Future<DispatcharrServerRecordings?> serverRecordings(
      Iterable<Channel> channels) async {
    final l = _d.login.value;
    if (l == null) return null;
    final mine = onePerPlaylist(channels);
    if (mine.isEmpty) return null;
    final a = await access();
    if (!a.canView) {

      return a == DispatcharrDvrAccess.none && _d.login.value != null
          ? DispatcharrServerRecordings(
              login: l,
              access: a,
              server: Dispatcharr.hostOf(l.server),
              recordings: const [],
              rules: const [],
              channel: mine.first,
              channelNames: const {})
          : null;
    }
    final List<DispatcharrRecording> recordings;
    try {
      recordings = await _d.api.recordings(l);
    } catch (e) {
      debugPrint('DispatcharrDvr: recordings not read ($e)');
      return null;
    }

    _observe(recordings, bump: false);
    var rules = const <DispatcharrSeriesRule>[];
    try {
      rules = await _d.api.seriesRules(l);
    } catch (_) {}
    var weekly = const <DispatcharrRecurringRule>[];
    if (a.canRecord) {
      try {
        weekly = await _d.api.recurringRules(l);
      } catch (_) {}
    }
    final ids = {
      for (final r in recordings) r.channelId,
      for (final r in weekly) r.channelId,
    }..removeWhere((id) => id <= 0 || _details.containsKey(id));
    await Future.wait([
      for (final id in ids.take(30))
        _detailsOf(l, id).then((_) {}, onError: (Object _) {}),
    ]);
    return DispatcharrServerRecordings(
      login: l,
      access: a,
      server: Dispatcharr.hostOf(l.server),
      recordings: recordings,
      rules: rules,
      weekly: weekly,
      channel: mine.first,
      channelNames: {
        for (final e in _details.entries)
          if (e.value != null && e.value!.name.isNotEmpty) e.key: e.value!.name
      },
    );
  }

  Channel recordingChannel(
          DispatcharrServerRecordings at, DispatcharrRecording r) =>
      Channel(
        id: '${at.channel.playlistId}::dsprec_${r.id}',
        rawId: 'dsprec_${r.id}',
        playlistId: at.channel.playlistId,
        name: r.title.isNotEmpty
            ? r.title
            : at.channelNames[r.channelId] ?? 'Dispatcharr',
        group: tr('Recordings'),
        url: DispatcharrDvrApi.recordingUrl(at.login.server, r),
        httpHeaders: {'X-API-Key': at.login.apiKey},
        onDemand: true,
      );

  Future<void> delete(DispatcharrServerRecordings at, DispatcharrRecording r) =>
      _change(() => _d.api.deleteRecording(at.login, r.id), 'delete ${r.id}');

  Future<void> stop(DispatcharrServerRecordings at, DispatcharrRecording r) =>
      _change(() => _d.api.stopRecording(at.login, r.id), 'stop ${r.id}');

  Future<void> deleteRule(
          DispatcharrServerRecordings at, DispatcharrSeriesRule rule) =>
      _change(() => _d.api.deleteSeriesRule(at.login, rule), 'remove a rule');

  Future<void> deleteWeekly(
          DispatcharrServerRecordings at, DispatcharrRecurringRule rule) =>
      _change(() => _d.api.deleteRecurringRule(at.login, rule.id),
          'remove weekly rule ${rule.id}');

  Future<void> _change(Future<void> Function() call, String what) async {
    try {
      await call();
      debugPrint('DispatcharrDvr: $what');
    } on DispatcharrException catch (e) {
      debugPrint('DispatcharrDvr: $what refused (HTTP ${e.status})');
      throw _refusal(e);
    } finally {
      recordingsChanged.value++;
    }
  }

  static const pollEvery = Duration(seconds: 150);
  static const _soon = Duration(minutes: 10);

  static const _stuck = Duration(minutes: 30);

  @visibleForTesting
  static bool Function()? debugForeground;

  static bool _onScreen() {
    final f = debugForeground;
    if (f != null) return f();
    try {
      final state = WidgetsBinding.instance.lifecycleState;
      return state == null ||
          state == AppLifecycleState.resumed ||
          state == AppLifecycleState.inactive;
    } catch (_) {
      return true;
    }
  }

  void _arm(Duration wait) {
    _pollTimer?.cancel();
    _pollTimer = Timer(wait, () => unawaited(checkRecordings()));
  }

  @visibleForTesting
  Future<void> checkRecordings({DateTime? now}) async {
    _pollTimer?.cancel();
    _pollTimer = null;
    final l = _d.login.value;
    if (l == null) return;
    if (!(await access()).canView) return;
    if (!_onScreen()) {
      _arm(pollEvery);
      return;
    }
    final List<DispatcharrRecording> list;
    try {
      list = await _d.api.recordings(l);
      _pollFailures = 0;
    } catch (e) {

      if (++_pollFailures <= 5) _arm(pollEvery);
      return;
    }
    if (_d.login.value != l) return;
    _observe(list, now: now);
  }

  void _observe(List<DispatcharrRecording> list,
      {DateTime? now, bool bump = true}) {
    if (_d.login.value == null) return;
    final at = now ?? DateTime.now();
    final byId = {for (final r in list) r.id: r};
    for (final r in list) {
      if (_told.contains(r.id)) continue;
      if (r.running || (r.upcoming(at) && r.start.difference(at) <= _soon)) {
        _tracked[r.id] = r;
      }
    }
    final ended = <String>[];
    for (final id in _tracked.keys.toList()) {
      final r = byId[id];
      if (r == null) {
        _tracked.remove(id);
        continue;
      }
      if (r.running || r.upcoming(at)) {
        _tracked[id] = r;
        continue;
      }
      _tracked.remove(id);
      if (!_told.add(id)) continue;
      ended.add('$id ${r.status.isEmpty ? 'never started' : r.status}');
      TopNotice.show(
          r.status == 'interrupted'
              ? tr(
                  'A recording on the Dispatcharr server stopped early. What it recorded is in Recordings.')
              : r.finished
                  ? tr('A recording on the Dispatcharr server is ready.')
                  : tr('A recording on the Dispatcharr server failed.'),
          duration: const Duration(seconds: 6));
    }
    if (ended.isNotEmpty) {
      debugPrint('DispatcharrDvr: recordings ended: ${ended.join(', ')}');
      if (bump) recordingsChanged.value++;
    }
    if (!_watching) return;
    final busy = list.any((r) => r.running && at.difference(r.end) < _stuck) ||
        list.any((r) => r.upcoming(at) && r.start.difference(at) <= _soon) ||
        _tracked.values
            .any((r) => !r.end.isAfter(at) && at.difference(r.end) < _stuck);
    if (busy) {
      _arm(pollEvery);
      return;
    }
    DateTime? next;
    for (final r in list) {
      if (!r.upcoming(at)) continue;
      if (next == null || r.start.isBefore(next)) next = r.start;
    }
    for (final r in _tracked.values) {
      if (next == null || r.start.isBefore(next)) next = r.start;
    }
    if (next == null) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _arm(next.difference(at) - _soon);
  }
}
