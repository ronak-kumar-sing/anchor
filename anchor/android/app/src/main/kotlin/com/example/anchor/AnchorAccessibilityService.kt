package com.example.anchor

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import java.util.ArrayDeque

/**
 * Instant Accessibility-backed Focus Guard that blocks any locked app immediately,
 * snaps out of Settings screens attempting to change the default Home launcher,
 * and toggles Black-App hardware grayscale seamlessly.
 */
class AnchorAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var isConnected: Boolean = false
            private set
    }

    private var cachedGameMins: Int = 0
    private var lastContentCheckMs: Long = 0L

    override fun onServiceConnected() {
        super.onServiceConnected()
        isConnected = true
    }

    override fun onDestroy() {
        isConnected = false
        super.onDestroy()
    }

    override fun onInterrupt() {
        // Nothing to release
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        if (AppBlockerService.isAnchorForeground) return
        val pkg = event.packageName?.toString() ?: return
        if (pkg == packageName || pkg == "com.android.systemui") return

        val nowMs = System.currentTimeMillis()
        if (event.eventType == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED &&
            (nowMs - lastContentCheckMs) < 180L
        ) {
            return
        }
        lastContentCheckMs = nowMs

        val prefs = getSharedPreferences(AppBlockerService.PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(AppBlockerService.KEY_ENABLED, false)) return

        AppBlockerService.applyBlackAppMode(this, prefs, pkg)

        val visibleTexts = if (AppBlockerService.isSettingsOrRolePackage(pkg)) {
            collectVisibleTexts()
        } else {
            null
        }

        val reason = AppBlockerService.evaluateWindowRule(
            context = this,
            prefs = prefs,
            fgPkg = pkg,
            fgClass = event.className?.toString(),
            visibleTexts = visibleTexts,
            todayGameMins = cachedGameMins,
        ) ?: return

        performGlobalAction(GLOBAL_ACTION_HOME)
        AppBlockerService.triggerBlockOverlay(
            context = this,
            prefs = prefs,
            fgPkg = pkg,
            blockReason = reason,
            cooldownMs = 700L,
        )
    }

    private fun collectVisibleTexts(): List<String> {
        val root = try {
            rootInActiveWindow
        } catch (_: Exception) {
            null
        } ?: return emptyList()

        val collected = ArrayList<String>(32)
        val queue = ArrayDeque<AccessibilityNodeInfo>()
        queue.add(root)
        var visited = 0
        try {
            while (queue.isNotEmpty() && visited < 80) {
                val node = queue.removeFirst()
                visited++
                try {
                    val txt = node.text?.toString()?.trim()
                    if (!txt.isNullOrEmpty() && txt.length <= 120) {
                        collected.add(txt)
                    }
                    val desc = node.contentDescription?.toString()?.trim()
                    if (!desc.isNullOrEmpty() && desc.length <= 120) {
                        collected.add(desc)
                    }
                    val count = node.childCount
                    for (i in 0 until count) {
                        val child = node.getChild(i)
                        if (child != null) {
                            queue.addLast(child)
                        }
                    }
                } finally {
                    @Suppress("DEPRECATION")
                    if (node !== root) node.recycle()
                }
            }
        } catch (_: Exception) {
        } finally {
            while (queue.isNotEmpty()) {
                try {
                    @Suppress("DEPRECATION")
                    queue.removeFirst().recycle()
                } catch (_: Exception) {
                }
            }
            try {
                @Suppress("DEPRECATION")
                root.recycle()
            } catch (_: Exception) {
            }
        }
        return collected
    }
}
