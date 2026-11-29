package app.tomevoice.tomevoice_spike

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import android.view.Display
import kotlin.math.abs

/**
 * How often the screen refreshes while TomeVoice is in front. By default
 * Android chooses: on a 120 Hz phone, 120 while something moves and less at
 * rest. Steady asks for the phone's 60 Hz mode at the same resolution and
 * keeps it, so each frame has twice the time (16.7 ms), and an animation that
 * would miss some 120 Hz beats runs at an even 60 instead.
 *
 * The reader's setting (Settings > Appearance > Steady 60 Hz) is kept here
 * as well as in the app's settings, so each new window is put at 60 Hz in
 * onCreate, before its first frame, without waiting for Dart. The app sends
 * its own setting at each start too (after a restore the two may differ).
 *
 * A launch of the test app (app.tomevoice.test) can ask for it whatever the
 * setting says, to measure it on a phone; TomeVoice itself never reads the
 * extra:
 *
 *   adb shell am start -n app.tomevoice.test/app.tomevoice.tomevoice_spike.MainActivity --es tv_rate 60
 *
 * Display modes are API 23, below the app's minSdk (26), so this works on
 * every phone the app runs on. A screen with no 60 Hz mode is left alone.
 */
object DisplayRate {
    private const val PREFS = "display_rate"
    private const val KEY_STEADY = "steady60"

    /** Asked for by the test app's launch: on whatever the setting says. */
    private var fromLaunch = false

    /** At an activity's start: the kept setting (or the test launch's ask). */
    fun atStart(activity: Activity, intent: Intent?) {
        if (activity.packageName.endsWith(".test") && intent?.getStringExtra("tv_rate") == "60") fromLaunch = true
        // Off needs nothing: a window starts with Android's own choice.
        if (fromLaunch || kept(activity)) steady(activity, true)
    }

    /** The reader's setting: kept for the next start, and put on now. */
    fun want(activity: Activity, on: Boolean) {
        if (kept(activity) == on) return
        activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_STEADY, on).apply()
        steady(activity, on || fromLaunch)
    }

    /**
     * Whether the setting means anything here: the screen can go faster
     * than 60 Hz and also has a 60 Hz mode at the resolution in use.
     */
    fun fastScreen(activity: Activity): Boolean {
        val display = displayOf(activity) ?: return false
        val now = display.mode ?: return false
        val same = display.supportedModes.filter {
            it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight
        }
        return same.any { it.refreshRate > 61f } && same.any { abs(it.refreshRate - 60f) < 1f }
    }

    private fun kept(context: Context): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_STEADY, false)

    private fun displayOf(activity: Activity): Display? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            activity.display
        } else {
            @Suppress("DEPRECATION")
            activity.windowManager.defaultDisplay
        }
    } catch (e: Exception) {
        null
    }

    /** The 60 Hz mode when [on], else Android's own choice again. */
    private fun steady(activity: Activity, on: Boolean) {
        val display = displayOf(activity)
        val now = display?.mode
        val mode = if (!on || display == null || now == null) {
            null
        } else {
            display.supportedModes.firstOrNull {
                it.physicalWidth == now.physicalWidth && it.physicalHeight == now.physicalHeight &&
                    abs(it.refreshRate - 60f) < 1f
            }
        }
        val window = activity.window
        val attrs = window.attributes
        attrs.preferredDisplayModeId = mode?.modeId ?: 0
        window.attributes = attrs
        Log.i("TomeVoice", "display rate: " + (mode?.let { "steady ${it.refreshRate} Hz (mode ${it.modeId})" } ?: "Android's choice"))
    }
}
