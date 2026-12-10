# Remote buttons (Settings > Backup & devices > Remote)

Owner, 2026-11-11: give the remote's spare buttons VesperTV actions, and let the full-screen player's
arrows be remapped (side drawer on Right, last channel on Left...). TV boxes only (`prefs.isTelevision`);
the section sits in **Backup & devices** (owner: a remote is a device), not Playback.

## Files
- `lib/services/remote_buttons.dart` - `RemoteButtons.instance`: storage cache (per `viewerGeneration`),
  key handling, learn mode, `RemoteAction.all` (ids are stored: never rename), `PlayerArrow`,
  `RemotePlayerTarget` (the open PlayerScreen registers itself).
- `lib/screens/remote_button_actions.dart` - `RemoteButtonActions.run`: what each action does. Sections go
  through `VesperHost.openSection` (TV home openers; new `'favourites'` case in `TvHomeScreen.openSection`),
  audio / subtitles through Vesper AI's `player` tool, record = the TV home hold menu's Record (until the
  programme ends, or stops the running one), Multiview from the player = its own `_openMultiview`.
- `lib/screens/settings/remote_buttons_screen.dart` - learn page (Add a button, list, edit: short press /
  hold / forget). 15 s with nothing = "your device keeps it for itself".
- `settings_catalog.dart` `_remote()` - the link, the four arrow choices, Reset.
- `player_screen.dart` `_runArrow` - Left/Right (no bar focused) and Up/Down (nothing on screen) on a
  live / catch-up channel. VOD keeps Right = sources, Up/Down = bar. Choices (`PlayerArrow.actions`):
  Side drawer, **Favourites** (`favourites`, 2026-12-05, Thefibertek on Discord: "Press the right button
  and it open Favorites group"; the side drawer opened on its Favourites tab, `PlayerSidePanel
  .startOnFavourites`; no default changed), Last channel, Channel up / down, Player bar, **Back to the
  guide** (`back`, 2026-11-21, uzumaki: Left = what Back does, `Navigator.maybePop` through the player's
  PopScope; then Left in the guide walks to the groups and the tabs), the options-row tiles (`opt:<id>`,
  below), Nothing. (RemoteAction's own `favourites` id, for learned buttons, is another list: it opens
  the TV tab's Favourites group.)

## Rules
- **Key interception = `FocusManager.addEarlyKeyEventHandler`.** A `HardwareKeyboard` handler can't stop
  the focused widget getting the key too (both run), so a CH+ mapped to Favourites would also zap.
  `KeyEventManager.keyMessageHandler` works but is deprecated (analyzer +7 infos): don't use it.
- OK / Back / arrows are never learned or taken (`isNavigation`). Keys are matched on
  `LogicalKeyboardKey.keyId` (unnamed Android keys = `0x11 << 32 | keycode`).
- Short-only button: fires on key down. With a hold: short fires on release, hold on the first key
  repeat (the release is then swallowed). A mapped button does only what it was set to.
- Not taken before the app is ready / during Who's watching (`isActive`), nor while a text field has the
  cursor. Guide key and voice key handlers skip a key a binding owns.
- Storage: `vesper_remote_buttons`, `vesper_player_arrows`, per viewer (`_vk`), **never transferred /
  synced but kept by a backup** (`_transferOnlySkipPrefixes`, new list: `_transferSkipPrefixes` also
  skips backups).
- Arrow actions other than zap run once per press (400 ms debounce: a held Left repeats).
- **Hold on an arrow** (owner, 2026-11-21: "Left -> guide and hold Left -> side drawer"): Settings
  rows "Hold Left / Right / Up / Down in the player" (default Nothing), stored in the same
  `vesper_player_arrows` JSON as `leftHold`... (older versions ignore those keys). With a hold set,
  `_runArrow` starts `_startArrowHold`: the normal action waits for the release (a
  `HardwareKeyboard` handler that only observes the arrow's key up), and 550 ms held runs the hold
  action instead (the release then does nothing; the arrow's repeats meanwhile are ignored).
  Without a hold, the arrow acts on key down as before (a held Up / Down still zaps fast).
  Tests: `test/remote_buttons_test.dart` (storage), `test/player_arrow_remap_test.dart` (quick Left
  = guide, held Left = drawer).
- **Options-row tiles as arrow actions** (owner, 2026-11-23: "assign them to an option in the option
  bar like sources - audio track - subtitles", hold Right = Sources for him): `PlayerArrow.actions`
  gained `opt:<tile id>` (Sources = `live_sources`, `audio`, `subtitles`, `audio_sync`, `recall`,
  `start_over`, `reload`, `buffer`, `stream_info`, `picture`, `multiview`, `search`), for a press and a
  hold alike. `_runArrowAction` -> `PlayerOptionsOrder.activate(id)`: the options row (always built,
  hidden = ExcludeFocus + opacity 0) finds the tile by its `GlobalKey` and invokes the first
  `Actions`' `ActivateIntent` inside it (the tile's InkWell), like OK on it, without showing the row.
  A tile the channel doesn't have (Start over without catch-up, Audio track with one track) does
  nothing. Tile ids are saved: never rename them. Test: holding Right presses Audio sync.
- **Hold Right = Sources out of the box** (owner, 2026-11-30: "Hold right should open the source menu directly -
  right drawer-"): `PlayerArrow.defaultHoldAction` (Right `opt:live_sources`, others `none`); only a choice other than
  the arrow's default is saved, so "Nothing" on Right is now stored as `rightHold: none` (an older version reads it as
  Nothing too). Settings shows the arrow's default first with "Default". With the hold armed, a short Right (last
  channel) runs at the release, not the key down. A channel with no other source opens the drawer with "No other
  source for this channel." Tests: remote_buttons_test (default), player_arrow_remap_test (held Right = Stream sources).
- **The rest of the press stays in the player** (owner, +983, 2026-11-24: hold Left = Back to the guide put the
  guide hours back in catch-up, drawn only at the release): a hold runs while the arrow is still down, so its repeats
  went to the guide (one programme back each). `HeldKeySwallow.restOfPress` (`services/held_key_swallow.dart`, an
  early FocusManager handler: a HardwareKeyboard handler can't keep keys from the focused widget) takes the arrow's
  repeats + release once a hold ran, and after a non-zap press action (Back, drawer, bar, tiles; a held Up / Down
  still zaps on). 5 s safety. Test: player_arrow_remap_test "keeps the rest of its press" (hold + long press).
- Android's `PlayerScreen` and, on **Apple TV** (the Siri Remote, `_tvRemote`), `DesktopPlayerScreen._runArrow` /
  `_runArrowAction`: the same rows and choices. A computer's keyboard arrows are not remapped.
- **Favourites drawer** (2026-12-05): `case 'favourites'` in both players' `_runArrowAction` ->
  `_openPanel(favourites: true)` -> `PlayerSidePanel(startOnFavourites: true)`. The panel's Favourites tab
  (`_PanelTab.favourites`, after Last channels, in every panel) lists
  `PlaylistManager.orderedFavoriteLiveChannels(mixPlaylists:)` (the TV tab's Favourites group order; read again
  on `favoritesVersion` and after `ensureLiveChannelsLoaded`), logo / name / what's on / playlist name when 2+
  playlists / WATCHING; the highlight starts on the playing channel; OK plays on key down (no hold; OK on the
  playing one just closes). Opened on Favourites, a found game doesn't take it to This game and `_lastTab`
  (the tab Left reopens on) isn't written. Tests: player_side_panel_favourites_test (8),
  player_arrow_remap_test (+2), remote_buttons_test (+1).

- **A learned Play / Pause** (2026-12-01): with no player open it is first handed to what the remote is on (`RemoteButtonActions.sendMediaKey`, the focused node and its parents' `onKeyEvent`), so the What's New slideshow (trailer), Home (mini player / slideshow button) and Sports Trak (preview / watch) act as with the remote's own key; only when nothing takes it does it go to Home's hook / `togglePlayPause` as before. Rewind / Fast forward already worked that way.

## Not verified
Which Homatics buttons (YouTube / Netflix / Prime / rocket = vendor keycodes, Settings, Input) reach the
app: learn mode on the box answers it (see `dev-notes/devices.md`). Not box-tested at all yet.
Tests: `test/remote_buttons_test.dart`, `test/player_arrow_remap_test.dart`.

## Owner test +735 (Homatics, 2026-11-12)
- None of the vendor buttons (YouTube / Netflix / Prime / rocket, Settings, Input) reach the app: the
  device keeps them. Bookmark works.
- Bookmark set to Play/Pause only paused the Home mini player. Fixed: Home registers
  `RemoteButtons.home`; a mapped Play/Pause or Stop with no full-screen player open goes through
  Home's own `_onPlayKey` (turns the mini player off / plays the focused live card when off).

## The add-on (2026-11-24)
Play Protect blocks a sideloaded APK that declares an accessibility service: "App blocked to protect your
device ... can request access to sensitive data", only "Got it", no Install anyway; turning Play Protect off
isn't enough (See61 on Reddit, Homatics R Plus with Android TV certification; true for every install since
+752). So the service moved out of VesperTV into **"VesperTV remote buttons"** (`android/remotebuttons`,
package `com.nox.nox_iptv.remotebuttons`, ~73 KB, signed with VesperTV's key):
- `RemoteKeyService` (same logic as before) + `LinkService` (Messenger, exported behind the signature
  permission `com.nox.nox_iptv.permission.REMOTE_KEYS`, declared by both apps).
- VesperTV `RemoteKeysLink.kt` binds it on every resume (when installed), sends HELLO (its Messenger), STATE
  (on screen, learning, taken key codes) on resume / pause / setTaken / setLearning; the add-on sends KEY
  (the KeyEvent) and STATUS (accessibility service running). Keys go to `MainActivity.dispatchKeyEvent`.
- Settings > Remote buttons: add-on missing = **Buttons your box keeps** downloads
  `https://vespertv.app/addons/VesperTV-remote-buttons.apk` (`RemoteKeys.addonUrl`, docs/addons, size from a
  HEAD) and hands it to Android's installer through `AppUpdateService`. Never attach it to a GitHub release:
  the updater installs a release's first `.apk`.
