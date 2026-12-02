package com.glassplay.glassplay

import android.Manifest
import android.app.ActivityManager
import android.app.UiModeManager
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.StatFs
import android.provider.Settings
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "com.glassplay/platform"
        private const val EVENT_CHANNEL = "com.glassplay/intents"
    }

    private var intentEventSink: EventChannel.EventSink? = null
    private var initialIntentUri: String? = null
    private var afrLockedModeId: Int = 0

    private fun applyHighestRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val disp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        } ?: return
        val cur = disp.mode
        val best = disp.supportedModes
            .filter { it.physicalWidth == cur.physicalWidth && it.physicalHeight == cur.physicalHeight }
            .maxByOrNull { it.refreshRate }
            ?: return
        val lp = window.attributes
        if (lp.preferredDisplayModeId != best.modeId) {
            lp.preferredDisplayModeId = best.modeId
            window.attributes = lp
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = lp
        }
        applyHighestRefreshRate()
        initialIntentUri = intent?.dataString
    }

    override fun onResume() {
        super.onResume()
        if (afrLockedModeId == 0) {
            applyHighestRefreshRate()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val uri = intent.dataString
        if (!uri.isNullOrEmpty()) {
            intentEventSink?.success(uri)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    intentEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    intentEventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startTorrentService" -> {
                        val title = call.argument<String>("title") ?: "GlassPlay"
                        val subtitle = call.argument<String>("subtitle") ?: "Торрент-движок активен"
                        val svcIntent = Intent(this, TorrentForegroundService::class.java).apply {
                            action = TorrentForegroundService.ACTION_START
                            putExtra(TorrentForegroundService.EXTRA_TITLE, title)
                            putExtra(TorrentForegroundService.EXTRA_SUBTITLE, subtitle)
                        }
                        ContextCompat.startForegroundService(this, svcIntent)
                        result.success(true)
                    }
                    "updateTorrentService" -> {
                        val title = call.argument<String>("title") ?: "GlassPlay"
                        val subtitle = call.argument<String>("subtitle") ?: ""
                        val svcIntent = Intent(this, TorrentForegroundService::class.java).apply {
                            action = TorrentForegroundService.ACTION_UPDATE
                            putExtra(TorrentForegroundService.EXTRA_TITLE, title)
                            putExtra(TorrentForegroundService.EXTRA_SUBTITLE, subtitle)
                        }
                        startService(svcIntent)
                        result.success(true)
                    }
                    "stopTorrentService" -> {
                        val svcIntent = Intent(this, TorrentForegroundService::class.java).apply {
                            action = TorrentForegroundService.ACTION_STOP
                        }
                        startService(svcIntent)
                        result.success(true)
                    }
                    "getInitialIntent" -> {
                        val uri = initialIntentUri
                        initialIntentUri = null
                        result.success(uri)
                    }
                    "readContentUriBytes" -> {
                        val uriStr = call.argument<String>("uri")
                        if (uriStr.isNullOrEmpty()) {
                            result.error("ARG_ERROR", "Missing uri", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val bytes = contentResolver.openInputStream(Uri.parse(uriStr))?.use {
                                it.readBytes()
                            }
                            if (bytes != null) {
                                result.success(bytes)
                            } else {
                                result.error("IO_ERROR", "Unable to open stream", null)
                            }
                        } catch (e: Exception) {
                            result.error("IO_ERROR", e.message, null)
                        }
                    }
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val granted = ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.POST_NOTIFICATIONS
                            ) == PackageManager.PERMISSION_GRANTED
                            if (!granted) {
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                    1001
                                )
                            }
                            result.success(granted)
                        } else {
                            result.success(true)
                        }
                    }
                    "setScreenBrightness" -> {
                        val value = call.argument<Double>("value") ?: -1.0
                        val lp = window.attributes
                        lp.screenBrightness = if (value < 0.0) {
                            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        } else {
                            value.toFloat().coerceIn(0.01f, 1.0f)
                        }
                        window.attributes = lp
                        result.success(true)
                    }
                    "getScreenBrightness" -> {
                        val current = window.attributes.screenBrightness
                        if (current >= 0f) {
                            result.success(current.toDouble())
                        } else {
                            val sys = try {
                                Settings.System.getInt(
                                    contentResolver,
                                    Settings.System.SCREEN_BRIGHTNESS
                                ) / 255.0
                            } catch (_: Exception) {
                                0.5
                            }
                            result.success(sys.coerceIn(0.0, 1.0))
                        }
                    }
                    "isAndroidTv" -> {
                        val uiMode = getSystemService(UI_MODE_SERVICE) as? UiModeManager
                        val tvMode = uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
                        val leanback = packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                        result.success(tvMode || leanback)
                    }
                    "getDeviceCapabilities" -> {
                        val am = getSystemService(ACTIVITY_SERVICE) as? ActivityManager
                        val mi = ActivityManager.MemoryInfo()
                        am?.getMemoryInfo(mi)
                        val totalRamMb = (mi.totalMem / (1024L * 1024L)).toInt()
                        val availRamMb = (mi.availMem / (1024L * 1024L)).toInt()
                        val isLowRam = am?.isLowRamDevice ?: false

                        val stat = StatFs(cacheDir.absolutePath)
                        val totalStorageMb = (stat.totalBytes / (1024L * 1024L)).toInt()
                        val freeStorageMb = (stat.availableBytes / (1024L * 1024L)).toInt()

                        val uiMode = getSystemService(UI_MODE_SERVICE) as? UiModeManager
                        val tvMode = uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
                        val leanback = packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)

                        result.success(
                            mapOf(
                                "totalRamMb" to totalRamMb,
                                "availRamMb" to availRamMb,
                                "isLowRam" to isLowRam,
                                "totalStorageMb" to totalStorageMb,
                                "freeStorageMb" to freeStorageMb,
                                "isTv" to (tvMode || leanback)
                            )
                        )
                    }
                    "launchTorrServeApp" -> {
                        val launch = packageManager.getLaunchIntentForPackage("ru.yourok.torrserve")
                        if (launch != null) {
                            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(launch)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    }
                    "setPreferredRefreshRate" -> {
                        val fps = call.argument<Double>("fps") ?: 0.0
                        val lp = window.attributes
                        if (fps <= 0.0 || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                            afrLockedModeId = 0
                            applyHighestRefreshRate()
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val disp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            display
                        } else {
                            @Suppress("DEPRECATION")
                            windowManager.defaultDisplay
                        }
                        if (disp == null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val curMode = disp.mode
                        val candidates = disp.supportedModes.filter {
                            it.physicalWidth == curMode.physicalWidth &&
                                it.physicalHeight == curMode.physicalHeight
                        }
                        var bestMode = curMode
                        var bestScore = Double.MAX_VALUE
                        for (m in candidates) {
                            val r = m.refreshRate.toDouble()
                            if (r + 0.5 < fps) continue
                            val ratio = r / fps
                            val err = kotlin.math.abs(ratio - kotlin.math.round(ratio))
                            val score = err * 100.0 - (r / 1000.0)
                            if (score < bestScore) {
                                bestScore = score
                                bestMode = m
                            }
                        }
                        afrLockedModeId = bestMode.modeId
                        lp.preferredDisplayModeId = bestMode.modeId
                        window.attributes = lp
                        result.success(bestMode.refreshRate.toDouble())
                    }
                    "setImmersiveMode" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val controller = WindowInsetsControllerCompat(window, window.decorView)
                        if (enabled) {
                            controller.hide(WindowInsetsCompat.Type.systemBars())
                            controller.systemBarsBehavior =
                                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                        } else {
                            controller.show(WindowInsetsCompat.Type.systemBars())
                        }
                        result.success(true)
                    }
                    "getAppVersion" -> {
                        try {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                info.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode.toLong()
                            }
                            result.success(
                                mapOf(
                                    "versionName" to (info.versionName ?: "1.0.0"),
                                    "versionCode" to code.toInt()
                                )
                            )
                        } catch (e: Exception) {
                            result.error("VERSION_ERROR", e.message, null)
                        }
                    }
                    "canInstallPackages" -> {
                        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(allowed)
                    }
                    "openInstallPermissionSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val permIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(permIntent)
                        }
                        result.success(true)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("ARG_ERROR", "Missing path", null)
                            return@setMethodCallHandler
                        }
                        val file = File(path)
                        if (!file.exists()) {
                            result.error("IO_ERROR", "APK file not found", null)
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            result.success("NEED_PERMISSION")
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            file
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(
                                Intent.FLAG_ACTIVITY_NEW_TASK or
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                            )
                        }
                        startActivity(installIntent)
                        result.success("OK")
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
