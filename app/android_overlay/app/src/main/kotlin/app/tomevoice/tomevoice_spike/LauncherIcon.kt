package app.tomevoice.tomevoice_spike

import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager

/**
 * The launcher icon in the theme's colours (Settings > Appearance > Icon
 * follows the theme).
 *
 * Each icon is a launcher activity-alias of MainActivity (prepare_android.py
 * writes one per theme icon, all off but IconClassic), and the one shown is
 * the one enabled. Dart says which it wants ([want]); the change is made once
 * the app is out of sight, never while the reader is in it.
 *
 * Turning off the entry that started the task closes the task, even with
 * DONT_KILL_APP (which keeps the process and the reading going, not the
 * window), and Android does it a moment later, as it tells the launcher. So
 * the change waits for the app to be out of sight ([outOfSight], from
 * MainActivity.onStop: Home, Recents, and a Back-only exit, which puts the
 * task behind and gives no leave hint), then a little longer
 * ([SETTLE_MS]); coming back first ([inSight], from onStart) puts it off
 * until the next time. It never happens under a picker or a dialog of the
 * app's own, nor with the screen off or locked: the reader would wake to
 * the home screen instead of the book.
 *
 * The new entry is enabled before the old one goes off, so there is never a
 * moment without an entry.
 */
object LauncherIcon {
    private const val CLASSIC = "IconClassic"

    /**
     * How long the app is out of sight before the icon changes. A quick look
     * at another app (a message, the notification's controls) and back
     * within it changes nothing; Android's own close of the old task comes
     * about a second after the change.
     */
    const val SETTLE_MS = 3000L

    /** The alias wanted, by its simple name; null when nothing is to change. */
    @Volatile private var wanted: String? = null

    private val main = Handler(Looper.getMainLooper())

    /** MainActivity windows started and not stopped (more than one only for a moment). */
    private var shown = 0

    /** Out of sight in a way the icon may change after: not under a picker, not the screen off. */
    private var away = false

    private var app: Context? = null

    private val later = Runnable {
        val context = app ?: return@Runnable
        if (shown == 0 && away && seen(context)) switchNow(context)
    }

    private fun base(): String = MainActivity::class.java.name.substringBeforeLast('.')

    /** [key] from lib/launcher_icon.dart (e.g. "paper_day"), or null for the classic icon. */
    fun want(key: String?) {
        wanted = if (key.isNullOrEmpty()) CLASSIC else "Icon_$key"
        // Asked for while out of sight (the phone's dark mode came on while
        // a book reads on): it changes after a moment, as on leaving.
        main.post { if (shown == 0 && away) settle() }
    }

    /** A MainActivity window shows (onStart): nothing changes while it does. */
    fun inSight() {
        shown++
        away = false
        main.removeCallbacks(later)
    }

    /**
     * A MainActivity window is out of sight (onStop). [mayChange]: not for a
     * moment (turned round) nor under a screen of the app's own or another
     * app's opened in its task (a picker, a share sheet, a permission
     * dialog), which comes back to it.
     */
    fun outOfSight(context: Context, mayChange: Boolean) {
        app = context.applicationContext
        shown = (shown - 1).coerceAtLeast(0)
        if (shown > 0) return
        away = mayChange && seen(context)
        if (away) settle() else main.removeCallbacks(later)
    }

    /** MainActivity finishing for good (onDestroy): the change now, unless a window still shows. */
    fun closing(context: Context) {
        main.removeCallbacks(later)
        if (shown == 0) switchNow(context.applicationContext)
    }

    private fun settle() {
        main.removeCallbacks(later)
        if (wanted != null) main.postDelayed(later, SETTLE_MS)
    }

    /**
     * The screen is on and unlocked. Off or locked, the app's window is what
     * the reader comes back to on waking, and the change would close it.
     */
    private fun seen(context: Context): Boolean = try {
        val power = context.getSystemService(PowerManager::class.java)
        val lock = context.getSystemService(KeyguardManager::class.java)
        (power?.isInteractive ?: true) && !(lock?.isKeyguardLocked ?: false)
    } catch (_: Exception) {
        true
    }

    /** The alias showing now: its key, or null for the classic one. */
    fun current(context: Context): String? {
        val name = enabledAliases(context).firstOrNull() ?: return null
        val simple = name.substringAfterLast('.')
        return if (simple.startsWith("Icon_")) simple.removePrefix("Icon_") else null
    }

    /** The change itself, at once: only when no window of the app's shows. */
    private fun switchNow(context: Context) {
        val w = wanted ?: return
        wanted = null
        try {
            val pm = context.packageManager
            val pkg = context.packageName
            val target = ComponentName(pkg, "${base()}.$w")
            // A theme with no icon of its own (an older build's key): leave it.
            try {
                pm.getActivityInfo(target, PackageManager.MATCH_DISABLED_COMPONENTS)
            } catch (_: PackageManager.NameNotFoundException) {
                return
            }
            val on = enabledAliases(context)
            if (on == listOf(target.className)) return
            pm.setComponentEnabledSetting(target, PackageManager.COMPONENT_ENABLED_STATE_ENABLED, PackageManager.DONT_KILL_APP)
            for (name in on) {
                if (name == target.className) continue
                pm.setComponentEnabledSetting(
                    ComponentName(pkg, name),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
        } catch (e: Exception) {
            // The icon stays as it was; nothing else depends on it.
            android.util.Log.w("TomeVoice", "launcher icon: ${e.message}")
        }
    }

    /** The launcher aliases on now, by class name. */
    private fun enabledAliases(context: Context): List<String> {
        val pm = context.packageManager
        val pkg = context.packageName
        @Suppress("DEPRECATION")
        val info = pm.getPackageInfo(pkg, PackageManager.GET_ACTIVITIES or PackageManager.MATCH_DISABLED_COMPONENTS)
        return info.activities.orEmpty()
            .filter { it.targetActivity != null && it.name.substringAfterLast('.').let { n -> n == CLASSIC || n.startsWith("Icon_") } }
            .filter {
                when (pm.getComponentEnabledSetting(ComponentName(pkg, it.name))) {
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                    PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> it.enabled
                    else -> false
                }
            }
            .map { it.name }
    }
}
