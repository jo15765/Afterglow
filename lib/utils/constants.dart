import 'package:flutter/material.dart';

import '../models/cyberpunk_palette.dart';

class AppConstants {
  static const String keyAutoTrailers = 'vesper_auto_trailers';
  static const String keyCardTrailers = 'vesper_card_trailers';

  static const String appName = 'Afterglow TV';

  static const String sportsTabName = 'Sports Trak';
  static const Color seedColor = Colors.deepPurple;

  static const double tvLayoutWidthThreshold = 1200;

  static const String defaultLayoutMode = String.fromEnvironment(
    'DEFAULT_LAYOUT_MODE',
    defaultValue: 'auto',
  );

  static const String defaultGuideViewMode = 'timeline';

  static const String keyM3uUrl = 'nox_m3u_url';
  static const String keyEpgUrl = 'nox_epg_url';
  static const String keyRefreshInterval = 'nox_refresh_interval_minutes';

  static const String keyRefreshHourly = 'vesper_refresh_hourly';
  static const String keyTmdbApiKey = 'nox_tmdb_api_key';

  static const String keyArchivePosterPattern = 'vesper_archive_poster_pattern';

  static const String keyDispatcharr = 'vesper_dispatcharr';
  static const String keyDispatcharrSources = 'vesper_dispatcharr_sources';
  static const String keyTuliprox = 'vesper_tuliprox';
  static const String keyTuliproxFound = 'vesper_tuliprox_found';
  static const String keyProviderExpiryNoticeDay =
      'vesper_provider_expiry_notice_day';
  static const String keyStreamBadgesUrl = 'vesper_stream_badges_url';

  static const String keyMyLiveStyles = 'vesper_live_styles_mine';
  static const String keyStreamBadgesFetched = 'vesper_stream_badges_fetched';
  static const String keyStreamBadgesOn = 'vesper_stream_badges_on';

  static const String keyAddons = 'vesper_addons';

  static const String keyArchiveSources = 'vesper_archive_sources';

  static const String keyArchiveSourcePrefs = 'vesper_archive_source_prefs';
  static const String keyArchiveCinemetaCatalog =
      'vesper_archive_cinemeta_catalog';

  static const String keyArchiveHistory = 'vesper_archive_history';

  static const String keyArchiveFavorites = 'vesper_archive_favorites';
  static const String keyArchiveRecentSearches =
      'vesper_archive_recent_searches';

  static const String keyOnlineSubtitleLangs = 'vesper_online_sub_langs';

  static const String keySeriesSubtitles = 'vesper_series_subs';
  static const String keyPreferredAudioLanguage = 'vesper_audio_language';
  static const String keyPreferredSubtitleLanguage = 'vesper_subtitle_language';
  static const String keyAudioTrackChoices = 'vesper_audio_choices';
  static const String keyWhatsNewTmdbLastRefreshed =
      'nox_whats_new_tmdb_last_refreshed';

  static const String keyWhatsNewVodIds = 'nox_whats_new_vod_ids';
  static const String keyWhatsNewSeriesIds = 'nox_whats_new_series_ids';
  static const String keyWhatsNewBuiltFor = 'nox_whats_new_built_for';
  static const String keyFavorites = 'nox_favorites';
  static const String keyFavoriteSeries = 'nox_favorite_series';
  static const String keyHiddenGroups = 'nox_hidden_groups';

  static const String keyGroupLocks = 'vesper_group_locks';

  static const String keyPlaylistDns = 'vesper_playlist_dns';

  static const String keyWireGuardTunnels = 'vesper_wireguard_tunnels';
  static const String keyWireGuardPlaylists = 'vesper_wireguard_playlists';

  static const String keyMusicServer = 'vesper_music_server';

  static const String keyShownGroups = 'nox_shown_groups';

  static const String keyHiddenChannels = 'nox_hidden_channels';

  static const String keyPlaylistEdits = 'nox_playlist_edits';

  static const String keyCopyFallback = 'vesper_copy_fallback';

  static const String keyConnectionCheck = 'vesper_connection_check';

  static const String keyExternalPlayer = 'vesper_external_player';

  static const String keyExternalPlayerMode = 'vesper_external_player_mode';

  static const String keyExternalPlayerApp = 'vesper_external_player_app';

  static const String keyExternalPlayerAppLabel =
      'vesper_external_player_app_label';

  static const String keyExternalPlayerVlcTold =
      'vesper_external_player_vlc_told';