- Build: `flutter build apk --config-only` once (for gradlew), then from `android/`:
  `./gradlew :remotebuttons:assembleRelease` -> `build/remotebuttons/outputs/apk/release/`; verify the
  signature, copy to `docs/addons/VesperTV-remote-buttons.apk`, bump `versionCode` in its build.gradle.kts on
  any change.
- Viewers who had it on lose it after updating until they install the add-on (the row says so).
- Unknown: whether Play Protect also blocks the add-on when VesperTV installs it (it is a sideloaded app with an
  accessibility service). If so, those viewers need the Play Store workaround or adb for that one small app;
  VesperTV itself installs normally either way.

## Open by itself (2026-11-27, add-on version 2)

Discord (Swing n dingleing): "a switch in the app to auto start on return out of sleep mode and reboot ... on live
tv"; owner: "Build it". Settings > Profiles & startup > Startup > **Open by itself** (TV boxes, Android): Off / When the
box starts / When the box starts or wakes up. Preference `vesper_auto_start` (`AppConstants.keyAutoStart`, off / boot /
wake), device-only (`_transferSkipExact`: never transferred or synced, kept by a backup). VesperTV opens with the
launcher's own intent (NEW_TASK + RESET_TASK_IF_NEEDED + extra `vesper_auto_start`), so a running VesperTV just comes to
the front and a cold start follows Open on + Resume last channel. Send log: `VesperAutoStart` lines (logcat).
- **After a restart, VesperTV itself** (`android/app/.../AutoStart.kt`): `BootReceiver` (BOOT_COMPLETED +
  QUICKBOOT_POWERON) -> `AutoStart.onBoot` (goAsync) opens it 3 s later when the choice isn't off and
  `Settings.canDrawOverlays` (Android lets an app start an activity from the background only with "Display over other
  apps"; since Android 15 only while one of its overlay windows shows, so a 1 px clear TYPE_APPLICATION_OVERLAY window
  shows 400 ms before the start and 2.5 s after). `AutoStartPolicy` (JUnit `AutoStartPolicyTest`, 3).
