# Afterglow TV

Afterglow TV is a fork of [VesperTV](https://github.com/NoXqc/VesperTV) by NoXqc and contributors (GPL-3.0). It is not VesperTV, it is not an official VesperTV release, and it is not endorsed by that project. The player itself — live TV, the guide, movies and shows, the Media Hub, profiles, and the remote — comes from upstream. This document is the record of what this fork keeps, and of every change made on top of it.

Upstream copyright notices stay in the tree. The VesperTV name and logo are trademarks and are not covered by the GPL. See [FORK.md](FORK.md), [TRADEMARKS.md](TRADEMARKS.md), [LICENSE](LICENSE), and [SECURITY_AUDIT.md](SECURITY_AUDIT.md).

Package name in `pubspec.yaml` is still `nox_iptv` (version 1.0.76+1256). Saved preference keys still use the upstream `vesper` and `nox` names on purpose. Renaming them would orphan settings on an existing install.

## What the project does

Afterglow TV is a media player for Android TV, Fire TV, phones, and Windows. It ships no channels and no movies. You bring the sources.

From upstream, the app still does all of this:

- **Live TV** from one or more M3U or Xtream Codes playlists, with favourites, hidden groups, catch-up where the provider offers it, recording on Android, and Multiview.
- **A programme guide** from the catalog API when it is configured, with the device XMLTV download filling any channel that copy does not cover.
- **Movies and shows** from each playlist, on that playlist's own refresh interval, kept in local SQLite.
- **Media Hub** rows from Jellyfin, Emby, Plex, Silo, and add-on catalogs, plus Trakt and Simkl.
- **Profiles**, a theme (palette, finish, focus, size, tabs, layout), stars, and hidden groups, each kept per viewer where upstream already did that.
- **Sports Trak**, Vesper AI (None, an OpenAI-compatible server, or Gemini), and the rest of the upstream settings.

Clocks show US Eastern Time on a 12-hour dial. The interface is US English only.

## How live TV stays current

Dispatcharr stays on the web. Group names and stream names are edited there. The TV app does not sign in to Dispatcharr.

```text
Dispatcharr Xtream playlist
        |
        |  worker, about every 15 minutes
        v
PostgreSQL  (one shared live catalog per account)
        |
        |  catalog API, ETag
        v
Afterglow TV  (local list; screen updates only when the list changed)
```

1. A background worker pulls Dispatcharr's Xtream output (`get_live_categories`, `get_live_streams`, plus VOD and series for the catalog). It does not call the Dispatcharr website login. It does not pull the old provider host.
2. The worker hashes the download. If the hash matches the last successful sync, it does not write PostgreSQL.
3. When the download did change, it writes one shared catalog for that account (`device_code` `__shared__`), then deletes older per-device copies of that account's channels, categories, and short EPG rows.
4. The TV never opens PostgreSQL. It calls the catalog API with the key and device token compiled into `lib/services/cloud_catalog_secret.dart`. That file is gitignored. The API password and the Dispatcharr password are not in the app.
5. The app asks for the live list about 45 seconds after the UI is up, then every 5 minutes. If the server says the list is unchanged (`304` / `If-None-Match`), the screen is left alone.
6. When the list did change, JSON parsing, channel building, and the fingerprint run off the UI isolate. The new list is shown only if that fingerprint differs from the list already on screen. Favourites are read once for that replace, not once per channel.
7. Launch does not wait for this download. The last local list is what you see first.

Movies and shows are still loaded from the local catalog on each playlist's own interval. The 5-minute check does not re-download them.

The programme guide is a separate pull. The worker reads the provider XMLTV file and stores the window the app can show (2 hours back, 36 hours ahead) in `cloud_epg`, marked `source = xmltv`. It does that on the same 15-minute cycle as the channel list, including when the channel list itself did not change. `GET /api/catalog/epg` returns that window, prefers those XMLTV rows over the older auto-parsed titles, and answers `304` when the body is unchanged. The app asks for it as soon as guide refresh starts, then every 15 minutes, and stores it locally as `cloud://catalog`. A gzip body is decoded before it is parsed. A later XMLTV download on the device skips channels that copy already filled.

That catalog copy is often a placeholder (the channel name on a four-hour block). After it, the app asks the playlist for each live stream's short guide (`get_short_epg`) and stores those rows under the guide channel id the stream reports. It then reads the panel's full guide at `/output/epg` (no login). When a live channel's name matches a guide channel that lists episode titles (`S7.E3 · Debbie`), the app points that channel at the episode list. A name match needs the same show after a leading `24/7` or `CM:` and a trailing `HD` or `FHD` are removed, and at least three episode titles, with one winner. The grid also looks up that episode list for a channel whose own rows have no `S#E#` title, including a name that does not start with `24/7`. A hand-picked guide link is left alone. Channels the full guide does not list as episodes stay on the short guide, which is often an hourly "show 24/7" block.

A station is not treated as a 24/7 show. A one-word name (ESPN), or a name that includes TV, News, Network, or Channel, and whose saved titles are only that name, is pointed at the same-name guide channel that has at least three real programmes. Peachtree TV is that case. A name that starts with `24/7` or `CM:` is not a station, so Futurama and Brooklyn Nine-Nine stay on the episode list. On a row that also has a real programme, a title that is only the channel name is hidden. An episode title wins over an hourly block on the same row. A later guide update does not delete those episode rows and does not replace them with the short guide. A full-guide pass that finds no winners leaves the episode rows already stored. The catalog guide, the short guide, and `/output/epg` start together. Favorites are the first short-guide requests, twenty at a time. The rest of the short guide continues after that, four at a time, and does not hold the screen. The grid's left edge is the current 30-minute slot. "Loading guide…" clears when the first listings are saved. Opening the app paints the programmes already saved on the device before the database is read again.

If the catalog secret is missing, live lists fall back to talking to the playlist server directly, which is the upstream path.

## Changes made in this fork

### 1. Identity

- The app name is Afterglow TV. The Android application id is `app.afterglow.tv`, so it installs beside official VesperTV.
- The icon and TV banner are this fork's (`assets/icon/`).
- Preference key names were not renamed.

### 2. Time and language

- Every clock, programme time, and game time shown to you is US Eastern (EST/EDT), 12-hour, with AM/PM.
- The language picker and the 24-hour clock switch are gone. A stored 24-hour value is ignored.
- See `lib/utils/eastern_time.dart` and `lib/utils/time_format.dart`.

### 3. No use of upstream's servers

Pairing, transfer, sync, the update check, sports-helper downloads, and the device-defaults feed no longer call VesperTV's hosts. Those addresses are non-resolving placeholders until this fork runs its own. Wi-Fi transfer on the local network is unchanged. Details are in [FORK.md](FORK.md).

### 4. Live catalog from Dispatcharr, through PostgreSQL

- `lib/services/cloud_catalog.dart` reads the live list from the catalog API.
- `lib/services/playlist_manager.dart` uses that path for `refreshLiveLists` whenever the catalog secret is configured, and does not also download the Xtream live list from the provider.
- The worker and API (the `olympus-api` / `olympus-worker` services on the catalog host) were changed so the playlist source is Dispatcharr's Xtream output, the catalog is shared per account, and unchanged syncs skip the database write. The API answers `304` when the live body is unchanged.
- The old one-time enrollment server (OTP provisioning, admin provisioning screens, `tools/provisioning_server`) was removed. Everyday use does not sign the TV into Dispatcharr.

### 5. `_Favorites` becomes Favorites

Dispatcharr will not let a group be named Favorites. A group named `_Favorites` (also `favorites` or `favourites`, with or without one leading underscore and surrounding spaces) is merged into the app's Favorites list and is not shown as its own category.

Stars you set on the device stay separate. They are the channel favourite flag plus the saved favourite ids.

`US Favorites` does not match. A group with that name stays a normal category.

The Live TV label for that merged list is Favorites. Movie and show rows still use the upstream spelling Favourites.

### 6. Set up another device

**Settings > Playlists & sources > Set up another device.**

On the TV that is already configured, **Create a code on this device** asks the catalog API for a 6-digit code. The code is shown as large boxes, three and three, so it can be read from the couch. It lasts 10 minutes and works once.

On the new TV, the same screen has number buttons (and accepts the number keys). **OK** applies the code. There is no text field and no on-screen keyboard for the code.

The code copies:

- Playlist logins, including passwords
- Every Emby server and every Jellyfin server, including each profile's on/off choice for those sources
- Stars, favourite series, favourite groups, and favourite live order
- Hidden groups, hidden channels, shown groups, group locks, and per-playlist hidden groups
- Viewer profiles and the theme: palette, refined finish, focus, UI size, compact UI, tabs, layout, minimalist, textures, and group colours
- The Jellyseerr address and API key

It does not copy WireGuard or the music server.

While the copy runs, the screen checks off each step: reading the code, playlists, Emby and Jellyfin, stars, hidden groups, theme, Jellyseerr. When those are saved, you can leave the screen. Theme, stars, hidden groups, both media servers, and Jellyseerr are already in use. Channel lists keep opening in the background and show up as each playlist finishes.

The API routes are `POST /api/setup/share` and `POST /api/setup/claim`. The payload is sealed with the API's existing secret encryption. A wrong or expired code is rejected.

### 7. Jellyseerr

**Settings > Playlists & sources > Jellyseerr.**

You enter your Jellyseerr address and its API key. **Save** checks that the server accepts the key. **Search** stores the address and key if they changed, then searches once. It does not make a second "is the key valid" call first. Searches and requests reuse one HTTP connection. Posters are decoded at the size shown on screen.

**Request** sends the movie, or every season of the show, to that Jellyseerr. Sonarr, Radarr, and SABnzbd stay configured on the Jellyseerr server. Their logins are not stored in Afterglow TV.

The address and key are saved on the device and are included in **Set up another device**.

### 8. Other fork edits

- Vesper AI offers None, an OpenAI-compatible server, or Gemini. The Claude / Anthropic provider was removed. A saved Anthropic choice falls back to None.
- A credential-handling review of the inherited code is in [SECURITY_AUDIT.md](SECURITY_AUDIT.md).

### 9. Updates since the initial commit

These are the edits that are in the tree and not yet pushed. The catalog API and worker changes in the guide item run on the host; they are not files in this repository.

**Programme guide from the stream and the full EPG.** `CloudCatalog.fetchGuide` still calls `GET /api/catalog/epg`, and empty or failed responses do not wipe the guide already on the device. `EpgService` then loads `get_short_epg` for each shown live stream (titles that are base64 are decoded) and replaces only that source's placeholder rows. It does not delete an `S#E#` list, and it does not write an hourly title over a channel that already has one. It downloads `/output/epg` and, when the name match above succeeds, stores that show's programmes and sets an automatic guide link on the live channel. Brooklyn Nine-Nine is the case this was checked against: the favorite's own id only has an hourly block, and the episode clock (`S7.E3 · Pimemento`) is the full guide's show channel. Closing the app and opening it again shows those saved titles first. The what-is-on-now copy is `epg_on_now`. The full database read fills in behind it.

**Add Playlist progress, then the home screen.** Live TV, movies, and shows download at the same time. Each lane shows a percent that steps by 5, from the bytes received, or from the entry count when the server sends no size, plus the number of entries. The lanes are not megabytes. When all three read 100%, the TV home opens. Saving movies and shows continues after that first paint, so the progress page does not sit on 100% while the catalogs are written.

**Live TV group order.** With no saved sort, the groups column is A–Z. Every category whose name starts with `24/7`, except one whose name contains `VOD`, is one group named `24/7 Channels`, and that group's channels are A–Z until someone moves a channel by hand. `24/7 | Ultimate VOD` stays its own group. Directly under Catch-up, in order: Local ABC, Local CBS, Local CW & MY, Local FOX, Local IND, Local NBC, Local PBS, NCAA BASEBALL, NCAA MEN's BASKETBALL, NCAAF, NHL, NFHS Network, SEC+ / ACC EXTRA, ESPN+, Disney+ Events, then every group whose name starts with `NFL`. Groups whose name starts with `18+` are last.

**TV keyboard.** On Android TV the center button is Enter. The keyboard opens on that key press, not on the release. The release is left for Android, because consuming it left both the laptop keyboard and the on-screen keyboard unable to type. While the field is open, letter and number keys are inserted into the field. Arrow keys still move the cursor.

**GitHub Actions.** The iOS, Linux, macOS, and test workflows no longer start on push or pull request. Each still runs with `workflow_dispatch`. That change takes effect only after it is pushed.

**Live TV opens on Favorites.** Choosing the Live TV tab selects the Favorites group.

**Back returns to that group.** Opening a channel remembers the group that was on screen. Back from the player, and back from the guide to the group list, highlights that group.

**Startup.** The first screen no longer waits to read the movie and show category files. Those load after Live TV is up. The groups column uses the saved live categories. Favorites are painted from a small saved list while the full live file loads off the UI isolate and replaces that first view. The last channel starts as soon as the playlist is known, while that file is still loading. The device checks that used to run one after another now run together.

**Playback.** Full screen opens with no route animation. Moving between the group list and the guide does not wait on a slide. A highlighted channel starts its preview after a short pause. A second play of the channel that is already starting joins that playback instead of restarting it. A live channel change keeps the same player, swaps the stream, and starts about one second behind live. It does not wait for the old stream to be released or for a slow connection check. The picture is attached as soon as the player exists.

**Release APK.** The installable build is `flutter build apk --release --target-platform android-arm,android-arm64`. It contains `armeabi-v7a` and `arm64-v8a` only. It is signed with the Afterglow TV upload key on this machine. `android/app/upload-keystore.jks` and `android/key.properties` are gitignored. Install that APK over the copy already on the device. Do not uninstall first.

**Playback packages.** Android playback stays on `video_player_hdr`, now 2.1.0. The copy in `third_party/video_player_hdr` has `kotlin-android` removed from its Gradle file so the Android Gradle Plugin's built-in Kotlin compiles it and the old Kotlin Gradle Plugin warning is gone. Call sites use the 2.1.0 API: `viewType` is a constructor argument, `initialize()` takes no arguments, and `textureId` is `playerId`. Desktop window code imports `package:window_manager/legacy.dart` for `window_manager` 0.7. Direct dependencies that had a newer release were raised with it (`xml` 7.2.0, `cupertino_icons` 2.0.0, `cached_network_image` 4.1.1, `flutter_lints` 6.0.0). The Android build uses Gradle 9.5.0, Android Gradle Plugin 9.3.1, and Kotlin 2.4.20.

## Where the new code lives

| Piece | Path |
| --- | --- |
| Catalog client (live list and guide) | `lib/services/cloud_catalog.dart` |
| Guide pull (catalog, short EPG, full EPG) | `lib/services/epg_service.dart` |
| Short EPG client | `lib/services/xtream_api_service.dart` (`shortGuide`) |
| 24/7 merge and pinned groups | `lib/utils/live_group_layout.dart` |
| Download lanes and home handoff | `lib/services/playlist_session.dart`, `lib/screens/catalog_sync_screen.dart` |
| TV text keyboard | `lib/widgets/tv_text_field_gate.dart` |
| Android player (vendored 2.1.0) | `third_party/video_player_hdr` |
| Catalog address and device token (not committed) | `lib/services/cloud_catalog_secret.dart` |
| `_Favorites` merge | `lib/services/dispatcharr.dart` (`isDispatcharrFavoritesGroup`) |
| Live refresh schedule | `lib/main.dart` (`_startBackgroundRefresh`) |
| Device setup copy | `lib/services/device_setup.dart` |
| Device setup screen | `lib/screens/settings/device_setup_screen.dart` |
| Jellyseerr client | `lib/services/jellyseerr.dart` |
| Jellyseerr screen | `lib/screens/settings/jellyseerr_screen.dart` |
| Settings entries | `lib/screens/settings/settings_catalog.dart` |

The catalog API and worker are not in this repository. They run as the `olympus-api` and `olympus-worker` containers. Code changes there are copied into the API image and rebuilt with `docker compose up -d --build olympus-api` (and the worker image when the worker changed). Rebuilding the API does not need a worker restart.

## Build

```text
flutter build apk --release --target-platform android-arm,android-arm64
```

The release APK is `build/app/outputs/flutter-apk/app-release.apk`. Copy it where the set-top box downloads it, then install over the existing Afterglow TV. The upload key is the one in `android/key.properties`. An older install does not have the guide, Favorites, or device-setup behavior described above.

`dart analyze` is the check used on these edits. `flutter test` needs Windows Developer Mode (symlink support) and was not run here.

## License

GPL-3.0, the same as upstream, with the [App Store exception](APP_STORE_EXCEPTION.md). Contributions come under both. Forks must use their own name and icon and must not use `pair.vespertv.app`.