  static const String keyCrossPlaylistFallback =
      'vesper_cross_playlist_fallback';

  static const String keyMergePlaylists = 'vesper_merge_playlists';

  static const String keyLiveBufferMs = 'vesper_live_buffer_ms';

  static const String keyReadAhead = 'vesper_read_ahead';

  static const String keyLiveRewindMinutes = 'vesper_live_rewind_min';

  static const String keyAppleTvRender1080 = 'vesper_atv_render_1080';

  static const String keyPlayerEngine = 'vesper_player_engine';

  static const String keySkipSeconds = 'vesper_skip_seconds';

  static const String keyRecentChannelsGroup = 'vesper_recent_channels_group';

  static const String cacheFileLiveFirstSeen = 'live_first_seen';

  static const String keyEpgIdOverrides = 'nox_epg_id_overrides';

  static const String keyChannelLinks = 'nox_channel_links';

  static const String keyAutoPairedChannelLinks = 'nox_auto_paired_links';
  static const String keyAutoPairedEpgOverrides = 'nox_auto_paired_epg';
  static const String keyFavoritedGroups = 'nox_favorited_groups';

  static const String keyGroupColors = 'vesper_group_colors';

  static const String keyGroupOrder = 'nox_group_order';

  static const String keyChannelOrder = 'nox_channel_order';

  static const String keyFavoriteLiveOrder = 'vesper_favorite_live_order';
  static const String keyFavoriteLiveSort = 'vesper_favorite_live_sort';

  static const String keySavedLiveKeys = 'vesper_saved_live_keys';

  static const String keySavedLineKeys = 'vesper_saved_line_keys';

  static const String keyLiveListGen = 'vesper_live_list_gen';

  static const String keySavedLiveGen = 'vesper_saved_live_gen';

  static const String keyMyGroups = 'nox_my_groups';

  static const String keyHiddenPlaylistGroups = 'vesper_hidden_playlist_groups';

  static const String keyPlaylistsOff = 'vesper_playlists_off';
  static const String keyRecentSearches = 'nox_recent_searches';

  static const String keySearchViews = 'vesper_search_views';

  static const String keyPlaylists = 'nox_playlists';

  static const String keyMigratedToMultiPlaylist =
      'nox_migrated_multi_playlist';
  static const String keyEpgCache = 'nox_epg_cache';
  static const String keyEpgLastUpdated = 'nox_epg_last_updated';
  static const String keyLastChannelId = 'nox_last_channel_id';
  static const String keyLastPositionPrefix = 'nox_last_position_';
  static const String keyLastDurationPrefix = 'nox_last_duration_';

  static const String mainViewerId = 'main';
  static const String keyViewerProfiles = 'nox_viewer_profiles';
  static const String keyActiveViewerId = 'nox_active_viewer';
  static const String keyParentalPin = 'nox_parental_pin';

  static const String keyProfileRelock = 'vesper_profile_relock';
  static const String keyPinFailCount = 'nox_pin_fail_count';
  static const String keyPinLockedUntil = 'nox_pin_locked_until';

  static const String keyFavoritesDbReconciled = 'nox_fav_db_reconciled';

  static const String viewerKeySuffix = '__vp_';

  static const String keyLastFullSyncAt = 'nox_last_full_sync_at';

  static const String keyXtreamListFailed = 'vesper_xtream_list_failed';

  static const String keyXtreamSwitchChecked = 'vesper_xtream_switch_checked';

  static const String keySyncFrequencyDays = 'nox_sync_frequency_days';
  static const int defaultSyncFrequencyDays = 3;
  static const List<int> syncFrequencyHoursOptions = [
    1,
    3,
    6,
    24,
    72,
    168,
    240,
    336,
  ];

  static const String keyPlaylistMode = 'nox_playlist_mode';
  static const String keyXtreamServer = 'nox_xtream_server';
  static const String keyXtreamUsername = 'nox_xtream_username';
  static const String keyXtreamPassword = 'nox_xtream_password';

  static const String keyShowClock = 'nox_show_clock';
  static const String keyPlayerClock = 'vesper_player_clock';
  static const String keyMultiviewHideTips = 'vesper_multiview_hide_tips';
  static const String keyMultiviewFrameSaver = 'vesper_multiview_frame_saver';
  static const String keyMultiviewQuad = 'vesper_multiview_quad';
  static const String keyMultiviewMain = 'vesper_multiview_main';

  static const String keyMultiviewPip = 'vesper_multiview_pip';