- **Waking from sleep, the add-on** (`android/remotebuttons/.../AutoStartWatch.kt`): Android never tells a stopped app
  that the screen came on (SCREEN_ON is for registered receivers only) and since Android 14 freezes cached apps; the
  add-on's accessibility service always runs and is allowed to start activities. It registers SCREEN_ON; 2.5 s after
  one (choice `wake`) it opens VesperTV unless VesperTV is already on screen (`Link.onScreen`) or another app is in
  front. It also opens VesperTV when its service connects within 3 min of boot (both choices), so a box without the
  overlay page still opens it after a restart. The add-on keeps the choice itself (`AutoStartStore`, its own prefs):
  VesperTV sends it in every STATE (`autoStart` string in the bundle; version 1 ignores it) and on a change
  (`vespertv/auto_start` `changed` -> `RemoteKeysLink.refresh`).
- **What's in front:** while the choice is `wake`, the service's `packageNames` is widened to every app at runtime
  (`setServiceInfo`; otherwise VesperTV only, as in version 1) and the last TYPE_WINDOW_STATE_CHANGED package is kept,
  leaving out the system UI, `android`, the add-on and the screensaver (DreamActivity, `*dream*`, Google TV's
  `com.google.android.backdrop`). VesperTV opens only over the default home screen (resolved with a <queries> HOME
  intent; Projectivy counts when it is the launcher), nothing known, or VesperTV: a Netflix / YouTube button that woke
  the box keeps its app, and so does a box that went back to the app it slept in. `AutoStartPolicy` (JUnit, 6:
  `./gradlew :remotebuttons:testDebugUnitTest`; the module got `testImplementation junit`).
