package com.example.anchor

import android.Manifest
import android.app.ActivityManager
import android.app.AppOpsManager
import android.app.role.RoleManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.appwidget.AppWidgetManager
import android.app.WallpaperManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import androidx.core.content.FileProvider
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.os.StatFs
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.view.KeyEvent
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.Calendar
import java.util.concurrent.Executors
import com.example.anchor.widgets.WidgetDataHelper
import com.example.anchor.widgets.StreakWidgetProvider
import com.example.anchor.widgets.TasksWidgetProvider

class MainActivity : FlutterActivity() {

    private val USAGE_CHANNEL = "com.example.anchor/usage_stats"
    private val WIDGET_CHANNEL = "com.example.anchor/streak_widget"
    private val WALLPAPER_CHANNEL = "com.example.anchor/wallpaper"
    private val LAUNCHER_CHANNEL = "com.example.anchor/launcher"
    private val BLOCKER_CHANNEL = "com.example.anchor/blocker"
    private val bgExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var blockerMethodChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 1. Original Usage Stats Channel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            USAGE_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "checkUsageStatsPermission" -> {
                    result.success(hasUsageStatsPermission())
                }
                "requestUsageStatsPermission" -> {
                    openUsageAccessSettings()
                    result.success(null)
                }
                "getUsageStats" -> {
                    val startTime = call.argument<Long>("startTime")
                    val endTime = call.argument<Long>("endTime")
                    if (startTime != null && endTime != null) {
                        val stats = getUsageStats(startTime, endTime)
                        result.success(stats)
                    } else {
                        result.error("INVALID_ARGS", "startTime and endTime required", null)
                    }
                }
                "getUsageEvents" -> {
                    val startTime = call.argument<Long>("startTime")
                    val endTime = call.argument<Long>("endTime")
                    if (startTime != null && endTime != null) {
                        val events = getUsageEvents(startTime, endTime)
                        result.success(events)
                    } else {
                        result.error("INVALID_ARGS", "startTime and endTime required", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 2. Widget Synchronization Channel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WIDGET_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "syncStreakData" -> {
                    val data = call.argument<String>("data")
                    if (data != null) {
                        WidgetDataHelper.saveStreakData(this, data)
                        updateStreakWidgets()
                        result.success(true)
                    } else {
                        result.error("INVALID_ARGS", "streak data JSON string required", null)
                    }
                }
                "syncTaskData" -> {
                    val tasks = call.argument<String>("tasks")
                    if (tasks != null) {
                        WidgetDataHelper.saveTaskData(this, tasks)
                        updateTasksWidgets()
                        result.success(true)
                    } else {
                        result.error("INVALID_ARGS", "tasks JSON list required", null)
                    }
                }
                "pinStreakWidget" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val appWidgetManager = AppWidgetManager.getInstance(this@MainActivity)
                        val myProvider = ComponentName(this@MainActivity, StreakWidgetProvider::class.java)
                        if (appWidgetManager.isRequestPinAppWidgetSupported) {
                            appWidgetManager.requestPinAppWidget(myProvider, null, null)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "pinTasksWidget" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val appWidgetManager = AppWidgetManager.getInstance(this@MainActivity)
                        val myProvider = ComponentName(this@MainActivity, TasksWidgetProvider::class.java)
                        if (appWidgetManager.isRequestPinAppWidgetSupported) {
                            appWidgetManager.requestPinAppWidget(myProvider, null, null)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // 3. Wallpaper Management Channel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            WALLPAPER_CHANNEL
        ).setMethodCallHandler { call, result ->
            if (call.method == "setWallpaper") {
                val path = call.argument<String>("path")
                val type = call.argument<String>("type")
                if (path != null && type != null) {
                    bgExecutor.execute {
                        val success = setWallpaper(path, type)
                        mainHandler.post { result.success(success) }
                    }
                } else {
                    result.error("INVALID_ARGS", "path and type parameters required", null)
                }
            } else {
                result.notImplemented()
            }
        }

        // 4. Minimalist Launcher & Phone Control Channel
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            LAUNCHER_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInstalledApps" -> {
                    val includeSystem = call.argument<Boolean>("includeSystem") ?: false
                    bgExecutor.execute {
                        val apps = queryInstalledLauncherApps(includeSystem)
                        mainHandler.post { result.success(apps) }
                    }
                }
                "getAppIcon" -> {
                    val pkg = call.argument<String>("packageName")
                    if (pkg == null) {
                        result.success(null)
                    } else {
                        bgExecutor.execute {
                            val iconBytes = loadAppIconBytes(pkg)
                            mainHandler.post { result.success(iconBytes) }
                        }
                    }
                }
                "launchApp" -> {
                    val pkg = call.argument<String>("packageName")
                    result.success(if (pkg != null) launchPackage(pkg) else false)
                }
                "openQuickApp" -> {
                    val kind = call.argument<String>("kind") ?: ""
                    result.success(openQuickIntent(kind))
                }
                "openAppInfo" -> {
                    val pkg = call.argument<String>("packageName")
                    if (pkg != null) {
                        try {
                            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                data = Uri.parse("package:$pkg")
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "openHomeLauncherSettings" -> {
                    result.success(openHomeSettings())
                }
                "isDefaultLauncher" -> {
                    result.success(isCurrentDefaultLauncher())
                }
                "dispatchMediaKey" -> {
                    val action = call.argument<String>("action") ?: ""
                    result.success(sendMediaKey(action))
                }
                "getSystemStatus" -> {
                    result.success(readSystemStatus())
                }
                "isGeminiInstalled" -> {
                    result.success(isPackageInstalled("com.google.android.apps.bard"))
                }
                "sendToGeminiApp" -> {
                    val prompt = call.argument<String>("prompt") ?: ""
                    result.success(openGeminiWithPrompt(prompt))
                }
                "getOptimizationReport" -> {
                    result.success(readOptimizationReport())
                }
                "openOptimizationSetting" -> {
                    val target = call.argument<String>("target") ?: ""
                    result.success(openOptimizationIntent(target))
                }
                "setSystemGrayscale" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    result.success(applySystemGrayscale(enabled))
                }
                "getAppVersionInfo" -> {
                    result.success(readAppVersionInfo())
                }
                "installApk" -> {
                    val path = call.argument<String>("path") ?: ""
                    result.success(installApkFile(path))
                }
                else -> result.notImplemented()
            }
        }

        // 5. Focus Guard / App Blocker & Game Limit Channel
        val bChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BLOCKER_CHANNEL
        )
        blockerMethodChannel = bChannel
        bChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "updateBlockerRules" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val blocked = call.argument<List<String>>("blockedPackages") ?: emptyList()
                    val bwPkgs = call.argument<List<String>>("bwPackages") ?: emptyList()
                    val alwaysBw = call.argument<Boolean>("alwaysBw") ?: false
                    val games = call.argument<List<String>>("gamePackages") ?: emptyList()
                    val weekendsOnly = call.argument<Boolean>("gameWeekendsOnly") ?: false
                    val gameLimitMins = call.argument<Int>("gameDailyLimitMinutes") ?: 30
                    val lockLauncher = call.argument<Boolean>("lockLauncherSettings") ?: true
                    val tempUnlocks = call.argument<Map<String, Any>>("tempUnlocks") ?: emptyMap()

                    val prefs = getSharedPreferences(AppBlockerService.PREFS_NAME, Context.MODE_PRIVATE)
                    prefs.edit()
                        .putBoolean(AppBlockerService.KEY_ENABLED, enabled)
                        .putStringSet(AppBlockerService.KEY_BLOCKED_PKGS, blocked.toSet())
                        .putStringSet(AppBlockerService.KEY_BW_PKGS, bwPkgs.toSet())
                        .putBoolean(AppBlockerService.KEY_ALWAYS_BW, alwaysBw)
                        .putStringSet(AppBlockerService.KEY_GAME_PKGS, games.toSet())
                        .putBoolean(AppBlockerService.KEY_WEEKENDS_ONLY, weekendsOnly)
                        .putInt(AppBlockerService.KEY_GAME_LIMIT_MINS, gameLimitMins)
                        .putBoolean(AppBlockerService.KEY_LOCK_LAUNCHER_SETTINGS, lockLauncher)
                        .putString(
                            AppBlockerService.KEY_TEMP_UNLOCKS,
                            org.json.JSONObject(tempUnlocks).toString()
                        )
                        .apply()

                    val shouldRun = enabled &&
                        hasUsageStatsPermission() &&
                        (blocked.isNotEmpty() || bwPkgs.isNotEmpty() || weekendsOnly || gameLimitMins > 0 || lockLauncher)
                    try {
                        val svcIntent = Intent(this, AppBlockerService::class.java)
                        if (shouldRun) {
                            ContextCompat.startForegroundService(this, svcIntent)
                        } else {
                            stopService(svcIntent)
                        }
                    } catch (_: Exception) {
                    }
                    result.success(true)
                }
                "getBlockerStatus" -> {
                    val overlayGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        Settings.canDrawOverlays(this)
                    } else {
                        true
                    }
                    result.success(
                        mapOf(
                            "monitorRunning" to AppBlockerService.isRunning,
                            "usagePermission" to hasUsageStatsPermission(),
                            "overlayPermission" to overlayGranted,
                            "accessibilityEnabled" to isAnchorAccessibilityEnabled(),
                            "isDefaultLauncher" to isCurrentDefaultLauncher(),
                            "otherLaunchers" to AppBlockerService.queryOtherLauncherPackages(this).toList()
                        )
                    )
                }
                "openAccessibilitySettings" -> {
                    try {
                        startActivity(
                            Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            }
                        )
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                "requestOverlayPermission" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        try {
                            val overlayIntent = Intent(
                                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName")
                            ).apply {
                                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                            }
                            startActivity(overlayIntent)
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(true)
                    }
                }
                "consumePendingBlockedApp" -> {
                    val prefs = getSharedPreferences(AppBlockerService.PREFS_NAME, Context.MODE_PRIVATE)
                    var pkg = intent?.getStringExtra("blocked_pkg")
                        ?: prefs.getString(AppBlockerService.KEY_PENDING_BLOCK_PKG, null)
                    val reason = intent?.getStringExtra("blocked_reason")
                        ?: prefs.getString(AppBlockerService.KEY_PENDING_BLOCK_REASON, null)
                    intent?.removeExtra("blocked_pkg")
                    intent?.removeExtra("blocked_reason")
                    prefs.edit()
                        .remove(AppBlockerService.KEY_PENDING_BLOCK_PKG)
                        .remove(AppBlockerService.KEY_PENDING_BLOCK_REASON)
                        .apply()
                    if (pkg != null && reason == "launcher_lock" &&
                        AppBlockerService.queryOtherLauncherPackages(this).contains(pkg)
                    ) {
                        pkg = null
                    }
                    result.success(if (pkg != null) "$pkg|${reason ?: "blocked"}" else null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        AppBlockerService.isAnchorForeground = true
    }

    override fun onPause() {
        AppBlockerService.isAnchorForeground = false
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val blockedPkg = intent.getStringExtra("blocked_pkg")
        val blockedReason = intent.getStringExtra("blocked_reason") ?: "blocked"
        if (!blockedPkg.isNullOrEmpty()) {
            // Do not replay stale launcher_lock popups while returning Home normally
            if (blockedReason == "launcher_lock" &&
                AppBlockerService.queryOtherLauncherPackages(this).contains(blockedPkg)
            ) {
                intent.removeExtra("blocked_pkg")
                intent.removeExtra("blocked_reason")
                return
            }
            blockerMethodChannel?.invokeMethod("onBlockedAppAttempt", "$blockedPkg|$blockedReason")
        }
    }

    private fun isAnchorAccessibilityEnabled(): Boolean {
        if (AnchorAccessibilityService.isConnected) return true
        return try {
            val enabled = Settings.Secure.getString(
                contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            ) ?: return false
            val target = "$packageName/${AnchorAccessibilityService::class.java.name}"
            val shortTarget = "$packageName/.AnchorAccessibilityService"
            enabled.split(':').any {
                it.equals(target, ignoreCase = true) ||
                    it.equals(shortTarget, ignoreCase = true)
            }
        } catch (_: Exception) {
            false
        }
    }

    override fun onDestroy() {
        bgExecutor.shutdown()
        super.onDestroy()
    }

    private fun updateStreakWidgets() {
        val intent = Intent(this, StreakWidgetProvider::class.java).apply {
            action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
            val ids = AppWidgetManager.getInstance(this@MainActivity).getAppWidgetIds(
                ComponentName(this@MainActivity, StreakWidgetProvider::class.java)
            )
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
        }
        sendBroadcast(intent)
    }

    private fun updateTasksWidgets() {
        val appWidgetManager = AppWidgetManager.getInstance(this)
        val componentName = ComponentName(this, TasksWidgetProvider::class.java)
        val ids = appWidgetManager.getAppWidgetIds(componentName)

        // Notify tasks ListView in RemoteViews to fetch latest data
        // R.id.tasks_list_view should correspond to the layout resource id
        val viewId = resources.getIdentifier("tasks_list_view", "id", packageName)
        if (viewId != 0) {
            appWidgetManager.notifyAppWidgetViewDataChanged(ids, viewId)
        }

        val intent = Intent(this, TasksWidgetProvider::class.java).apply {
            action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
        }
        sendBroadcast(intent)
    }

    private fun setWallpaper(path: String, type: String): Boolean {
        var bitmap: Bitmap? = null
        return try {
            val file = java.io.File(path)
            if (!file.exists()) return false
            bitmap = BitmapFactory.decodeFile(path) ?: return false
            val wallpaperManager = WallpaperManager.getInstance(this)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val flag = when (type) {
                    "lock" -> WallpaperManager.FLAG_LOCK
                    "home" -> WallpaperManager.FLAG_SYSTEM
                    "both" -> WallpaperManager.FLAG_SYSTEM or WallpaperManager.FLAG_LOCK
                    else -> WallpaperManager.FLAG_SYSTEM
                }
                wallpaperManager.setBitmap(bitmap, null, true, flag)
            } else {
                wallpaperManager.setBitmap(bitmap)
            }
            true
        } catch (e: Exception) {
            e.printStackTrace()
            false
        } finally {
            try {
                bitmap?.recycle()
            } catch (_: Exception) {
            }
        }
    }