  static const String keyMultiviewNine = 'vesper_multiview_nine';

  static const String keyMultiviewNineTipHidden =
      'vesper_multiview_nine_tip_hidden';

  static const String keyMultiviewPresets = 'vesper_multiview_presets';
  static const String keyResumeLastChannelAtStartup =
      'vesper_resume_last_channel_at_startup';

  static const String keyResumeLastChannelInGuide =
      'vesper_resume_last_channel_in_guide';
  static const String keyShowResumePill = 'vesper_show_resume_pill';

  static const String keyHideMoviesShows = 'vesper_hide_movies_shows';

  static const String keyHideMovies = 'vesper_hide_movies';
  static const String keyHideShows = 'vesper_hide_shows';
  static const String keyHideLiveTv = 'vesper_hide_live_tv';
  static const String keyHideSportsTrak = 'vesper_hide_sports_trak';

  static const String keySportsOff = 'vesper_sports_off';
  static const String keyHideWhatsNew = 'vesper_hide_whats_new';
  static const String keyHideArchive = 'vesper_hide_archive';
  static const String keyHideRecordings = 'vesper_hide_recordings';

  static const String keyHideMusic = 'vesper_hide_music';
  static const String keyMusicLibrary = 'vesper_music_library';
  static const String keyMusicHistory = 'vesper_music_history';
  static const String keyMusicQueue = 'vesper_music_queue';
  static const String keyMusicSettings = 'vesper_music_settings';
  static const String keyMusicLook = 'vesper_music_look';

  static const String keyMusicSound = 'vesper_music_sound';
  static const String keyHideCatchupGroup = 'vesper_hide_catchup_group';

  static const String keyHideHistoryGroup = 'vesper_hide_history_group';
  static const String keyHideMultiview = 'vesper_hide_multiview';
  static const String keyHideHome = 'vesper_hide_home';

  static const String keyShowFavouritesTab = 'vesper_show_favourites_tab';

  static const String keyOnDemandDefault = 'vesper_on_demand_default';

  static const String keyTabOrder = 'vesper_tab_order';

  static const String keyMinimalist = 'vesper_minimalist';
  static const String keyMinimalistBefore = 'vesper_minimalist_before';

  static const String keyMixFavoritePlaylists = 'vesper_mix_favorite_playlists';
  static const String keyShowGroupCounts = 'vesper_show_group_counts';

  static const String keyKeepGroupsOpen = 'vesper_keep_groups_open';
  static const String keyGroupsFollowFocus = 'vesper_groups_follow_focus';

  static const String keyPreviewBadges = 'vesper_preview_badges';

  static const String keyPanelKeepOpen = 'vesper_panel_keep_open';
  static const String keyPanelZapOnMove = 'vesper_panel_zap_on_move';

  static const String keyAutoBackup = 'vesper_auto_backup';

  static const String keyAutoBackupDays = 'vesper_auto_backup_days';

  static const String keyBackupICloud = 'vesper_backup_icloud';

  static const String keyHideVideoOnSports = 'vesper_hide_video_on_sports';
  static const String keyCompatVideo = 'vesper_compat_video';

  static const String keyDeviceDefaults = 'vesper_device_defaults';

  static const String keySportsDbRounds = 'vesper_sportsdb_rounds';

  static const String keyAudioPassthrough = 'vesper_audio_passthrough';

  static const String keyAudioDelayMs = 'vesper_audio_delay_ms';

  static const String keySubtitleDelays = 'vesper_subtitle_delays';

  static const String keyAiProvider = 'vesper_ai_provider';
  static const String keyAiModel = 'vesper_ai_model';
  static const String keyAiApiKey = 'vesper_ai_api_key';
  static const String keyAiBaseUrl = 'vesper_ai_base_url';

  static const String keyAiDevicePrefix = 'vesper_ai_dev_';
  static const String keyAiVoiceButton = 'vesper_ai_dev_voice_button';
  static const String keyAiLearnedKey = 'vesper_ai_dev_learned_key';
  static const String keyAiSpeakReplies = 'vesper_ai_dev_speak';
  static const String keyAiLinkSecret = 'vesper_ai_dev_link_secret';
  static const String keyAiLinkEnabled = 'vesper_ai_dev_link_on';
  static const String keyAiConfirmRemotePlay = 'vesper_ai_dev_confirm_play';
  static const String keyAiPhoneToken = 'vesper_ai_dev_phone_token';
  static const String keyAiShortcut = 'vesper_ai_dev_shortcut';

