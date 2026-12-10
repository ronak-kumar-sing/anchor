package com.example.anchor

import android.Manifest
import android.app.AppOpsManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.IBinder
import android.os.Process
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.util.Calendar
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Background guard that enforces Anchor's app blocklist (any app, including
 * Settings/system apps), launcher-change protection, weekend game lock, and
 * daily game timer across the Android device.
 */
class AppBlockerService : Service() {

    companion object {
        const val PREFS_NAME = "AnchorBlockerPrefs"
        const val KEY_ENABLED = "enabled"
        const val KEY_BLOCKED_PKGS = "blocked_pkgs"
        const val KEY_BW_PKGS = "bw_pkgs"
        const val KEY_ALWAYS_BW = "always_bw"
        const val KEY_GAME_PKGS = "game_pkgs"
        const val KEY_WEEKENDS_ONLY = "weekends_only"
        const val KEY_GAME_LIMIT_MINS = "game_limit_mins"
        const val KEY_LOCK_LAUNCHER_SETTINGS = "lock_launcher_settings"
        const val KEY_LAUNCHER_BYPASS_UNTIL_MS = "launcher_bypass_until_ms"
        const val KEY_TEMP_UNLOCKS = "temp_unlocks"
        const val KEY_PENDING_BLOCK_PKG = "pending_block_pkg"
        const val KEY_PENDING_BLOCK_REASON = "pending_block_reason"

        private const val CHANNEL_ID = "anchor_focus_guard"
        private const val NOTIF_ID = 4102

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var isAnchorForeground: Boolean = false

        @Volatile
        private var lastSharedTriggerPkg: String? = null

        @Volatile
        private var lastSharedTriggerMs: Long = 0L

        @Volatile
        private var autoAppliedBwForApp: Boolean = false

        @Volatile
        private var cachedOtherLaunchers: Set<String> = emptySet()

        @Volatile
        private var cachedLaunchersAtMs: Long = 0L

        fun hasWriteSecureSettings(context: Context): Boolean {
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.WRITE_SECURE_SETTINGS
            ) == PackageManager.PERMISSION_GRANTED
        }

