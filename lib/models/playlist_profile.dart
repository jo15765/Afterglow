import '../utils/constants.dart';

class PlaylistProfile {
  PlaylistProfile({
    required this.id,
    required this.name,
    required this.mode,
    this.m3uUrl,
    this.epgUrl,
    this.xtreamServer,
    this.xtreamUsername,
    this.xtreamPassword,
    this.enabled = true,
    required this.sortOrder,
    this.liveSortOrder,
    this.vodSortOrder,
    this.seriesSortOrder,
    this.syncFrequencyDays = AppConstants.defaultSyncFrequencyDays,
    this.syncFrequencyHours,
    this.autoSync = false,
    this.liveHls = false,
    required this.createdAt,
    this.expiresAt,
    this.maxConnections,
    this.unlimitedConnections = false,
    this.serverTimeOffsetMinutes,
    List<String>? backupServers,
    this.lastWorkingServer,
    List<String>? extraEpgUrls,
    this.playlistEpgUrls,
    this.localFile = false,
    this.userAgentPreset,
    this.userAgentCustom,
  })  : backupServers = backupServers ?? <String>[],
        extraEpgUrls = extraEpgUrls ?? <String>[];

  final String id;

  final String name;

  final String mode;

  final String? m3uUrl;
  final String? epgUrl;
  final String? xtreamServer;
  final String? xtreamUsername;
  final String? xtreamPassword;

  bool enabled;

  int sortOrder;

  int? liveSortOrder;
  int? vodSortOrder;
  int? seriesSortOrder;

  int sortOrderFor(String tabCategory) => switch (tabCategory) {
        'tv' => liveSortOrder ?? sortOrder,
        'vod' => vodSortOrder ?? sortOrder,
        'series' => seriesSortOrder ?? sortOrder,
        _ => sortOrder,
      };

  int syncFrequencyDays;

  int? syncFrequencyHours;
  int get syncIntervalHours =>
      syncFrequencyHours != null && syncFrequencyHours! > 0
          ? syncFrequencyHours!
          : syncFrequencyDays * 24;
  Duration get syncInterval => Duration(hours: syncIntervalHours);

  bool autoSync;

  bool liveHls;

  final DateTime createdAt;

  DateTime? expiresAt;

  int? maxConnections;

  bool unlimitedConnections;

  int? serverTimeOffsetMinutes;

  List<String> backupServers;

  List<String> extraEpgUrls;

  static const maxExtraGuides = 15;

  final List<String>? playlistEpgUrls;

  final bool localFile;

  final String? userAgentPreset;

  final String? userAgentCustom;

  List<String> get mainEpgUrls => (epgUrl?.isNotEmpty ?? false)
      ? [epgUrl!]
      : (playlistEpgUrls ?? const <String>[]);

  List<String> get guideUrls => {...mainEpgUrls, ...extraEpgUrls}.toList();

  String? lastWorkingServer;

  List<String> get serverCandidates {
    final configured = <String>[
      if (xtreamServer != null && xtreamServer!.isNotEmpty) xtreamServer!,
      ...backupServers.where((s) => s.isNotEmpty),
    ];
    final last = lastWorkingServer;
    return <String>{
      if (last != null && configured.contains(last)) last,
      ...configured,
    }.toList();
  }

  PlaylistProfile copyWith({
    String? name,
    String? mode,
    String? m3uUrl,
    String? epgUrl,
    String? xtreamServer,
    String? xtreamUsername,
    String? xtreamPassword,
    bool? enabled,
    int? sortOrder,

    int? liveSortOrder,
    bool clearLiveSortOrder = false,
    int? vodSortOrder,
    bool clearVodSortOrder = false,
    int? seriesSortOrder,
    bool clearSeriesSortOrder = false,
    int? syncFrequencyDays,
    int? syncFrequencyHours,
    bool? autoSync,
    bool? liveHls,
    DateTime? expiresAt,
    int? maxConnections,
    bool? unlimitedConnections,
    List<String>? backupServers,
    String? lastWorkingServer,
    List<String>? extraEpgUrls,
    List<String>? playlistEpgUrls,
    bool? localFile,
    String? userAgentPreset,
    String? userAgentCustom,

    bool clearUserAgent = false,
  }) =>
      PlaylistProfile(
        id: id,
        name: name ?? this.name,
        mode: mode ?? this.mode,
        m3uUrl: m3uUrl ?? this.m3uUrl,
        epgUrl: epgUrl ?? this.epgUrl,
        xtreamServer: xtreamServer ?? this.xtreamServer,
        xtreamUsername: xtreamUsername ?? this.xtreamUsername,
        xtreamPassword: xtreamPassword ?? this.xtreamPassword,
        enabled: enabled ?? this.enabled,
        sortOrder: sortOrder ?? this.sortOrder,
        liveSortOrder:
            clearLiveSortOrder ? null : (liveSortOrder ?? this.liveSortOrder),
        vodSortOrder:
            clearVodSortOrder ? null : (vodSortOrder ?? this.vodSortOrder),
        seriesSortOrder: clearSeriesSortOrder
            ? null
            : (seriesSortOrder ?? this.seriesSortOrder),
        syncFrequencyDays: syncFrequencyDays ?? this.syncFrequencyDays,
        syncFrequencyHours: syncFrequencyHours ??
            (syncFrequencyDays != null ? null : this.syncFrequencyHours),
        autoSync: autoSync ?? this.autoSync,
        liveHls: liveHls ?? this.liveHls,
        createdAt: createdAt,
        expiresAt: expiresAt ?? this.expiresAt,
        maxConnections: maxConnections ?? this.maxConnections,
        unlimitedConnections: unlimitedConnections ?? this.unlimitedConnections,
        serverTimeOffsetMinutes: serverTimeOffsetMinutes,
        backupServers: backupServers ?? List<String>.from(this.backupServers),
        lastWorkingServer: lastWorkingServer ?? this.lastWorkingServer,
        extraEpgUrls: extraEpgUrls ?? List<String>.from(this.extraEpgUrls),
        playlistEpgUrls: playlistEpgUrls ?? this.playlistEpgUrls,
        localFile: localFile ?? this.localFile,
        userAgentPreset:
            clearUserAgent ? null : (userAgentPreset ?? this.userAgentPreset),
        userAgentCustom:
            clearUserAgent ? null : (userAgentCustom ?? this.userAgentCustom),
      );