  static const String keyPlayOnTvPrefix = 'play_on_tv_dev_';

  static const String keyPlayOnTvOn = 'play_on_tv_dev_on';

  static const String keyPlayOnTvIdentity = 'play_on_tv_dev_identity';

  static const String keyPlayOnTvAllowed = 'play_on_tv_dev_allowed';

  static const String keyAiEditorUndo = 'vesper_ai_dev_editor_undo';

  static const String keyAiGuideUndo = 'vesper_ai_dev_guide_undo';

  static const String keyVesperWatchList = 'vesper_watchlist';

  static const String keyVideoMediaOverlay = 'vesper_video_media_overlay';

  static const String keyNativeVideoSurface = 'vesper_native_video_surface';

  static const String keyUiTexture = 'vesper_ui_texture';

  static const String keyMatchFrameRate = 'vesper_match_frame_rate';
  static const String keyMatch5060Only = 'vesper_match_5060_only';
  static const String keyMatchResolution = 'vesper_match_resolution';

  static const String keyLiveGroupSort = 'vesper_live_group_sort';

  static const String keySubtitleScale = 'vesper_subtitle_scale';

  static const String keySubtitleBackground = 'vesper_subtitle_background';
  static const String keySubtitleColour = 'vesper_subtitle_colour';
  static const String keySubtitleFont = 'vesper_subtitle_font';

  static const String keyStartSection = 'vesper_start_section';

  static const String keyMusicOnly = 'vesper_music_only';

  static const String keyMusicServerBackground =
      'vesper_music_server_background';

  static const String keyStartSectionPending = 'vesper_start_section_pending';

  static const String keyFastStartup = 'vesper_fast_startup';

  static const String keyAskBeforeExit = 'vesper_ask_before_exit';

  static const String keyLauncherRows = 'vesper_launcher_rows';

  static const String keyLauncherLive = 'vesper_launcher_live';

  static const String keyLauncherSearch = 'vesper_launcher_search';

  static const String keyLauncherState = 'vesper_launcher_state';

  static const String keyNextEpisodes = 'vesper_next_episodes';

  static const String keyCatchupPlaces = 'vesper_catchup_places';

  static const String keyFreeGuideLinks = 'vesper_free_guide_links';

  static const String keyGuideShifts = 'vesper_guide_shifts';

  static const String keyBackgroundSync = 'vesper_background_sync';

  static const String keyContentUpdates = 'vesper_content_updates';

  static const String keyAutoStart = 'vesper_auto_start';

  static const String keyContentUpdatesNextDue = 'vesper_content_next_due';

  static const String keyLaunchWithProfiles = 'vesper_launch_with_profiles';
  static const String keyDataPool = 'vesper_data_pool';

  static const String keyDataOverlay = 'vesper_data_overlay';
  static const String keyDataOverlayItems = 'vesper_data_overlay_items';
  static const String keyDataOverlayCorner = 'vesper_data_overlay_corner';
  static const String keyDataOverlayTransparency =
      'vesper_data_overlay_transparency';
  static const String keyDataOverlaySize = 'vesper_data_overlay_size';

  static const String keyDataOverlayShown = 'vesper_data_overlay_shown';

  static const String keyDataOverlayMultiview = 'vesper_data_overlay_multiview';

  static const String keyCatchupKeepPlaying = 'vesper_catchup_keep_playing';

  static const String keyCatchupTsPlaylists = 'vesper_catchup_ts_playlists';

  static const String keySkipSegments = 'vesper_skip_segments';
  static const String keyUpNextMode = 'vesper_up_next_mode';

  static const String keyReal4kChannels = 'vesper_real_4k_channels';

  static const String keyArchiveReadyWatch = 'vesper_hub_ready_watch';

  static const String keyCatalogSortPrefix = 'vesper_catalog_sort_';

  static const String keyRealDebridToken = 'vesper_real_debrid_token';
  static const String keyTorBoxKey = 'vesper_torbox_key';

  static const String keyJellyseerrUrl = 'vesper_jellyseerr_url';
  static const String keyJellyseerrKey = 'vesper_jellyseerr_key';
  static const String keyLastAutoBackup = 'vesper_last_auto_backup';

  static const String keySportsLeagues = 'vesper_sports_leagues';
  static const String keySportsChannelLists = 'vesper_sports_channel_lists';
  static const String keySportsPreferredCountries =
      'vesper_sports_preferred_countries';
  static const String keySportsPreferredPlaylist =
      'vesper_sports_preferred_playlist';
  static const String keySportsHideEmptyLeagues =
      'vesper_sports_hide_empty_leagues';
  static const String keySportsShowOdds = 'vesper_sports_show_odds';

