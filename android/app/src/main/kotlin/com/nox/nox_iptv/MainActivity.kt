package com.nox.nox_iptv

import android.app.ActivityManager
import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import androidx.core.content.FileProvider
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {

        private var cleanedUpdateApk = false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (!cleanedUpdateApk) {
            cleanedUpdateApk = true
            JavaCrashNote.install(applicationContext)
            UpdateAttempts(this).checkAtStart()
            try {
                val leftover = File(cacheDir, "noxplayer_update.apk")
                if (leftover.isFile && !leftover.delete()) {
                    Log.w("VesperUpdater", "Could not remove the previous update APK")
                }
            } catch (_: Exception) {

                Log.w("VesperUpdater", "Could not clean the previous update APK")
            }
        }
        super.onCreate(savedInstanceState)
        semanticsGate.start()

        if (savedInstanceState == null) AutoStart.noteStart(intent)
    }

    private val semanticsGate by lazy { SemanticsGate(this) { flutterEngine } }

    private val MEMORY_CHANNEL = "com.nox.nox_iptv/device_memory"
    private val UPDATE_CHANNEL = "com.nox.nox_iptv/app_update"
    private val DEVICE_CHANNEL = "com.nox.nox_iptv/device_type"
    private val BACKUP_CHANNEL = "com.nox.nox_iptv/backup"
    private val backupStore by lazy { BackupStore(this) }
    private val localImportStore by lazy { LocalImportStore(this) }
    private val recorderBridge by lazy { RecorderBridge(this) }
    private val displayModes by lazy { DisplayModes(this) }
    private val overlayProbe by lazy { OverlayProbeBridge(this) }
    private val voiceBridge by lazy { VoiceBridge(this) }
    private val launcherChannels by lazy { LauncherChannels(this) }
    private val syncLinks = SyncLinkBridge()
    private val ytmLinks = YtmLinkBridge()
    private val externalPlayer by lazy { ExternalPlayerBridge(this) }

    override fun getBackgroundMode(): BackgroundMode {
        val on = nativeVideoSurfaceOn()
        Log.i("VesperNativeSurface", "startup: native video surface ${if (on) "ON (transparent Flutter view)" else "off"}, " +
            "${Build.MANUFACTURER} ${Build.MODEL} SDK ${Build.VERSION.SDK_INT}")
        return if (on) BackgroundMode.transparent else super.getBackgroundMode()
    }

    private fun nativeVideoSurfaceOn(): Boolean =
        getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean("flutter.vesper_native_video_surface", isTelevisionDevice())

    private fun isTelevisionDevice(): Boolean {
        val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
        val isTvUiMode = uiModeManager.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION

        val hasLeanback =
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
                packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
        return isTvUiMode || hasLeanback
    }

    override fun getRenderMode(): RenderMode {

        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val texture = nativeVideoSurfaceOn() &&
            prefs.getBoolean("flutter.vesper_ui_texture", true)
        Log.i("VesperNativeSurface", "startup: menus drawn on a ${if (texture) "TextureView" else "SurfaceView"}")
        return if (texture) RenderMode.texture else RenderMode.surface
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (!voiceBridge.onPermissionResult(requestCode, grantResults) &&
            !backupStore.onPermissionResult(requestCode, grantResults)) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
    }

    @Deprecated("Activity result API; FlutterActivity still routes through this")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!localImportStore.onActivityResult(requestCode, resultCode, data) &&
            !backupStore.onActivityResult(requestCode, resultCode, data) &&
            !externalPlayer.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    private val phonePip by lazy { PhonePictureInPicture(this) }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        phonePip.onUserLeaveHint()
    }

    override fun onPictureInPictureModeChanged(active: Boolean, config: Configuration) {
        super.onPictureInPictureModeChanged(active, config)
        phonePip.onModeChanged(active)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        AutoStart.noteStart(intent)
        setIntent(intent)
        voiceBridge.onIntent(intent)
        launcherChannels.onIntent(intent)
        syncLinks.onIntent(intent)
        ytmLinks.onIntent(intent)

        if (intent.getStringExtra(MusicService.EXTRA_OPEN) == "music") {
            MusicLink.send(mapOf("kind" to "open"))
        }
    }

    override fun onResume() {
        super.onResume()

        externalPlayer.onResume()
        RemoteKeysLink.onResume(this)
        semanticsGate.schedule()
    }

    override fun onPause() {
        RemoteKeysLink.onPause(this)
        super.onPause()
    }

    override fun onStart() {
        super.onStart()
        EpisodeAlertsWork.gate.setVisible(true)
        ContentUpdateWork.gate.setVisible(true)
        SportsNotifications.onVisible(applicationContext, true)
    }

    override fun onStop() {
        EpisodeAlertsWork.gate.setVisible(false)
        ContentUpdateWork.gate.setVisible(false)
        SportsNotifications.onVisible(applicationContext, false)
        super.onStop()
        phonePip.onStop()
    }

    override fun onDestroy() {

        DownloadPolicy.clearStreams()
        localImportStore.close()
        externalPlayer.close()
        voiceBridge.dispose()
        semanticsGate.stop()
        super.onDestroy()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ContentUpdateWork.disconnect(flutterEngine)
        MusicLink.disconnect()

        WireGuardEngine.channel = null
        WireGuardEngine.stopAll()

        MusicServerService.stop(applicationContext)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun lastExits(): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        return try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val stamp = java.text.SimpleDateFormat("MM-dd HH:mm:ss", java.util.Locale.US)
            am.getHistoricalProcessExitReasons(packageName, 0, 5).flatMap { e ->
                val reason = when (e.reason) {
                    android.app.ApplicationExitInfo.REASON_ANR -> "not responding"
                    android.app.ApplicationExitInfo.REASON_CRASH -> "crash (java)"
                    android.app.ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash (native)"
                    android.app.ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "too many resources"
                    android.app.ApplicationExitInfo.REASON_EXIT_SELF -> "exited itself"
                    android.app.ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "start failed"
                    android.app.ApplicationExitInfo.REASON_LOW_MEMORY -> "low memory"
                    android.app.ApplicationExitInfo.REASON_OTHER -> "other"
                    android.app.ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "permission change"
                    android.app.ApplicationExitInfo.REASON_SIGNALED -> "signal ${e.status}"
                    android.app.ApplicationExitInfo.REASON_USER_REQUESTED -> "user stopped it"
                    android.app.ApplicationExitInfo.REASON_USER_STOPPED -> "user stopped it"
                    android.app.ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "dependency died"
                    else -> "unknown ${e.reason}"
                }
                val process = if (e.processName == packageName) "" else " ${e.processName}"
                listOf(
                    "${stamp.format(java.util.Date(e.timestamp))}$process $reason" +
                        " importance=${e.importance}" +
                        " pss=${e.pss / 1024}MB rss=${e.rss / 1024}MB" +
                        (e.description?.let { " ($it)" } ?: "")
                ) + nativeCrashLines(e) +
                    if (e.reason == android.app.ApplicationExitInfo.REASON_CRASH) {
                        JavaCrashNote.linesFor(this, e.timestamp)
                    } else {
                        emptyList()
                    }
            }
        } catch (e: Exception) {
            listOf("unavailable: ${e.javaClass.simpleName}")
        }
    }

    private fun nativeCrashLines(e: android.app.ApplicationExitInfo): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            e.reason != android.app.ApplicationExitInfo.REASON_CRASH_NATIVE
        ) return emptyList()
        return try {
            val bytes = e.traceInputStream?.use { input ->
                val out = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(64 * 1024)
                while (out.size() < 4 * 1024 * 1024) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                }
                out.toByteArray()
            } ?: return listOf("  (no crash report kept)")
            TombstoneSummary.summarize(bytes)
        } catch (x: Exception) {
            listOf("  (crash report unreadable: ${x.javaClass.simpleName})")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.nox.nox_iptv/storage_import")
            .setMethodCallHandler(localImportStore::handle)

        phonePip.connect(flutterEngine.dartExecutor.binaryMessenger)

        MusicLink.connect(flutterEngine.dartExecutor.binaryMessenger, applicationContext)

        voiceBridge.connect(flutterEngine.dartExecutor.binaryMessenger)
        voiceBridge.onIntent(intent)

        launcherChannels.connect(flutterEngine.dartExecutor.binaryMessenger)
        launcherChannels.onIntent(intent)

        syncLinks.connect(flutterEngine.dartExecutor.binaryMessenger)
        syncLinks.onIntent(intent)

        ytmLinks.connect(flutterEngine.dartExecutor.binaryMessenger)
        ytmLinks.onIntent(intent)
        SecretBox.connect(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        WebViewFocus.connect(this, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/goal_overlay_probe")
            .setMethodCallHandler(overlayProbe::handle)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/remote_keys")
            .setMethodCallHandler { call, result -> RemoteKeysLink.handle(this, call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/sports_helper")
            .setMethodCallHandler { call, result -> SportsHelperLink.handle(this, call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/auto_start")
            .setMethodCallHandler { call, result -> AutoStart.handle(this, call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/external_player")
            .setMethodCallHandler(externalPlayer::handle)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/usenet")
            .setMethodCallHandler { call, result -> UsenetEngine.handle(applicationContext, call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/wireguard").also { ch ->
            WireGuardEngine.channel = ch
            ch.setMethodCallHandler { call, result -> WireGuardEngine.handle(applicationContext, call, result) }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/music_server")
            .setMethodCallHandler { call, result -> MusicServerService.handle(applicationContext, call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BACKUP_CHANNEL)
            .setMethodCallHandler { call, result -> backupStore.handle(call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/recorder")
            .setMethodCallHandler { call, result -> recorderBridge.handle(call, result) }

        SportsNotifications.connect(this, flutterEngine)
        EpisodeAlertsWork.connect(applicationContext, flutterEngine,
            { intent?.getBooleanExtra("vespertv_episode_alert", false) == true },
            { intent?.removeExtra("vespertv_episode_alert") })

        ContentUpdateWork.connect(applicationContext, flutterEngine)

        val episodeNotifier = EpisodeNotifier(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/notify")
            .setMethodCallHandler { call, result -> episodeNotifier.handle(call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vespertv/display")
            .setMethodCallHandler { call, result -> displayModes.handle(call, result) }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEMORY_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getMemoryInfo") {
                val activityManager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                val memoryInfo = ActivityManager.MemoryInfo()
                activityManager.getMemoryInfo(memoryInfo)
                result.success(
                    mapOf(
                        "totalMemBytes" to memoryInfo.totalMem,
                        "isLowRamDevice" to activityManager.isLowRamDevice,
                        "availMemBytes" to memoryInfo.availMem,
                        "lowMemory" to memoryInfo.lowMemory
                    )
                )
            } else if (call.method == "lastExits") {

                Thread {
                    val lines = lastExits()
                    runOnUiThread { result.success(lines) }
                }.start()
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "isTelevision") {
                result.success(isTelevisionDevice())
            } else if (call.method == "sdkInt") {
                result.success(Build.VERSION.SDK_INT)
            } else if (call.method == "keyboardShown") {

                result.success(
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        window.decorView.rootWindowInsets
                            ?.isVisible(android.view.WindowInsets.Type.ime())
                    } else {
                        null
                    }
                )
            } else if (call.method == "timeZoneId") {

                result.success(java.util.TimeZone.getDefault().id)
            } else if (call.method == "moveTaskToBack") {

                result.success(moveTaskToBack(true))
            } else if (call.method == "restartApp") {

                val launch = packageManager.getLaunchIntentForPackage(packageName)
                    ?: packageManager.getLeanbackLaunchIntentForPackage(packageName)
                val component = launch?.component
                if (component == null) {
                    result.success(false)
                } else {
                    startActivity(Intent.makeRestartActivityTask(component))
                    result.success(true)
                    Runtime.getRuntime().exit(0)
                }
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAvailableStorageBytes" -> {
                    try {
                        result.success(StatFs(cacheDir.absolutePath).availableBytes)
                    } catch (_: Exception) {
                        result.error("STORAGE_CHECK_FAILED", "Storage check failed", null)
                    }
                }
                "lastInstallFailure" -> result.success(UpdateAttempts.lastFailure)
                "canRequestInstalls" -> {

                    val canInstall = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(canInstall)
                }
                "requestInstallPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                        intent.data = Uri.parse("package:$packageName")
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                    }
                    result.success(null)
                }

                "installApkSession" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath == null) {
                        result.error("NO_PATH", "filePath argument missing", null)
                        return@setMethodCallHandler
                    }
                    val context = applicationContext
                    Thread {
                        try {
                            SessionInstall.install(context, File(filePath))
                            runOnUiThread { result.success(null) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("INSTALL_FAILED", e.message, null) }
                        }
                    }.start()
                }
                "installApk" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath == null) {
                        result.error("NO_PATH", "filePath argument missing", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val file = File(filePath)
                        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        UpdateAttempts(this).record(
                            file, intent.resolveActivity(packageManager)?.packageName)
                        startActivity(intent)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("INSTALL_FAILED", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
