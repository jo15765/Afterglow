# Update while VesperTV is closed (Android)

Settings > Profiles & startup > Startup > **Update while VesperTV is closed**. Off by default,
device-only (`vesper_content_updates`: not transferred or synced). Request relayed by the owner,
2026-11-16: "content updates in the background whilst an Android TV box is inactive".

## What it does
An hourly WorkManager job (`ContentUpdateWorker.kt`, constraints: network, battery and storage
not low) refreshes, on the app's own schedules:
1. the guide, when it's older than Settings > EPG refresh interval;
2. each enabled Xtream playlist due for a full sync (its "Update content every"), one at a time.

M3U playlists aren't synced (the app never syncs them automatically either).

## How
- `ContentDue` (content_updates.dart) decides from prefs alone. Each run writes the next due time
  to `vesper_content_next_due`; the worker reads it natively and skips the run without starting an
  engine until then. The app clears it (= check at the next run) at every launch and when the switch
  changes, and rewrites it each time the app goes to the background.
- **App process alive** (Back > Exit is a warm exit): the worker calls `runInApp` on the app's own
  engine (`ContentUpdates.attachApp`, set up after the bootstrap). No second catalog in memory.
- **No app engine**: a headless engine (SharedPreferences, Sqflite, Jni = path_provider; no
  GeneratedPluginRegistrant, so no player) runs `contentUpdateBackgroundMain`. It must stay in a
  library main.dart imports: a release build leaves out the rest, and the engine then fails with
  "Could not resolve main entrypoint" (seen in the first emulator run).
- Stops: the app coming on screen ends the gate lease (`EpisodeWorkGate`, polled every second),
  Android stopping the job, or 8 minutes (Android's limit is 10). The guide stops at its next
  batch (`EpgService.shouldStop`: like a failed download, old rows kept); a playlist stops between
  categories and stays due (`PlaylistSession.runFullCatalogSync(stop:)` returns false and doesn't
  save the sync time). What's left runs next hour.
- The app waits up to 5 s at launch for a headless run to stop (`waitForBackgroundRun`, then
  reloads prefs). Both engines share sqflite's native connection (static per file in
  SqflitePlugin), so it's safe either way, but **neither side may close the databases**.

## Send log
`ContentUpdateBg: on=true lastCheck=MM-dd HH:mm nextDue=...` then the last 6 runs:
`11-17 11:42 closed result=ok guide=updated playlists=1/1 took=6s`. Results: ok, partial,
nothing_due, stopped(app_opened|android|time), error(...). The headless side prints nothing
(provider errors carry private URLs).

## Testing it on an emulator
`C:\Android\Sdk\emulator` + AVD `vesper_bg_test` (API 34 google_apis, rootable) were installed
2026-11-16. Write `FlutterSharedPreferences.xml` as root (playlist pointing at a fake provider on
`10.0.2.2`), move the clock with `date`, and force the job with
`cmd jobscheduler run -f -n androidx.work.systemjobscheduler com.nox.nox_iptv <id>` (find the id in
`dumpsys jobscheduler`; WorkManager refuses a periodic run before its hour is up).

## Why it rarely worked (2026-11-27, owner: "I still get the update content prompt on launch")
Three causes, found in Send logs and on the owner's Homatics:
1. **After a restart the job waited months.** A box without a clock battery boots at its
   firmware's date (Homatics: May 22 2026) and sets the real time from the network a little
   later. WorkManager schedules its jobs again at the app's first start after a boot (our
   BootReceiver starts the process at once): JobScheduler's wait = next run (the real date) - now
   (the firmware's date). `dumpsys jobscheduler` on the owner's box 13 h after its 05:16 reboot:
   both our jobs (content updates and episode alerts) `Delay=+185d20h`. KEEP at launch never
   replaced them. Fix: `WorkClock.kt`: our pending WorkManager jobs whose wait is over 12 h (we
   never ask for more than 3 h) are enqueued again (`CANCEL_AND_REENQUEUE`: a new wait from the
   current clock) when the clock is set (`WorkClockReceiver`, TIME_SET, after 4 s for WorkManager
   to finish its own scheduling), 3 minutes after a boot (`checkAfterBoot`, ELAPSED_REALTIME
   alarm) and at every launch (`schedule` -> `WorkClock.repair` off the main thread). Log tag
   `VesperWorkClock`; Send log `ContentUpdateBg: ... jobWait=59m` (the wait JobScheduler was
   given; months = this bug) and `repaired: MM-dd HH:mm <work> waited 186d, scheduled again (why)`.
   JobInfo extra `EXTRA_WORK_SPEC_ID` maps a job to its work; Android 14+ keeps WorkManager's jobs
   in the `androidx.work.systemjobscheduler` namespace (`pendingJobsInAllNamespaces`).
2. **Back left the app in memory, and the job gave up every hour.** Send logs (onn 4K Pro,
   SHIELD, AMD): `app result=partial guide=failed playlists=0/1 took=0s` hour after hour. The
   app's own guide timer and a catalog warm-up / launch sync left running behind the app wake
   together with the job when Android lets the hidden app run again; `refreshOnce` returned false
   when a refresh was running, `runDueCatalogSync` returned at once when a full sync was, and a
   forced `_warmCategories` returned false while the launch warm-up ran. The job then ended and
   Android 14 froze the app again mid-download, so nothing ever finished. Now each waits for the
   work already running (`EpgService._running`, `PlaylistManager._fullSyncsIdle`,
   `isWarmingCatalog` polled), then does what's still due, within the 8-minute budget (the app
   path got the same `stop` as the headless one). Same fix for a manual Update Content pressed
   while the launch warm-up still loads (it did nothing for movies / shows).
3. **A sync done at launch came due again at the next launch.** Each full sync starts the next
   interval, so with one launch a day the playlist came due right around the launch, and the
   hourly job rarely got there first. The job now syncs `ContentDue.earlyFor(interval)` early: a
   quarter of the interval, at most 3 h (`ContentDue.playlists`, `runDueCatalogSync(early:)`,
   `PlaylistSession.needsFullSync(early:)`). The launch check is unchanged.

Not fixable here: a box that powers off (or deep-sleeps) overnight runs no job at all; then only
a launch can update. Emulator check of 1: `date` six months back, force-stop, start the process
(BOOT_COMPLETED to BootReceiver as root) = WorkManager reschedules with the wrong clock; `date`
back to now = TIME_SET -> `VesperWorkClock` line, `dumpsys jobscheduler` wait back to < 1 h.
Tests: test/content_updates_test.dart (early window, forced pass waits for the warm-up, the job
waits for a running full sync), test/epg_guide_priority_test.dart (refreshOnce waits).
