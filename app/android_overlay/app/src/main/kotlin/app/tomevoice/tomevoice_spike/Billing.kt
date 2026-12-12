package app.tomevoice.tomevoice_spike

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The stand-in for Google Play Billing: the GitHub build sells nothing and
 * locks nothing, has no billing library and no BILLING permission, and
 * answers every call with "nothing here".
 *
 * The real one (app/android_overlay_play) is copied over this file by
 * tools/prepare_android.py when TV_STORE=play. See lib/premium_store.dart.
 */
class Billing(activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)

    init {
        current = this
        channel.setMethodCallHandler { _, result -> result.success(null) }
    }

    /** As the real one: the channel is let go only if no newer activity has it. */
    fun close() {
        if (current !== this) return
        channel.setMethodCallHandler(null)
        current = null
    }

    companion object {
        const val CHANNEL = "tomevoice/billing"

        /** The Billing of the newest activity. */
        private var current: Billing? = null
    }
}