- **Settings flow** (`settings_catalog.dart` `_pickAutoStart`, `services/auto_start.dart` `AutoStart.need`): after a
  pick it says what the box still needs: the add-on missing / older than 2 (`RemoteKeys.status` now gives `version`,
  `RemoteKeys.installAddon` = the shared download + install, `addonInstallMessage`) / not turned on (opens Remote
  buttons), or "Display over other apps" (opens Android's page; a box without it -> the add-on). Otherwise "Done: ...".
  21 strings in 8 languages. Tests: test/auto_start_test.dart (11).
- **Add-on version 2** (`versionCode` 2, "1.1"): <queries> for VesperTV + the HOME intent, the description says it can
  open VesperTV and then sees which app is in front. Rebuilt and copied to `docs/addons/VesperTV-remote-buttons.apk`;
  version-1 users get "Update the add-on" from Open by itself.
- Not box-tested yet: real wake behaviour per box (whether it returns to the last app or the home screen), Android 15
  overlay timing, Play Protect on the add-on update.

### Add-on version 3 (2026-12-03): any launcher is the home screen + decisions in Send log
Discord (A Swing n dingleing, LOG-8WJJ7Q, onn 4K Pro = Google TV, Android 14, Projectivy, "When the box starts or wakes
up", add-on 2 on): after a long sleep the box woke on Projectivy and VesperTV never opened; a short sleep was fine.
Google TV's default home can't be changed: Projectivy covers Google TV's launcher through its own accessibility
"override", so `resolveActivity(HOME)` still names `com.google.android.apps.tv.launcherx` and version 2's
`frontAllows(front, home)` took Projectivy (`com.spocky.projengmenu`) in front for another app. A short sleep wakes into
the app that was on screen (VesperTV), so the add-on never had to open it.
- `AutoStartPolicy.frontAllows(front, homes)`: `homes` = the default home + every app answering the HOME intent
  (`queryIntentActivities`, Settings' fallback home left out), plus `KNOWN_LAUNCHERS` (Projectivy, Google TV, Android TV,
  Fire TV, FLauncher, Wolf, ATV Launcher, Monet). Netflix / YouTube woken by their button still keep the screen.
- Each decision (`woke up: opened VesperTV (front ...)`, `woke up: not opening, another app in front (front ...; home
  screens ...)`, `restart: ...`) is a note: the add-on keeps the last 8 (`AutoStartStore.notes`) and sends them in every
  STATUS (`autoStartNotes`); VesperTV's `RemoteKeysLink` keeps them, `RemoteKeys.addonNotes()`, and Send log gets an
  **== Open by itself** section (`AutoStart.diagnostics`: choice, add-on version / on / running, Display over other apps,
  the notes). The add-on's own logcat never reached Send log (it is another process).
- `versionCode` 3, "1.2"; `AutoStart.addonVersion` = 3, so picking Open by itself again offers **Update the add-on**
  (version 2 boxes on Google TV + Projectivy need it; the restart check uses the same rule).
- Tests: AutoStartPolicyTest (+1: Projectivy over Google TV), test/auto_start_test.dart (+2 Send log, version 2 = update).
- Same report, VesperTV side: the live channel that slept paused for hours stayed frozen when the viewer opened VesperTV
  (`LiveComeback`, dev-notes/bugs-and-fixes.md).

### Add-ons install through a session (2026-12-03, APK 1173)
Owner's Homatics (Android 14): add-on 3 reinstalled from VesperTV could not be turned on: the old install hands the file to
the package installer (`installApk`, ACTION_VIEW), Android records `packageSource=3` (local file) and locks the
accessibility service as a restricted setting (`ACCESS_RESTRICTED_SETTINGS: deny`); Android TV's App info has no **Allow
restricted settings**, so only `adb shell appops set com.nox.nox_iptv.remotebuttons ACCESS_RESTRICTED_SETTINGS allow`
helped (the first install, by adb, was never locked). Now `RemoteKeys.installAddonFrom` (remote buttons + Sports helper)
uses `AppUpdateService.installApkSession` -> `SessionInstall.kt` (PackageInstaller session, Android's own confirm screen
from `SessionInstallReceiver`; Send-log tag `VesperInstall`), falling back to `installApk` if the session is refused.
Box-checked on 1173: installer `com.nox.nox_iptv`, `packageSource=0`, no lock, the owner turned it on in Accessibility.
VesperTV's own updates keep `installApk`. Viewers already locked: uninstall the add-on, install it again from VesperTV
(1173+), or the adb command.
