package app.tomevoice.tomevoice_spike

import android.app.Activity
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference

/**
 * Dart's calls waiting on another app's screen: Android's file dialog (books,
 * a picture or font, a backup to write or read, a folder), the camera app
 * taking a photo of a page, or the lock screen on older phones. Kept here,
 * for the life of the engine, not on MainActivity.
 *
 * Android may close MainActivity while that screen is open (short of memory,
 * or Developer options > Don't keep activities) and give the answer to a new
 * one. The engine stays (MainActivity.cleanUpFlutterEngine keeps it unless
 * the activity is finishing), so Dart is still waiting on the same call, and
 * the new activity answers it from here. When the engine goes, nothing is
 * waiting any more ([clear], from ReadingCore).
 *
 * Main thread only: the channel's calls and onActivityResult both come there.
 */
object PendingPicks {

    /**
     * One call waiting: its [reply], what the answer needs once it comes
     * ([manifest] and [chapters] for a backup, [staging] for a restore,
     * [photo] for the camera: the file it writes to), and the activity it
     * was asked from.
     */
    class Pick(
        val reply: MethodChannel.Result,
        from: Activity,
        val manifest: String = "",
        val chapters: Boolean = true,
        val staging: File? = null,
        val photo: File? = null,
    ) {
        private val from = WeakReference(from)

        /** When it was asked (elapsedRealtime), for [closeOlderThan]. */
        val at = SystemClock.elapsedRealtime()

        /** Asked from [a], the activity showing the app now. */
        fun askedFrom(a: Activity): Boolean = from.get() === a
    }

    private val waiting = HashMap<Int, Pick>()

    /** The call waiting on [request], if any (still waiting). */
    fun peek(request: Int): Pick? = waiting[request]

    fun put(request: Int, pick: Pick) {
        waiting[request] = pick
    }

    /** The call waiting on [request], taken: whoever takes it answers it, once. */
    fun take(request: Int): Pick? = waiting.remove(request)

    /** Some call is waiting: the engine stays for it (ReadingCore's retire). */
    fun any(): Boolean = waiting.isNotEmpty()

    /**
     * [a] is finishing for good, not being made anew: Android gives its
     * dialogs' answers to no one, so its calls are answered as closed.
     */
    fun closeFrom(a: Activity) {
        val gone = waiting.filterValues { it.askedFrom(a) }.keys
        for (request in gone) take(request)?.reply?.success(null)
    }

    /**
     * Calls waiting longer than [ms], answered as closed. With no activity
     * that long, none is coming back to answer them: the activity was
     * closed with its dialog open and the app then swiped from Recents.
     */
    fun closeOlderThan(ms: Long) {
        val now = SystemClock.elapsedRealtime()
        val old = waiting.filterValues { now - it.at > ms }.keys
        for (request in old) take(request)?.reply?.success(null)
    }

    /** The engine is gone, and with it Dart's calls: none is answered. */
    fun clear() {
        waiting.clear()
    }
}
