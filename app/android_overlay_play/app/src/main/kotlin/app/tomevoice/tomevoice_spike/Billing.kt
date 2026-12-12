package app.tomevoice.tomevoice_spike

import android.app.Activity
import android.os.Handler
import android.os.Looper
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Premium, bought once through Google Play: for the Play build only (copied
 * over the GitHub build's stand-in by tools/prepare_android.py when
 * TV_STORE=play). What it means for the app is lib/premium_store.dart's.
 *
 * Every purchase found paid for is acknowledged here: Google gives the money
 * back for one left three days without it. One still waiting to be paid
 * ("pending": cash at a shop, a slow UPI) is said to be so, and is neither
 * owned nor acknowledged until Play says it was paid.
 */
class Billing(private val activity: Activity, engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
    private val main = Handler(Looper.getMainLooper())

    /** The product last asked about: what a purchase that arrives is checked for. */
    private var wanted = ""

    private val client: BillingClient = BillingClient.newBuilder(activity.applicationContext)
        .setListener { result, purchases ->
            // The reader finished with Play's sheet, or a pending purchase was paid.
            val said = when (result.responseCode) {
                BillingResponseCode.OK -> stateOf(purchases.orEmpty())
                BillingResponseCode.ITEM_ALREADY_OWNED -> "owned"
                BillingResponseCode.USER_CANCELED -> "cancelled"
                else -> "failed"
            }
            tell("purchase", mapOf("state" to said, "code" to result.responseCode))
        }
        .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
        .enableAutoServiceReconnection()
        .build()

    /** What waits for Play to answer, and whether it is being connected to. */
    private val waiting = mutableListOf<(BillingResult?) -> Unit>()
    private var connecting = false

    init {
        current = this
        channel.setMethodCallHandler { call, result ->
            wanted = call.argument<String>("product") ?: wanted
            when (call.method) {
                "state" -> state { result.success(it) }
                "offer" -> product { details ->
                    val offer = details?.let(::offerOf)
                    result.success(offer?.let { mapOf("price" to it.formattedPrice) })
                }
                "buy" -> product { details -> result.success(buy(details)) }
                // Kept through updates, from GitHub's build to Play's too.
                "firstInstalled" ->
                    result.success(activity.packageManager.getPackageInfo(activity.packageName, 0).firstInstallTime)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * [then] once Play Billing is connected; null for "ready", else why not.
     * On the main thread, always.
     */
    private fun ready(then: (BillingResult?) -> Unit) {
        if (client.isReady) return then(null)
        waiting += then
        if (connecting) return
        connecting = true
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                main.post { answer(result) }
            }

            // The library connects again by itself; nobody is left waiting.
            override fun onBillingServiceDisconnected() {
                main.post { if (waiting.isNotEmpty()) answer(null, lost = true) }
            }
        })
    }

    private fun answer(result: BillingResult?, lost: Boolean = false) {
        connecting = false
        val all = waiting.toList()
        waiting.clear()
        val bad = if (!lost && result?.responseCode == BillingResponseCode.OK) null
        else result ?: BillingResult.newBuilder().setResponseCode(BillingResponseCode.SERVICE_DISCONNECTED).build()
        all.forEach { it(bad) }
    }

    /** "owned", "pending" or "none"; null when Play cannot say (offline, no Play Store). */
    private fun state(then: (String?) -> Unit) = ready { bad ->
        if (bad != null) return@ready then(null)
        val params = QueryPurchasesParams.newBuilder().setProductType(ProductType.INAPP).build()
        client.queryPurchasesAsync(params) { result, purchases ->
            main.post {
                then(if (result.responseCode == BillingResponseCode.OK) stateOf(purchases) else null)
            }
        }
    }

    private fun stateOf(purchases: List<Purchase>): String {
        val mine = purchases.filter { p -> p.productsList.any { it.productId == wanted } }
        val paid = mine.filter { it.purchaseState == Purchase.PurchaseState.PURCHASED }
        paid.filterNot { it.isAcknowledged }.forEach(::acknowledge)
        return when {
            paid.isNotEmpty() -> "owned"
            mine.any { it.purchaseState == Purchase.PurchaseState.PENDING } -> "pending"
            else -> "none"
        }
    }

    /** Tried again at the next start if it fails: every "state" comes through here. */
    private fun acknowledge(purchase: Purchase) {
        val params = AcknowledgePurchaseParams.newBuilder().setPurchaseToken(purchase.purchaseToken).build()
        client.acknowledgePurchase(params) { }
    }

    private fun product(then: (ProductDetails?) -> Unit) = ready { bad ->
        if (bad != null || wanted.isEmpty()) return@ready then(null)
        val product = QueryProductDetailsParams.Product.newBuilder()
            .setProductId(wanted)
            .setProductType(ProductType.INAPP)
            .build()
        val params = QueryProductDetailsParams.newBuilder().setProductList(listOf(product)).build()
        client.queryProductDetailsAsync(params) { result, found ->
            main.post {
                then(if (result.responseCode == BillingResponseCode.OK) found.productDetailsList.firstOrNull() else null)
            }
        }
    }

    private fun offerOf(details: ProductDetails) = details.oneTimePurchaseOfferDetailsList?.firstOrNull()

    /** Play's own sheet, over the app; whether it opened. */
    private fun buy(details: ProductDetails?): Boolean {
        if (details == null || activity.isFinishing) return false
        val item = BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(details)
        offerOf(details)?.offerToken?.let(item::setOfferToken)
        val params = BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(item.build())).build()
        return client.launchBillingFlow(activity, params).responseCode == BillingResponseCode.OK
    }

    private fun tell(method: String, what: Map<String, Any?>) {
        main.post { if (current === this) channel.invokeMethod(method, what) }
    }

    /**
     * The activity is going: Play is let go, and the channel only if no newer
     * activity has taken it (see PlayUpdates.close).
     */
    fun close() {
        client.endConnection()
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