  static const String keySportsHideRedZone = 'vesper_sports_hide_redzone';
  static const String keySportsCardSize = 'vesper_sports_card_size';
  static const String keySportsLayout = 'vesper_sports_layout';
  static const String keySportsAutoPlay = 'vesper_sports_auto_play';

  static const String keyHomeRows = 'vesper_home_rows';
  static const String keyHideProfiles = 'vesper_hide_profiles';

  static const String keyHomeMiniPlayer = 'vesper_home_mini_player';

  static const String keyHomeWhatsNew = 'vesper_home_whats_new';
  static const String keyHomeContinueApart = 'vesper_home_continue_apart';

  static const String keySearchSorts = 'vesper_search_sorts';

  static const String keyPlayedAt = 'vesper_played_at';

  static const String keyTraktPausedHidden = 'vesper_trakt_paused_hidden';

  static const String keyHubWhatsNew = 'vesper_hub_whats_new';

  static const String keyWallpaperOnProfiles = 'vesper_wallpaper_on_profiles';

  static const String keyRemoteButtons = 'vesper_remote_buttons';

  static const String keyPlayerArrows = 'vesper_player_arrows';
  static const String keySportsAddedLeagues = 'vesper_sports_added_leagues';
  static const String keySportsHideScores = 'vesper_sports_hide_scores';
  static const String keySportsMode = 'vesper_sports_mode';
  static const String keySportsChannelPicks = 'vesper_sports_channel_picks';
  static const String keyGoalsAlert = 'vesper_goals_alert';
  static const String keyGoalAlertDelay = 'vesper_goal_alert_delay';
  static const String keyTransparentPopups = 'vesper_transparent_popups';
  static const String keyMatchScoreAlerts = 'vesper_match_score_alerts';
  static const String keyLeagueGoalAlerts = 'vesper_league_goal_alerts';
  static const String keySportsFollowedTeams = 'vesper_sports_followed_teams';
  static const String keyGameReminders = 'vesper_game_reminders';
  static const String keyProgrammeReminders = 'vesper_programme_reminders';

  static const String keyEpisodeAlerts = 'vesper_episode_alerts';

  static const String keySportsFavoriteLeague = 'vesper_sports_favorite_league';

  static const String keyPaletteId = 'nox_palette_id';
  static const String keyRefinedFinish = 'vesper_refined_finish';

  static const String keyFocusStyle = 'vesper_focus_style';
  static const String keyViewerPalettesMigrated =
      'vesper_viewer_palettes_migrated';

  static const String keyViewerTabsMigrated = 'vesper_viewer_tabs_migrated';

  static const String keyLayoutMode = 'nox_layout_mode';

  static const String keyCloudTransfer = 'vesper_cloud_transfer';

  static const String keySyncHome = 'vesper_sync_home';

  static const String keyLanguage = 'vesper_language';

  static const String keyWindowsWindowed = 'vesper_windows_windowed';
  static const String keyWindowsBounds = 'vesper_windows_bounds';

  static const String keyDesktopVolume = 'vesper_desktop_volume';
  static const String keyDesktopMuted = 'vesper_desktop_muted';

  static const String keyVideoFill = 'vesper_video_fill';
  static const String keyVideoFit = 'vesper_video_fit';

  static const String keyTime24h = 'vesper_time_24h';

  static const String keySkippedUpdateVersion = 'vesper_skipped_update';

  static const String keyUpdateChannel = 'vesper_update_channel';

  static const String keyAppleTvTouch = 'vesper_tvos_touch';

  static const String keySplashGreeting = 'vesper_splash_greeting';

  static const String keyGuideViewMode = 'nox_guide_view_mode';

  static const String keyGuideFullVideo = 'vesper_guide_full_video';
  static const String keyGuideTransparency = 'vesper_guide_transparency';

  static const String keyPlayerMenuTransparency =
      'vesper_player_menu_transparency';
  static const String keyPlayerBarTransparency =
      'vesper_player_bar_transparency';
  static const String keyPlayerOptionsTransparency =
      'vesper_player_options_transparency';

  static const String keyPlayerOptionsOrder = 'vesper_player_options_order';

  static const String keyGuideExpanded = 'vesper_guide_expanded';
  static const String keyGuideCompact = 'vesper_guide_compact';