    private fun hasUsageStatsPermission(): Boolean {
        val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                packageName
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                packageName
            )
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun openUsageAccessSettings() {
        val intent = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
            data = Uri.parse("package:$packageName")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        startActivity(intent)
    }

    private fun getUsageStats(startTime: Long, endTime: Long): List<Map<String, Any>> {
        if (!hasUsageStatsPermission()) {
            return emptyList()
        }
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager

        // Compute exact in-window foreground durations from UsageEvents so today's
        // screen time and BGMI/game time never bleed yesterday's bucketed totals or count screen-off time.
        val durations = mutableMapOf<String, Long>()
        val lastUsedMap = mutableMapOf<String, Long>()
        val activeStart = mutableMapOf<String, Long>()
        fun closeActiveSessionsAt(ts: Long, exceptPkg: String? = null) {
            val iter = activeStart.entries.iterator()
            while (iter.hasNext()) {
                val entry = iter.next()
                if (exceptPkg != null && entry.key == exceptPkg) continue
                if (ts > entry.value) {
                    durations[entry.key] = (durations[entry.key] ?: 0L) + (ts - entry.value)
                }
                iter.remove()
            }
        }
        try {
            val events = usm.queryEvents(startTime, endTime)
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                val ts = event.timeStamp
                val type = event.eventType
                // SCREEN_NON_INTERACTIVE(16), KEYGUARD_SHOWN(17), DEVICE_SHUTDOWN(26)
                if (type == 16 || type == 17 || type == 26) {
                    closeActiveSessionsAt(ts)
                    continue
                }
                val pkg = event.packageName ?: continue
                when (type) {
                    UsageEvents.Event.ACTIVITY_RESUMED -> {
                        closeActiveSessionsAt(ts, exceptPkg = pkg)
                        if (!activeStart.containsKey(pkg)) {
                            activeStart[pkg] = ts
                        }
                        if (ts > (lastUsedMap[pkg] ?: 0L)) lastUsedMap[pkg] = ts
                    }
                    UsageEvents.Event.ACTIVITY_PAUSED,
                    UsageEvents.Event.ACTIVITY_STOPPED -> {
                        val started = activeStart.remove(pkg)
                        if (started != null && ts >= started) {
                            durations[pkg] = (durations[pkg] ?: 0L) + (ts - started)
                        }
                        if (ts > (lastUsedMap[pkg] ?: 0L)) lastUsedMap[pkg] = ts
                    }
                }
            }
            closeActiveSessionsAt(endTime)
        } catch (_: Exception) {
        }