        fun hasUsagePermission(context: Context): Boolean {
            val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                appOps.unsafeCheckOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS,
                    Process.myUid(),
                    context.packageName
                )
            } else {
                @Suppress("DEPRECATION")
                appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_GET_USAGE_STATS,
                    Process.myUid(),
                    context.packageName
                )
            }
            return mode == AppOpsManager.MODE_ALLOWED
        }

        fun isCurrentDefaultLauncher(context: Context): Boolean {
            return try {
                val intent = Intent(Intent.ACTION_MAIN).apply {
                    addCategory(Intent.CATEGORY_HOME)
                }
                val resolveInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    context.packageManager.resolveActivity(
                        intent,
                        PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong())
                    )
                } else {
                    @Suppress("DEPRECATION")
                    context.packageManager.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
                }
                resolveInfo?.activityInfo?.packageName == context.packageName
            } catch (_: Exception) {
                false
            }
        }

        fun queryOtherLauncherPackages(context: Context): Set<String> {
            val now = System.currentTimeMillis()
            if (cachedOtherLaunchers.isNotEmpty() && (now - cachedLaunchersAtMs) < 30_000L) {
                return cachedOtherLaunchers
            }
            return try {
                val intent = Intent(Intent.ACTION_MAIN).apply {
                    addCategory(Intent.CATEGORY_HOME)
                }
                val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    context.packageManager.queryIntentActivities(
                        intent,
                        PackageManager.ResolveInfoFlags.of(0L)
                    )
                } else {
                    @Suppress("DEPRECATION")
                    context.packageManager.queryIntentActivities(intent, 0)
                }
                val pkgs = HashSet<String>()
                for (info in resolved) {
                    val pkg = info.activityInfo?.packageName ?: continue
                    if (pkg != context.packageName &&
                        pkg != "android" &&
                        pkg != "com.android.settings" &&
                        pkg != "com.google.android.setupwizard"
                    ) {
                        pkgs.add(pkg)
                    }
                }
                cachedOtherLaunchers = pkgs
                cachedLaunchersAtMs = now
                pkgs
            } catch (_: Exception) {
                emptySet()
            }
        }

        fun applyBlackAppMode(context: Context, prefs: SharedPreferences, fgPkg: String) {
            val bwPkgs = prefs.getStringSet(KEY_BW_PKGS, emptySet()) ?: emptySet()
            val alwaysBw = prefs.getBoolean(KEY_ALWAYS_BW, false)
            if (!alwaysBw && bwPkgs.isNotEmpty() && hasWriteSecureSettings(context)) {
                val isBlackApp = bwPkgs.contains(fgPkg)
                if (isBlackApp && !autoAppliedBwForApp) {
                    Settings.Secure.putInt(context.contentResolver, "accessibility_display_daltonizer", 0)
                    Settings.Secure.putInt(context.contentResolver, "accessibility_display_daltonizer_enabled", 1)
                    autoAppliedBwForApp = true
                } else if (!isBlackApp && autoAppliedBwForApp && fgPkg != context.packageName) {
                    Settings.Secure.putInt(context.contentResolver, "accessibility_display_daltonizer_enabled", 0)
                    autoAppliedBwForApp = false
                }
            } else if (alwaysBw) {
                autoAppliedBwForApp = false
            }
        }

        fun isGamePackage(context: Context, pkg: String, registeredGamePkgs: Set<String>): Boolean {
            if (registeredGamePkgs.contains(pkg)) return true
            val lower = pkg.lowercase()
            val hints = listOf(
                "pubg", "bgmi", "imobile", "freefire", "roblox", "supercell",
                "clash", "brawlstars", "callofduty", "activision", "subwaysurf",
                "genshin", "mihoyo", "hoyoverse", "mobile.legends", "ludo",
                "efootball", "easports", "stumble", "amongus", "tetris", "chess"
            )
            if (hints.any { lower.contains(it) }) return true
            return try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.packageManager.getApplicationInfo(pkg, 0).category == ApplicationInfo.CATEGORY_GAME
                } else {
                    false
                }
            } catch (_: Exception) {
                false
            }
        }

        fun isSettingsOrRolePackage(pkg: String): Boolean {
            return pkg == "com.android.settings" ||
                pkg == "com.android.permissioncontroller" ||
                pkg == "com.google.android.permissioncontroller" ||
                pkg == "com.android.packageinstaller" ||
                pkg == "com.google.android.packageinstaller" ||
                pkg == "android"
        }

        fun evaluateWindowRule(
            context: Context,
            prefs: SharedPreferences,
            fgPkg: String,
            fgClass: String?,
            visibleTexts: List<String>?,
            todayGameMins: Int,
        ): String? {
            if (!prefs.getBoolean(KEY_ENABLED, false)) return null
            if (fgPkg == context.packageName || fgPkg == "com.android.systemui") {
                return null
            }

            // Skip if temporarily unlocked by Anchor AI / user.
            val nowMs = System.currentTimeMillis()
            val unlockRaw = prefs.getString(KEY_TEMP_UNLOCKS, null)
            if (!unlockRaw.isNullOrEmpty()) {
                try {
                    val unlockUntil = org.json.JSONObject(unlockRaw).optLong(fgPkg, 0L)
                    if (unlockUntil > nowMs) return null
                } catch (_: Exception) {
                }
            }

            // 1. Explicit user/AI blocklist — blocks ANY app (social, browsers, Play Store, Settings, system apps).
            val blockedPkgs = prefs.getStringSet(KEY_BLOCKED_PKGS, emptySet()) ?: emptySet()
            if (blockedPkgs.contains(fgPkg)) {
                return "blocked"
            }

            // 2. Launcher & Settings lock — block Settings/Role screens that change the default launcher
            //    or tamper with Anchor while Anchor is active (without blocking OS Quickstep gestures).
            val lockLauncher = prefs.getBoolean(KEY_LOCK_LAUNCHER_SETTINGS, true)
            if (lockLauncher) {
                val bypassUntil = prefs.getLong(KEY_LAUNCHER_BYPASS_UNTIL_MS, 0L)
                val inIntentionalSetupBypass = nowMs < bypassUntil && isSettingsOrRolePackage(fgPkg)
                if (!inIntentionalSetupBypass && isSettingsOrRolePackage(fgPkg)) {
                    val lowerClass = (fgClass ?: "").lowercase()
                    val joinedText = visibleTexts
                        ?.joinToString(" \n ")
                        ?.lowercase()
                        ?: ""

                    val classTargetsLauncher = lowerClass.contains("defaultapp") ||
                        lowerClass.contains("managedefault") ||
                        lowerClass.contains("homesetting") ||
                        lowerClass.contains("homeapp") ||
                        lowerClass.contains("defaulthome") ||
                        lowerClass.contains("rolerequest") ||
                        lowerClass.contains("role.ui") ||
                        lowerClass.contains("preferredlist")

                    val isPermissionGrantDialog =
                        joinedText.contains("usage access") ||
                        joinedText.contains("permit usage") ||
                        joinedText.contains("accessibility") ||
                        joinedText.contains("display over other apps") ||
                        joinedText.contains("notification access")

                    val textTargetsLauncher = joinedText.contains("default home app") ||
                        joinedText.contains("choose a home app") ||
                        joinedText.contains("choose default home") ||
                        joinedText.contains("select home app") ||
                        joinedText.contains("home app") ||
                        joinedText.contains("default launcher") ||
                        joinedText.contains("switch launcher") ||
                        (joinedText.contains("default apps") &&
                            (joinedText.contains("launcher") || joinedText.contains("home")))

                    val textTampersAnchor = !isPermissionGrantDialog &&
                        isCurrentDefaultLauncher(context) &&
                        joinedText.contains("anchor") &&
                        (joinedText.contains("force stop") ||
                            joinedText.contains("uninstall") ||
                            joinedText.contains("open by default") ||
                            joinedText.contains("clear defaults"))

                    if (classTargetsLauncher || textTargetsLauncher || textTampersAnchor) {
                        return "launcher_lock"
                    }
                }
            }

            // 3. Weekend game lock & daily game timer.
            val gamePkgs = prefs.getStringSet(KEY_GAME_PKGS, emptySet()) ?: emptySet()
            val weekendsOnly = prefs.getBoolean(KEY_WEEKENDS_ONLY, false)
            val gameLimitMins = prefs.getInt(KEY_GAME_LIMIT_MINS, 30)
            if (isGamePackage(context, fgPkg, gamePkgs)) {
                val cal = Calendar.getInstance()
                val dayOfWeek = cal.get(Calendar.DAY_OF_WEEK)
                val isWeekend = dayOfWeek == Calendar.SATURDAY || dayOfWeek == Calendar.SUNDAY
                if (weekendsOnly && !isWeekend) {
                    return "weekend_only"
                }
                if (gameLimitMins > 0 && todayGameMins >= gameLimitMins) {
                    return "game_limit"
                }
            }

            return null
        }

        fun triggerBlockOverlay(
            context: Context,
            prefs: SharedPreferences,
            fgPkg: String,
            blockReason: String,
            cooldownMs: Long = 1400L,
        ) {
            val nowMs = System.currentTimeMillis()
            if (lastSharedTriggerPkg == fgPkg && (nowMs - lastSharedTriggerMs) < cooldownMs) {
                return
            }
            lastSharedTriggerPkg = fgPkg
            lastSharedTriggerMs = nowMs

            prefs.edit()
                .putString(KEY_PENDING_BLOCK_PKG, fgPkg)
                .putString(KEY_PENDING_BLOCK_REASON, blockReason)
                .apply()

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                )
                putExtra("blocked_pkg", fgPkg)
                putExtra("blocked_reason", blockReason)
            }
            try {
                context.startActivity(launchIntent)
            } catch (_: Exception) {
            }
        }
    }

    private val executor = Executors.newSingleThreadScheduledExecutor()
    private var monitorTask: ScheduledFuture<*>? = null
    private var cachedGameMins: Int = 0
    private var lastGameSnapshotMs: Long = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        ensureNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIF_ID,
                notification,
                android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }

        if (monitorTask == null || monitorTask?.isCancelled == true) {
            monitorTask = executor.scheduleWithFixedDelay(
                { checkForegroundAppSafe() },
                100,
                600,
                TimeUnit.MILLISECONDS
            )
        }
        return START_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        monitorTask?.cancel(true)
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun checkForegroundAppSafe() {
        try {
            // Never interrupt or re-trigger while Anchor itself is visibly in foreground.
            if (isAnchorForeground) return
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_ENABLED, false)) return
            if (!hasUsagePermission(this)) return

            val blockedPkgs = prefs.getStringSet(KEY_BLOCKED_PKGS, emptySet()) ?: emptySet()
            val bwPkgs = prefs.getStringSet(KEY_BW_PKGS, emptySet()) ?: emptySet()
            val gamePkgs = prefs.getStringSet(KEY_GAME_PKGS, emptySet()) ?: emptySet()
            val weekendsOnly = prefs.getBoolean(KEY_WEEKENDS_ONLY, false)
            val gameLimitMins = prefs.getInt(KEY_GAME_LIMIT_MINS, 30)
            val lockLauncher = prefs.getBoolean(KEY_LOCK_LAUNCHER_SETTINGS, true)

            if (blockedPkgs.isEmpty() &&
                bwPkgs.isEmpty() &&
                !weekendsOnly &&
                gameLimitMins <= 0 &&
                !lockLauncher
            ) {
                return
            }

            val nowMs = System.currentTimeMillis()
            val recent = queryLatestForegroundActivity()
            val shouldRefreshGameSnapshot = (nowMs - lastGameSnapshotMs) >= 4500L ||
                (recent.foregroundPackage != null && isGamePackage(this, recent.foregroundPackage, gamePkgs))

            val fgPkg: String?
            val fgClass: String?
            if (shouldRefreshGameSnapshot || recent.foregroundPackage == null) {
                val snapshot = queryTodayUsageSnapshot(gamePkgs)
                cachedGameMins = snapshot.totalGameMinutes
                lastGameSnapshotMs = nowMs
                fgPkg = recent.foregroundPackage ?: snapshot.foregroundPackage
                fgClass = recent.className ?: snapshot.foregroundClass
            } else {
                fgPkg = recent.foregroundPackage
                fgClass = recent.className
            }

            if (fgPkg == null) return

            applyBlackAppMode(this, prefs, fgPkg)

            val reason = evaluateWindowRule(
                context = this,
                prefs = prefs,
                fgPkg = fgPkg,
                fgClass = fgClass,
                visibleTexts = null,
                todayGameMins = cachedGameMins,
            ) ?: return

            triggerBlockOverlay(this, prefs, fgPkg, reason)
        } catch (_: Exception) {
        }
    }

    private data class ForegroundEventInfo(
        val foregroundPackage: String?,
        val className: String?,
    )

    private data class TodayUsageSnapshot(
        val foregroundPackage: String?,
        val foregroundClass: String?,
        val totalGameMinutes: Int,
    )

    private fun queryLatestForegroundActivity(): ForegroundEventInfo {
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val endMs = System.currentTimeMillis()
        val startMs = endMs - 45_000L
        val events = usm.queryEvents(startMs, endMs)
        val event = UsageEvents.Event()
        var latestPkg: String? = null
        var latestClass: String? = null
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val type = event.eventType
            if (type == 16 || type == 17 || type == 26) {
                latestPkg = null
                latestClass = null
                continue
            }
            if (type == UsageEvents.Event.ACTIVITY_RESUMED) {
                latestPkg = event.packageName
                latestClass = event.className
            } else if (type == UsageEvents.Event.ACTIVITY_PAUSED ||
                type == UsageEvents.Event.ACTIVITY_STOPPED
            ) {
                if (event.packageName == latestPkg) {
                    latestPkg = null
                    latestClass = null
                }
            }
        }
        return ForegroundEventInfo(latestPkg, latestClass)
    }

    /**
     * Scans today's UsageEvents from midnight so long continuous game sessions
     * always resolve exact game minutes including the ongoing session.
     */
    private fun queryTodayUsageSnapshot(registeredGamePkgs: Set<String>): TodayUsageSnapshot {
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val cal = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val startMs = cal.timeInMillis
        val endMs = System.currentTimeMillis()
        val events = usm.queryEvents(startMs, endMs)
        val event = UsageEvents.Event()

        val durations = mutableMapOf<String, Long>()
        val activeStart = mutableMapOf<String, Long>()
        var currentFgPkg: String? = null
        var currentFgClass: String? = null

        fun closeAllAt(ts: Long, exceptPkg: String? = null) {
            val iter = activeStart.entries.iterator()
            while (iter.hasNext()) {
                val e = iter.next()
                if (exceptPkg != null && e.key == exceptPkg) continue
                if (ts > e.value) {
                    durations[e.key] = (durations[e.key] ?: 0L) + (ts - e.value)
                }
                iter.remove()
            }
        }

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val ts = event.timeStamp
            val type = event.eventType
            if (type == 16 || type == 17 || type == 26) {
                closeAllAt(ts)
                currentFgPkg = null
                currentFgClass = null
                continue
            }
            val pkg = event.packageName ?: continue
            when (type) {
                UsageEvents.Event.ACTIVITY_RESUMED -> {
                    closeAllAt(ts, exceptPkg = pkg)
                    if (!activeStart.containsKey(pkg)) {
                        activeStart[pkg] = ts
                    }
                    currentFgPkg = pkg
                    currentFgClass = event.className
                }
                UsageEvents.Event.ACTIVITY_PAUSED,
                UsageEvents.Event.ACTIVITY_STOPPED -> {
                    val started = activeStart.remove(pkg)
                    if (started != null && ts >= started) {
                        durations[pkg] = (durations[pkg] ?: 0L) + (ts - started)
                    }
                    if (currentFgPkg == pkg) {
                        currentFgPkg = null
                        currentFgClass = null
                    }
                }
            }
        }

        if (currentFgPkg == null && activeStart.isNotEmpty()) {
            currentFgPkg = activeStart.maxByOrNull { it.value }?.key
        }
        closeAllAt(endMs)

        var totalGameMs = 0L
        for ((pkg, ms) in durations) {
            if (isGamePackage(this, pkg, registeredGamePkgs)) {
                totalGameMs += ms
            }
        }
        return TodayUsageSnapshot(
            foregroundPackage = currentFgPkg,
            foregroundClass = currentFgClass,
            totalGameMinutes = (totalGameMs / 60_000L).toInt()
        )
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Anchor Focus Guard",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Monitors blocked apps, launcher lock, and game timer rules"
                setShowBadge(false)
            }
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Anchor Focus Guard active")
            .setContentText("App blocklist, launcher lock & game timer running")
            .setSmallIcon(R.mipmap.launcher_icon)
            .setOngoing(true)
            .setContentIntent(pi)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()
    }
}