  static const String keyGuideRowDetails = 'vesper_guide_row_details';
  static const String keyGuideChannelNumbers = 'vesper_guide_channel_numbers';

  static const String keyProviderChannelNumbers =
      'vesper_provider_channel_numbers';

  static const String keyGuideTwoLineNames = 'vesper_guide_two_line_names';

  static const String keyGuideLogosOnly = 'vesper_guide_logos_only';

  static const String keyProgrammeArt = 'vesper_programme_art';

  static const String keyProgrammeArtCache = 'vesper_programme_art_cache';

  static const String keyGuideNameWidth = 'vesper_guide_name_width';

  static const String keyCompactUi = 'vesper_compact_ui';

  static const String keyUiSize = 'vesper_ui_size';

  static const String keyMainTabs = 'vesper_main_tabs';

  static const String keyColumnLines = 'vesper_column_lines';

  static const String keyFrostedTabBar = 'vesper_frosted_tab_bar';

  static const String keyHubHiddenRows = 'vesper_hub_hidden_rows';

  static const String keyGuideFocusPreview = 'vesper_guide_focus_preview';
  static const String keyExpandedBrowse = 'vesper_expanded_browse';

  static const String keyWideCards = 'vesper_wide_cards';

  static const String keyPlaylistEnabled = 'nox_playlist_enabled';

  static const List<CyberpunkPalette> cyberpunkPalettes = [

    CyberpunkPalette(
      id: 'minimal',
      label: 'Platinum',
      primary: Color(0xFFF0C75E),
      secondary: Color(0xFFC9781A),
      isMinimal: true,
    ),
    CyberpunkPalette(
      id: 'red_blue',
      label: 'Rosé',
      primary: Color(0xFFE5393F),
      secondary: Color(0xFF2979FF),
    ),
    CyberpunkPalette(
      id: 'purple_magenta',
      label: 'Neon Purple',
      primary: Color(0xFF7C3AED),
      secondary: Color(0xFFE91E8C),
    ),

    CyberpunkPalette(
      id: 'neon_green',
      label: 'Neon Green',

      primary: Color(0xFF2FD414),
      secondary: Color(0xFF00B86B),
      vivid: true,
    ),
    CyberpunkPalette(
      id: 'aqua',
      label: 'Aqua',
      primary: Color(0xFF22D3EE),
      secondary: Color(0xFF14B8A6),
      vivid: true,
    ),

    CyberpunkPalette(
      id: 'red',
      label: 'Red',
      primary: Color(0xFFF45145),
      secondary: Color(0xFFC52C42),
      vivid: true,
    ),
    CyberpunkPalette(
      id: 'blue',
      label: 'Blue',
      primary: Color(0xFF4C8DFF),
      secondary: Color(0xFF2563EB),
      vivid: true,
    ),

    CyberpunkPalette(
      id: 'graphite',
      label: 'Graphite',
      primary: Color(0xFF9BB0CC),
      secondary: Color(0xFF66778F),
      surface: Color(0xFF1D2024),
    ),
    CyberpunkPalette(
      id: 'dark_gold',
      label: 'Dark / Gold',
      primary: Color(0xFFC9A355),
      secondary: Color(0xFF7A5A22),
      highlight: Color(0xFFF6E2A8),
      trueBlack: true,
    ),
  ];

  static const String cacheFileM3uChannels = 'm3u_channels';

  static const String cacheFileM3uSource = 'm3u_source';

  static const String cacheFileM3uCatalog = 'm3u_catalog';
  static const String cacheFileLiveChannels = 'xtream_live_channels';
  static const String cacheFileLivePreview = 'xtream_live_preview';
  static const String cacheFileLiveCategories = 'xtream_live_categories';
  static const String cacheFileVodCategories = 'xtream_vod_categories';
  static const String cacheFileSeriesCategories = 'xtream_series_categories';

  static const String cacheFileEpgPrograms = 'epg_programs';
  static const String cacheFileEpgOnNow = 'epg_on_now';

  static const Duration epgPastRetention = Duration(hours: 2);
  static const Duration epgFutureWindow = Duration(hours: 36);

  static const int catchupEpgMaxDays = 7;

  static const int defaultRefreshIntervalMinutes = 720;
  static const int hourlyRefreshMinutes = 60;
  static const List<int> refreshIntervalOptions = [
    hourlyRefreshMinutes,
    180,
    360,
    720,
    1440,
  ];
}