        if (durations.isNotEmpty()) {
            return durations.entries
                .filter { it.value > 0L }
                .map { (pkg, ms) ->
                    mapOf(
                        "packageName" to pkg,
                        "totalTimeInForeground" to ms,
                        "lastTimeUsed" to (lastUsedMap[pkg] ?: endTime)
                    )
                }
        }

        // Fallback if ROM withheld granular UsageEvents
        val stats = usm.queryUsageStats(
            UsageStatsManager.INTERVAL_DAILY,
            startTime,
            endTime
        )
        return stats.map { s ->
            mapOf(
                "packageName" to s.packageName,
                "totalTimeInForeground" to s.totalTimeInForeground,
                "lastTimeUsed" to s.lastTimeUsed
            )
        }
    }

    private fun getUsageEvents(startTime: Long, endTime: Long): List<Map<String, Any>> {
        if (!hasUsageStatsPermission()) {
            return emptyList()
        }
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val events = usm.queryEvents(startTime, endTime)
        val result = mutableListOf<Map<String, Any>>()
        val event = UsageEvents.Event()

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            result.add(
                mapOf(
                    "packageName" to event.packageName,
                    "timeStamp" to event.timeStamp,
                    "eventType" to event.eventType
                )
            )
        }
        return result
    }

    private fun queryInstalledLauncherApps(includeSystem: Boolean = false): List<Map<String, Any>> {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_MAIN, null).apply {
            addCategory(Intent.CATEGORY_LAUNCHER)
        }
        val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            pm.queryIntentActivities(intent, 0)
        }

        val seen = HashSet<String>()
        val items = mutableListOf<Map<String, Any>>()
        for (info in resolved) {
            val pkg = info.activityInfo?.packageName ?: continue
            if (pkg == packageName || !seen.add(pkg)) continue
            val label = info.loadLabel(pm)?.toString()?.trim().takeUnless { it.isNullOrEmpty() } ?: pkg
            var isSystem = false
            var isGame = false
            try {
                val appInfo = pm.getApplicationInfo(pkg, 0)
                isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    isGame = appInfo.category == ApplicationInfo.CATEGORY_GAME
                }
            } catch (_: Exception) {
            }
            items.add(
                mapOf(
                    "packageName" to pkg,
                    "label" to label,
                    "isSystem" to isSystem,
                    "isGame" to isGame
                )
            )
        }

        if (includeSystem) {
            val allApps = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.getInstalledApplications(0)
            }
            for (appInfo in allApps) {
                val pkg = appInfo.packageName ?: continue
                if (pkg == packageName || pkg == "com.android.systemui" || !seen.add(pkg)) continue
                val hasLaunchIntent = pm.getLaunchIntentForPackage(pkg) != null
                val isUsefulSystem = pkg == "com.android.settings" ||
                    pkg == "com.android.vending" ||
                    pkg.contains("launcher") ||
                    hasLaunchIntent ||
                    (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) == 0
                if (!isUsefulSystem) continue
                val label = try {
                    pm.getApplicationLabel(appInfo)?.toString()?.trim().takeUnless { it.isNullOrEmpty() } ?: pkg
                } catch (_: Exception) {
                    pkg
                }
                val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                val isGame = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    appInfo.category == ApplicationInfo.CATEGORY_GAME
                } else {
                    false
                }
                items.add(
                    mapOf(
                        "packageName" to pkg,
                        "label" to label,
                        "isSystem" to isSystem,
                        "isGame" to isGame
                    )
                )
            }
        }

        items.sortBy { (it["label"] as String).lowercase() }
        return items
    }

    private fun loadAppIconBytes(pkg: String): ByteArray? {
        return try {
            val drawable = packageManager.getApplicationIcon(pkg)
            val bitmap = drawableToBitmap(drawable, 72)
            val stream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
            stream.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    private fun drawableToBitmap(drawable: Drawable, sizePx: Int): Bitmap {
        if (drawable is BitmapDrawable && drawable.bitmap != null) {
            return Bitmap.createScaledBitmap(drawable.bitmap, sizePx, sizePx, true)
        }
        val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, sizePx, sizePx)
        drawable.draw(canvas)
        return bitmap
    }

    private fun launchPackage(pkg: String): Boolean {
        return try {
            val intent = packageManager.getLaunchIntentForPackage(pkg)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            } ?: return false
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openQuickIntent(kind: String): Boolean {
        return try {
            val intent = when (kind) {
                "phone" -> Intent(Intent.ACTION_DIAL)
                "messages" -> Intent(Intent.ACTION_MAIN).apply {
                    addCategory(Intent.CATEGORY_APP_MESSAGING)
                }
                "camera" -> Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA)
                else -> return false
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openHomeSettings(): Boolean {
        val prefs = getSharedPreferences(AppBlockerService.PREFS_NAME, Context.MODE_PRIVATE)
        val lockLauncher = prefs.getBoolean(AppBlockerService.KEY_LOCK_LAUNCHER_SETTINGS, true)
        if (isCurrentDefaultLauncher() && lockLauncher) {
            AppBlockerService.triggerBlockOverlay(
                context = this,
                prefs = prefs,
                fgPkg = "com.android.settings",
                blockReason = "launcher_lock",
                cooldownMs = 300L,
            )
            blockerMethodChannel?.invokeMethod("onBlockedAppAttempt", "com.android.settings|launcher_lock")
            return false
        }
        prefs.edit()
            .putLong(AppBlockerService.KEY_LAUNCHER_BYPASS_UNTIL_MS, System.currentTimeMillis() + 20_000L)
            .apply()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                val rm = getSystemService(RoleManager::class.java)
                if (rm != null && rm.isRoleAvailable(RoleManager.ROLE_HOME) && !rm.isRoleHeld(RoleManager.ROLE_HOME)) {
                    val roleIntent = rm.createRequestRoleIntent(RoleManager.ROLE_HOME)
                    startActivityForResult(roleIntent, 4012)
                    return true
                }
            } catch (_: Exception) {
            }
        }
        return try {
            val homeIntent = Intent(Settings.ACTION_HOME_SETTINGS).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            startActivity(homeIntent)
            true
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_SETTINGS).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                })
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun readAppVersionInfo(): Map<String, Any> {
        return try {
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, 0)
            }
            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
            val canInstall = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                packageManager.canRequestPackageInstalls()
            } else {
                true
            }
            mapOf(
                "packageName" to packageName,
                "versionName" to (info.versionName ?: "1.0.0"),
                "versionCode" to code,
                "canInstallPackages" to canInstall
            )
        } catch (_: Exception) {
            mapOf(
                "packageName" to packageName,
                "versionName" to "1.0.0",
                "versionCode" to 1L,
                "canInstallPackages" to false
            )
        }
    }

    private fun installApkFile(path: String): Map<String, Any> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            return try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName")
                    ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                )
                mapOf("started" to false, "needsPermission" to true)
            } catch (_: Exception) {
                mapOf("started" to false, "needsPermission" to true)
            }
        }
        return try {
            val file = java.io.File(path)
            if (!file.exists()) {
                return mapOf("started" to false, "error" to "APK file not found")
            }
            val uri = FileProvider.getUriForFile(this, "${packageName}.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
            mapOf("started" to true, "needsPermission" to false)
        } catch (e: Exception) {
            mapOf("started" to false, "error" to (e.message ?: "Install failed"))
        }
    }

    private fun isCurrentDefaultLauncher(): Boolean {
        return try {
            val intent = Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
            }
            val resolveInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.resolveActivity(intent, PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()))
            } else {
                @Suppress("DEPRECATION")
                packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
            }
            resolveInfo?.activityInfo?.packageName == packageName
        } catch (_: Exception) {
            false
        }
    }

    private fun sendMediaKey(action: String): Boolean {
        return try {
            val keyCode = when (action) {
                "play_pause" -> KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
                "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
                "previous" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
                else -> return false
            }
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val now = SystemClock.uptimeMillis()
            audioManager.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0))
            audioManager.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0))
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun isPackageInstalled(pkg: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(pkg, 0)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openGeminiWithPrompt(prompt: String): Boolean {
        val geminiPkg = "com.google.android.apps.bard"
        val cleanPrompt = prompt.trim()
        if (isPackageInstalled(geminiPkg)) {
            if (cleanPrompt.isNotEmpty()) {
                try {
                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, cleanPrompt)
                        setPackage(geminiPkg)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    if (sendIntent.resolveActivity(packageManager) != null) {
                        startActivity(sendIntent)
                        return true
                    }
                } catch (_: Exception) {
                }
            }
            if (launchPackage(geminiPkg)) return true
        }
        return try {
            val webUri = if (cleanPrompt.isEmpty()) {
                "https://gemini.google.com"
            } else {
                "https://gemini.google.com/app?q=${Uri.encode(cleanPrompt)}"
            }
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(webUri)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            })
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun readNetworkLabel(): String {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val network = cm.activeNetwork ?: return "OFFLINE"
            val caps = cm.getNetworkCapabilities(network) ?: return "OFFLINE"
            when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "WIFI"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "5G/LTE"
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ETH"
                else -> "NET"
            }
        } catch (_: Exception) {
            "NET"
        }
    }

    private fun readBatteryTempC(): Double {
        return try {
            val intent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val tenths = intent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) ?: 0
            tenths / 10.0
        } catch (_: Exception) {
            0.0
        }
    }

    private fun readOptimizationReport(): Map<String, Any> {
        val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        am.getMemoryInfo(memInfo)
        val freeRamMb = (memInfo.availMem / (1024L * 1024L)).toInt()
        val totalRamMb = (memInfo.totalMem / (1024L * 1024L)).toInt()

        val stat = StatFs(Environment.getDataDirectory().path)
        val freeStorageGb = (stat.availableBytes.toDouble() / (1024.0 * 1024.0 * 1024.0))
        val totalStorageGb = (stat.totalBytes.toDouble() / (1024.0 * 1024.0 * 1024.0))

        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val isPowerSave = pm.isPowerSaveMode
        val isBatteryUnrestricted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            pm.isIgnoringBatteryOptimizations(packageName)
        } else {
            true
        }
        val daltonEnabled = isDaltonizerMonochrome()
        val writeSecureGranted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.WRITE_SECURE_SETTINGS
        ) == PackageManager.PERMISSION_GRANTED
        val sys = readSystemStatus()
        return mapOf(
            "freeRamMb" to freeRamMb,
            "totalRamMb" to totalRamMb,
            "lowMemory" to memInfo.lowMemory,
            "freeStorageGb" to ((freeStorageGb * 10).toInt() / 10.0),
            "totalStorageGb" to ((totalStorageGb * 10).toInt() / 10.0),
            "batteryLevel" to (sys["batteryLevel"] ?: -1),
            "isCharging" to (sys["isCharging"] ?: false),
            "batteryTempC" to readBatteryTempC(),
            "powerSaveMode" to isPowerSave,
            "anchorBatteryUnrestricted" to isBatteryUnrestricted,
            "systemGrayscaleEnabled" to daltonEnabled,
            "writeSecureSettingsGranted" to writeSecureGranted,
            "usagePermission" to hasUsageStatsPermission(),
            "networkType" to (sys["networkType"] ?: "WIFI"),
            "bgmiInstalled" to isPackageInstalled("com.pubg.imobile"),
            "geminiInstalled" to isPackageInstalled("com.google.android.apps.bard")
        )
    }

    private fun isDaltonizerMonochrome(): Boolean {
        return try {
            Settings.Secure.getInt(contentResolver, "accessibility_display_daltonizer_enabled", 0) == 1 &&
                Settings.Secure.getInt(contentResolver, "accessibility_display_daltonizer", -1) == 0
        } catch (_: Exception) {
            false
        }
    }

    private fun applySystemGrayscale(enabled: Boolean): Map<String, Any> {
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.WRITE_SECURE_SETTINGS
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            return mapOf(
                "applied" to false,
                "permissionGranted" to false,
                "enabled" to isDaltonizerMonochrome()
            )
        }
        return try {
            if (enabled) {
                Settings.Secure.putInt(contentResolver, "accessibility_display_daltonizer", 0)
            }
            Settings.Secure.putInt(
                contentResolver,
                "accessibility_display_daltonizer_enabled",
                if (enabled) 1 else 0
            )
            mapOf(
                "applied" to true,
                "permissionGranted" to true,
                "enabled" to isDaltonizerMonochrome()
            )
        } catch (_: Exception) {
            mapOf(
                "applied" to false,
                "permissionGranted" to true,
                "enabled" to isDaltonizerMonochrome()
            )
        }
    }

    private fun openOptimizationIntent(target: String): Boolean {
        return try {
            val intent = when (target) {
                "grayscale" -> Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                "battery_saver" -> Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)
                "battery_optimization" -> Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                "bgmi_battery" -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.parse(
                        "package:${if (isPackageInstalled("com.pubg.imobile")) "com.pubg.imobile" else packageName}"
                    )
                }
                "developer_options" -> Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)
                "storage" -> Intent(Settings.ACTION_INTERNAL_STORAGE_SETTINGS)
                "display" -> Intent(Settings.ACTION_DISPLAY_SETTINGS)
                else -> Intent(Settings.ACTION_SETTINGS)
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            true
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                })
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun readSystemStatus(): Map<String, Any> {
        val batteryPct = try {
            val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
            bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        } catch (_: Exception) {
            -1
        }
        val bmCharging = try {
            val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
            bm.isCharging
        } catch (_: Exception) {
            false
        }
        val freeRamMb = try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val memInfo = ActivityManager.MemoryInfo()
            am.getMemoryInfo(memInfo)
            (memInfo.availMem / (1024L * 1024L)).toInt()
        } catch (_: Exception) {
            -1
        }
        return mapOf(
            "batteryLevel" to batteryPct,
            "isCharging" to bmCharging,
            "isDefaultLauncher" to isCurrentDefaultLauncher(),
            "networkType" to readNetworkLabel(),
            "freeRamMb" to freeRamMb,
            "batteryTempC" to readBatteryTempC()
        )
    }
}
