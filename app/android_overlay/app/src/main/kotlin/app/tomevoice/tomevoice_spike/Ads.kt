package app.tomevoice.tomevoice_spike

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The stand-in for ads: the GitHub build has no ads, no ads SDK and no
 * advertising id, and answers every call with "nothing here".
 *
 * The real one (app/android_overlay_ads, Google Mobile Ads and its consent
 * library) is copied over this file by tools/prepare_android.py only for a
 * Play build with an AdMob app id: the Play test app, or the Play app once
 * its real ids are set. See lib/ads/ad_units.dart for why it is done in
 * native code rather than with a Flutter plugin.
 */
class Ads(activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)

    init {
        current = this
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(false)
                else -> result.success(null)
            }
        }
    }

    /** As the real one: the channel is let go only if no newer activity has it. */
    fun close() {
        if (current !== this) return
        channel.setMethodCallHandler(null)
        current = null
    }

    companion object {
        const val CHANNEL = "tomevoice/ads"

        /** The Ads of the newest activity. */
        private var current: Ads? = null
    }
}
