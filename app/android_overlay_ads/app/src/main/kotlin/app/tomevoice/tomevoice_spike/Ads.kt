package app.tomevoice.tomevoice_spike

import android.app.Activity
import android.content.Context
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.google.ads.mediation.admob.AdMobAdapter
import com.google.android.gms.ads.AdError
import com.google.android.gms.ads.AdListener
import com.google.android.gms.ads.AdLoader
import com.google.android.gms.ads.AdRequest
import com.google.android.gms.ads.AdSize
import com.google.android.gms.ads.AdView
import com.google.android.gms.ads.FullScreenContentCallback
import com.google.android.gms.ads.LoadAdError
import com.google.android.gms.ads.MobileAds
import com.google.android.gms.ads.VideoOptions
import com.google.android.gms.ads.appopen.AppOpenAd
import com.google.android.gms.ads.interstitial.InterstitialAd
import com.google.android.gms.ads.interstitial.InterstitialAdLoadCallback
import com.google.android.gms.ads.nativead.MediaView
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdOptions
import com.google.android.gms.ads.nativead.NativeAdView
import com.google.android.gms.ads.rewarded.RewardedAd
import com.google.android.gms.ads.rewarded.RewardedAdLoadCallback
import com.google.android.gms.ads.rewardedinterstitial.RewardedInterstitialAd
import com.google.android.gms.ads.rewardedinterstitial.RewardedInterstitialAdLoadCallback
import com.google.android.ump.ConsentDebugSettings
import com.google.android.ump.ConsentInformation
import com.google.android.ump.ConsentRequestParameters
import com.google.android.ump.UserMessagingPlatform
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * Ads, in the Play build only: Google Mobile Ads and Google's consent
 * library (the User Messaging Platform). tools/prepare_android.py copies
 * this file over the GitHub build's stand-in, and adds the two libraries
 * and the AdMob app id, only for a Play build that has an app id (the Play
 * test app, with Google's test id; the Play app once its real id is set).
 *
 * Native code rather than the google_mobile_ads Flutter plugin: a plugin is
 * a pubspec dependency, which would have put the SDK (and the advertising
 * id permission) in the GitHub build too, or needed a second pubspec and
 * lockfile for Play. Here the GitHub build simply never has this file.
 *
 * Dart (lib/ads) asks over "tomevoice/ads": consent, start, load and show
 * the full-screen formats (interstitial, rewarded, rewarded interstitial,
 * app open); and draws banners and native ads as platform views
 * ("tomevoice/ad_banner", "tomevoice/ad_native"). What each ad does comes
 * back as "event" calls. Dart decides when an ad may show (caps, Premium,
 * reading aloud paused first); this side only does what it is asked.
 */
class Ads(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
    private val consent: ConsentInformation = UserMessagingPlatform.getConsentInformation(activity)

    private var interstitial: InterstitialAd? = null
    private var rewarded: RewardedAd? = null
    private var rewardedInterstitial: RewardedInterstitialAd? = null
    private var appOpen: AppOpenAd? = null

    init {
        current = this
        channel.setMethodCallHandler { call, result -> handle(call, result) }
        // The engine outlives this activity (ReadingCore): its views are
        // registered once, and each finds the activity of the moment.
        val registry = engine.platformViewsController.registry
        registry.registerViewFactory(BANNER_VIEW, object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
            override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
                BannerView(current?.activity ?: context, viewId, args as? Map<*, *> ?: emptyMap<Any, Any>())
        })
        registry.registerViewFactory(NATIVE_VIEW, object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
            override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
                NativeView(current?.activity ?: context, viewId, args as? Map<*, *> ?: emptyMap<Any, Any>())
        })
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(true)
            "consent" -> askConsent(
                debugEea = call.argument<Boolean>("debugEea") == true,
                test = call.argument<Boolean>("test") == true,
                result = result,
            )
            "consentState" -> result.success(consentState())
            "privacyOptions" -> UserMessagingPlatform.showPrivacyOptionsForm(activity) { error ->
                result.success(consentState(error?.let { "${it.errorCode}: ${it.message}" }))
            }
            "resetConsent" -> {
                consent.reset()
                result.success(null)
            }
            "initialize" -> {
                if (call.argument<Boolean>("test") == true) {
                    MobileAds.setRequestConfiguration(
                        MobileAds.getRequestConfiguration().toBuilder()
                            .setTestDeviceIds(listOf(testDeviceId(activity)))
                            .build()
                    )
                }
                // Google asks for it off the main thread: it reads its
                // adapters' state.
                Executors.newSingleThreadExecutor().execute {
                    MobileAds.initialize(activity) { activity.runOnUiThread { result.success(null) } }
                }
            }
            "load" -> load(call.argument<String>("format").orEmpty(), call.argument<String>("unit").orEmpty(), result)
            "show" -> result.success(show(call.argument<String>("format").orEmpty()))
            "bannerHeight" -> {
                val width = call.argument<Int>("width") ?: 320
                result.success(AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(activity, width).height)
            }
            "inspector" -> MobileAds.openAdInspector(activity) { error -> result.success(error?.message) }
            else -> result.notImplemented()
        }
    }

    // ---------------------------------------------------------- consent

    private fun askConsent(debugEea: Boolean, test: Boolean, result: MethodChannel.Result) {
        val params = ConsentRequestParameters.Builder()
        // The lab only: as though the phone were in the EEA, where the form
        // is asked for. Needs this phone named a test device.
        if (test && debugEea) {
            params.setConsentDebugSettings(
                ConsentDebugSettings.Builder(activity)
                    .setDebugGeography(ConsentDebugSettings.DebugGeography.DEBUG_GEOGRAPHY_EEA)
                    .addTestDeviceHashedId(testDeviceId(activity))
                    .build()
            )
        }
        consent.requestConsentInfoUpdate(
            activity,
            params.build(),
            {
                UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity) { error ->
                    result.success(consentState(error?.let { "${it.errorCode}: ${it.message}" }))
                }
            },
            { error -> result.success(consentState("${error.errorCode}: ${error.message}")) },
        )
    }

    private fun consentState(error: String? = null): Map<String, Any?> = mapOf(
        "canRequestAds" to consent.canRequestAds(),
        "privacyOptionsRequired" to
            (consent.privacyOptionsRequirementStatus == ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED),
        "status" to when (consent.consentStatus) {
            ConsentInformation.ConsentStatus.REQUIRED -> "required"
            ConsentInformation.ConsentStatus.NOT_REQUIRED -> "notRequired"
            ConsentInformation.ConsentStatus.OBTAINED -> "obtained"
            else -> "unknown"
        },
        "error" to error,
    )

    // ------------------------------------------------- full-screen ads

    private fun load(format: String, unit: String, result: MethodChannel.Result) {
        if (unit.isEmpty()) {
            result.success(mapOf("ok" to false, "error" to "No ad unit id"))
            return
        }
        val request = AdRequest.Builder().build()
        fun ok() = result.success(mapOf("ok" to true))
        fun failed(e: LoadAdError) = result.success(mapOf("ok" to false, "error" to describe(e)))
        when (format) {
            "interstitial" -> InterstitialAd.load(activity, unit, request, object : InterstitialAdLoadCallback() {
                override fun onAdLoaded(ad: InterstitialAd) {
                    interstitial = ad
                    ok()
                }

                override fun onAdFailedToLoad(e: LoadAdError) {
                    interstitial = null
                    failed(e)
                }
            })
            "rewarded" -> RewardedAd.load(activity, unit, request, object : RewardedAdLoadCallback() {
                override fun onAdLoaded(ad: RewardedAd) {
                    rewarded = ad
                    ok()
                }

                override fun onAdFailedToLoad(e: LoadAdError) {
                    rewarded = null
                    failed(e)
                }
            })
            "rewardedInterstitial" -> RewardedInterstitialAd.load(
                activity, unit, request,
                object : RewardedInterstitialAdLoadCallback() {
                    override fun onAdLoaded(ad: RewardedInterstitialAd) {
                        rewardedInterstitial = ad
                        ok()
                    }

                    override fun onAdFailedToLoad(e: LoadAdError) {
                        rewardedInterstitial = null
                        failed(e)
                    }
                },
            )
            "appOpen" -> AppOpenAd.load(activity, unit, request, object : AppOpenAd.AppOpenAdLoadCallback() {
                override fun onAdLoaded(ad: AppOpenAd) {
                    appOpen = ad
                    ok()
                }

                override fun onAdFailedToLoad(e: LoadAdError) {
                    appOpen = null
                    failed(e)
                }
            })
            else -> result.success(mapOf("ok" to false, "error" to "Not a full-screen format: $format"))
        }
    }

    /** Show the loaded [format]: false when none is loaded. Each ad shows once. */
    private fun show(format: String): Boolean {
        val callback = object : FullScreenContentCallback() {
            override fun onAdShowedFullScreenContent() = event(format, "showed")
            override fun onAdDismissedFullScreenContent() = event(format, "dismissed")
            override fun onAdFailedToShowFullScreenContent(e: AdError) =
                event(format, "failedToShow", "${e.code}: ${e.message}")
            override fun onAdImpression() = event(format, "impression")
            override fun onAdClicked() = event(format, "clicked")
        }
        val reward = com.google.android.gms.ads.OnUserEarnedRewardListener { r ->
            event(format, "reward", extra = mapOf("amount" to r.amount, "type" to r.type))
        }
        when (format) {
            "interstitial" -> {
                val ad = interstitial ?: return false
                interstitial = null
                ad.fullScreenContentCallback = callback
                ad.show(activity)
            }
            "rewarded" -> {
                val ad = rewarded ?: return false
                rewarded = null
                ad.fullScreenContentCallback = callback
                ad.show(activity, reward)
            }
            "rewardedInterstitial" -> {
                val ad = rewardedInterstitial ?: return false
                rewardedInterstitial = null
                ad.fullScreenContentCallback = callback
                ad.show(activity, reward)
            }
            "appOpen" -> {
                val ad = appOpen ?: return false
                appOpen = null
                ad.fullScreenContentCallback = callback
                ad.show(activity)
            }
            else -> return false
        }
        return true
    }

    private fun event(format: String, kind: String, message: String? = null, viewId: Int? = null, extra: Map<String, Any?> = emptyMap()) {
        val args = mutableMapOf<String, Any?>("format" to format, "kind" to kind, "message" to message, "viewId" to viewId)
        args.putAll(extra)
        channel.invokeMethod("event", args)
    }

    /**
     * The activity is going. Its channel is let go only if no newer activity
     * has taken it: Android makes the new one (configureFlutterEngine, a new
     * Ads that answers on the same channel) before the old one's onDestroy,
     * and clearing then left every call unanswered (consent, loading, a
     * banner's height) until the app was closed.
     */
    fun close() {
        if (current !== this) return
        channel.setMethodCallHandler(null)
        current = null
    }

    // ---------------------------------------------------- inline views

    /** An anchored adaptive banner, or the collapsible kind. */
    private class BannerView(context: Context, private val viewId: Int, args: Map<*, *>) : PlatformView {
        private val format = args["format"] as? String ?: "banner"
        private val ad = AdView(context)

        init {
            ad.adUnitId = args["unit"] as? String ?: ""
            val width = (args["width"] as? Number)?.toInt() ?: 320
            ad.setAdSize(AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(context, width))
            ad.adListener = object : AdListener() {
                override fun onAdLoaded() = send(format, "loaded", null, viewId)
                override fun onAdFailedToLoad(e: LoadAdError) = send(format, "failedToLoad", describe(e), viewId)
                override fun onAdImpression() = send(format, "impression", null, viewId)
                override fun onAdClicked() = send(format, "clicked", null, viewId)
                override fun onAdOpened() = send(format, "opened", null, viewId)
                override fun onAdClosed() = send(format, "closed", null, viewId)
            }
            val request = AdRequest.Builder()
            // Collapsible: opens large over the screen, folds to the strip.
            (args["collapsible"] as? String)?.let { placement ->
                request.addNetworkExtrasBundle(AdMobAdapter::class.java, Bundle().apply { putString("collapsible", placement) })
            }
            ad.loadAd(request.build())
        }

        override fun getView(): View = ad

        override fun dispose() = ad.destroy()
    }

    /**
     * A native ad drawn in the app's colours (sent from Dart: the theme's
     * card, ink, faint ink, accent), rounded, marked "Ad", as Google's
     * NativeAdView, which counts its impressions and clicks. "card" has the
     * ad's picture or video; "row" is as tall as a book's row.
     */
    private class NativeView(private val context: Context, private val viewId: Int, args: Map<*, *>) : PlatformView {
        private val root = FrameLayout(context)
        private val row = args["style"] == "row"
        private val card = colour(args["card"], 0xFFF5F0E6.toInt())
        private val ink = colour(args["ink"], 0xFF222222.toInt())
        private val faint = colour(args["faint"], 0xFF777777.toInt())
        private val accent = colour(args["accent"], 0xFF3B6E5A.toInt())
        private val onAccent = colour(args["onAccent"], 0xFFFFFFFF.toInt())
        private val outline = colour(args["outline"], 0x22000000)
        private val radius = (args["radius"] as? Number)?.toFloat() ?: dp(24f)
        private var ad: NativeAd? = null
        private var disposed = false

        init {
            root.background = GradientDrawable().apply {
                setColor(card)
                cornerRadius = radius
                setStroke(dp(1f).toInt().coerceAtLeast(1), outline)
            }
            AdLoader.Builder(context, args["unit"] as? String ?: "")
                .forNativeAd { native ->
                    if (disposed) {
                        native.destroy()
                        return@forNativeAd
                    }
                    ad?.destroy()
                    ad = native
                    root.removeAllViews()
                    root.addView(build(native))
                    send("native", "loaded", null, viewId)
                }
                .withAdListener(object : AdListener() {
                    override fun onAdFailedToLoad(e: LoadAdError) {
                        send("native", "failedToLoad", describe(e), viewId)
                        if (disposed) return
                        root.removeAllViews()
                        root.addView(text("No ad: ${describe(e)}", 13f, faint).apply {
                            gravity = Gravity.CENTER
                            setPadding(dp(16f).toInt(), 0, dp(16f).toInt(), 0)
                        }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
                    }

                    override fun onAdImpression() = send("native", "impression", null, viewId)
                    override fun onAdClicked() = send("native", "clicked", null, viewId)
                })
                .withNativeAdOptions(
                    NativeAdOptions.Builder()
                        // Never a sound of its own: a book may be read aloud.
                        .setVideoOptions(VideoOptions.Builder().setStartMuted(true).build())
                        .setAdChoicesPlacement(NativeAdOptions.ADCHOICES_TOP_RIGHT)
                        .setMediaAspectRatio(NativeAdOptions.NATIVE_MEDIA_ASPECT_RATIO_LANDSCAPE)
                        .build()
                )
                .build()
                .loadAd(AdRequest.Builder().build())
        }

        private fun dp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, context.resources.displayMetrics)

        private fun text(s: String?, sp: Float, color: Int, bold: Boolean = false, lines: Int = 1) = TextView(context).apply {
            text = s
            setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
            setTextColor(color)
            if (bold) typeface = Typeface.DEFAULT_BOLD
            maxLines = lines
            ellipsize = TextUtils.TruncateAt.END
        }

        /** The "Ad" mark: the accent's pill, as the app marks its own badges. */
        private fun badge() = text("Ad", 11f, onAccent, bold = true).apply {
            background = GradientDrawable().apply {
                setColor(accent)
                cornerRadius = dp(6f)
            }
            val h = dp(6f).toInt()
            val v = dp(2f).toInt()
            setPadding(h, v, h, v)
        }

        private fun button(s: String?) = Button(context).apply {
            text = s
            isAllCaps = false
            setTextColor(onAccent)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            backgroundTintList = null
            background = GradientDrawable().apply {
                setColor(accent)
                cornerRadius = dp(20f)
            }
            stateListAnimator = null
            minHeight = 0
            minimumHeight = 0
            val h = dp(16f).toInt()
            setPadding(h, 0, h, 0)
        }

        private fun build(native: NativeAd): View {
            val view = NativeAdView(context)
            val pad = dp(16f).toInt()
            val icon = ImageView(context).apply {
                scaleType = ImageView.ScaleType.CENTER_CROP
                clipToOutline = true
                background = GradientDrawable().apply {
                    setColor(outline)
                    cornerRadius = dp(10f)
                }
                native.icon?.drawable?.let { setImageDrawable(it) } ?: run { visibility = View.GONE }
            }
            val headline = text(native.headline, 15f, ink, bold = true)
            val advertiser = text(native.advertiser, 12f, faint).apply {
                if (native.advertiser == null) visibility = View.GONE
            }
            val body = text(native.body, 13f, faint, lines = if (row) 1 else 2).apply {
                if (native.body == null) visibility = View.GONE
            }
            val cta = button(native.callToAction).apply {
                if (native.callToAction == null) visibility = View.INVISIBLE
            }
            val badgeRow = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(badge())
                addView(advertiser, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginStart = dp(8f).toInt()
                })
            }
            val words = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                addView(headline)
                addView(badgeRow, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(4f).toInt()
                })
                if (row) addView(body, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(4f).toInt()
                })
            }
            val top = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                val size = dp(if (row) 64f else 44f).toInt()
                addView(icon, LinearLayout.LayoutParams(size, size).apply { marginEnd = dp(12f).toInt() })
                addView(words, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                    // Clear of Google's AdChoices mark in the top corner.
                    marginEnd = dp(if (row) 8f else 20f).toInt()
                })
                if (row) addView(cta, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(40f).toInt()))
            }
            val column = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(pad, pad, pad, pad)
                addView(top, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            }
            view.headlineView = headline
            view.advertiserView = advertiser
            view.bodyView = body
            view.iconView = icon
            view.callToActionView = cta
            if (!row) {
                column.addView(body, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                    topMargin = dp(10f).toInt()
                })
                val media = MediaView(context).apply {
                    clipToOutline = true
                    background = GradientDrawable().apply {
                        setColor(outline)
                        cornerRadius = dp(16f)
                    }
                    setImageScaleType(ImageView.ScaleType.CENTER_CROP)
                }
                column.addView(media, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f).apply {
                    topMargin = dp(10f).toInt()
                })
                column.addView(cta, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(44f).toInt()).apply {
                    topMargin = dp(10f).toInt()
                })
                view.mediaView = media
                native.mediaContent?.let { media.setMediaContent(it) }
            }
            view.addView(column, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            view.setNativeAd(native)
            return view
        }

        override fun getView(): View = root

        override fun dispose() {
            disposed = true
            ad?.destroy()
            ad = null
        }

        private companion object {
            fun colour(v: Any?, fallback: Int) = (v as? Number)?.toInt() ?: fallback
        }
    }

    companion object {
        const val CHANNEL = "tomevoice/ads"
        const val BANNER_VIEW = "tomevoice/ad_banner"
        const val NATIVE_VIEW = "tomevoice/ad_native"

        /** The Ads of the activity of the moment, for the views' events. */
        private var current: Ads? = null

        private fun send(format: String, kind: String, message: String?, viewId: Int) {
            current?.event(format, kind, message, viewId)
        }

        /** A load's failure, in words: the code Google gives, and what it means. */
        fun describe(e: LoadAdError): String {
            val meaning = when (e.code) {
                AdRequest.ERROR_CODE_INTERNAL_ERROR -> "Google's side failed"
                AdRequest.ERROR_CODE_INVALID_REQUEST -> "the request was wrong (the ad unit id?)"
                AdRequest.ERROR_CODE_NETWORK_ERROR -> "no internet"
                AdRequest.ERROR_CODE_NO_FILL -> "no ad to show right now"
                AdRequest.ERROR_CODE_APP_ID_MISSING -> "the app id is missing"
                else -> e.message
            }
            return "${e.code}: $meaning"
        }

        /** This phone's id as Google's test-device lists take it (an MD5 of its Android id). */
        fun testDeviceId(context: Context): String {
            val id = Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID) ?: return ""
            return MessageDigest.getInstance("MD5").digest(id.toByteArray()).joinToString("") { "%02X".format(it) }
        }
    }
}