  PlaylistProfile withLogin({
    required String name,
    required String mode,
    String? m3uUrl,
    String? epgUrl,
    String? xtreamServer,
    String? xtreamUsername,
    String? xtreamPassword,
    bool localFile = false,
  }) {
    final sameAccount = mode == this.mode &&
        xtreamServer == this.xtreamServer &&
        xtreamUsername == this.xtreamUsername;
    final sameList = mode == this.mode && m3uUrl == this.m3uUrl;
    return PlaylistProfile.fromJson({
      ...toJson(),
      'name': name,
      'mode': mode,
      'm3uUrl': m3uUrl,
      'epgUrl': epgUrl,
      'xtreamServer': xtreamServer,
      'xtreamUsername': xtreamUsername,
      'xtreamPassword': xtreamPassword,
      'localFile': localFile,
      if (!sameAccount) ...{
        'expiresAt': null,
        'maxConnections': null,
        'unlimitedConnections': false,
        'serverTimeOffsetMinutes': null,
        'lastWorkingServer': null,
      },
      if (!sameList) 'playlistEpgUrls': null,
    });
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'mode': mode,
        'm3uUrl': m3uUrl,
        'epgUrl': epgUrl,
        'xtreamServer': xtreamServer,
        'xtreamUsername': xtreamUsername,
        'xtreamPassword': xtreamPassword,
        'enabled': enabled,
        'sortOrder': sortOrder,
        'liveSortOrder': liveSortOrder,
        'vodSortOrder': vodSortOrder,
        'seriesSortOrder': seriesSortOrder,
        'syncFrequencyDays': syncFrequencyDays,
        if (syncFrequencyHours != null)
          'syncFrequencyHours': syncFrequencyHours,
        'autoSync': autoSync,
        if (liveHls) 'liveHls': true,
        'createdAt': createdAt.toIso8601String(),
        'expiresAt': expiresAt?.toIso8601String(),
        'maxConnections': maxConnections,
        if (unlimitedConnections) 'unlimitedConnections': true,
        if (serverTimeOffsetMinutes != null)
          'serverTimeOffsetMinutes': serverTimeOffsetMinutes,
        'backupServers': backupServers,
        'lastWorkingServer': lastWorkingServer,
        if (extraEpgUrls.isNotEmpty) 'extraEpgUrls': extraEpgUrls,
        if (playlistEpgUrls != null) 'playlistEpgUrls': playlistEpgUrls,

        if (localFile) 'localFile': true,
        if (userAgentPreset != null) 'userAgentPreset': userAgentPreset,
        if (userAgentCustom != null) 'userAgentCustom': userAgentCustom,
      };

  factory PlaylistProfile.fromJson(Map<String, dynamic> json) =>
      PlaylistProfile(
        id: json['id'] as String,
        name: json['name'] as String,
        mode: json['mode'] as String,
        m3uUrl: json['m3uUrl'] as String?,
        epgUrl: json['epgUrl'] as String?,
        xtreamServer: json['xtreamServer'] as String?,
        xtreamUsername: json['xtreamUsername'] as String?,
        xtreamPassword: json['xtreamPassword'] as String?,
        enabled: json['enabled'] as bool? ?? true,
        sortOrder: json['sortOrder'] as int? ?? 0,
        liveSortOrder: json['liveSortOrder'] as int?,
        vodSortOrder: json['vodSortOrder'] as int?,
        seriesSortOrder: json['seriesSortOrder'] as int?,
        syncFrequencyDays: json['syncFrequencyDays'] as int? ??
            AppConstants.defaultSyncFrequencyDays,
        syncFrequencyHours: json['syncFrequencyHours'] as int?,
        autoSync: json['autoSync'] as bool? ?? false,
        liveHls: json['liveHls'] as bool? ?? false,
        createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
            DateTime.now(),
        expiresAt: json['expiresAt'] == null
            ? null
            : DateTime.tryParse(json['expiresAt'] as String),
        maxConnections: json['maxConnections'] as int?,
        unlimitedConnections: json['unlimitedConnections'] == true,
        serverTimeOffsetMinutes: json['serverTimeOffsetMinutes'] as int?,
        backupServers: (json['backupServers'] as List?)
                ?.map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList() ??
            <String>[],
        lastWorkingServer: json['lastWorkingServer'] as String?,
        extraEpgUrls: (json['extraEpgUrls'] as List?)
                ?.map((e) => e.toString())
                .where((s) => s.isNotEmpty)
                .toList() ??
            <String>[],
        playlistEpgUrls: (json['playlistEpgUrls'] as List?)
            ?.map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList(),
        localFile: json['localFile'] == true,
        userAgentPreset: _text(json['userAgentPreset']),
        userAgentCustom: _text(json['userAgentCustom']),
      );

  static String? _text(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  bool get isXtream => mode == 'xtream';
}
