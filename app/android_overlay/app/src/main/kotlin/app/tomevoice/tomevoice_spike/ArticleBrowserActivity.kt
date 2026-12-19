package app.tomevoice.tomevoice_spike

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.graphics.Bitmap
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import org.json.JSONTokener
import java.io.File

/**
 * A browser solely for articles. Its own process and data directory keep
 * reader logins away from the source plugins' temporary cookie jars.
 */
class ArticleBrowserActivity : Activity() {
    companion object {
        private var profileReady = false
        private const val MAX_RESULT = 2 * 1024 * 1024
        private const val MAX_RECOVERIES = 2
    }

    private lateinit var root: LinearLayout
    private lateinit var holder: LinearLayout
    private lateinit var address: EditText
    private lateinit var status: TextView
    private lateinit var extract: Button
    private var web: WebView? = null
    private var current = ""
    private var recoveries = 0
    private var loadFailed = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < 28) {
            setResult(RESULT_CANCELED)
            finish()
            return
        }
        try {
            if (!profileReady) {
                WebView.setDataDirectorySuffix("articles")
                profileReady = true
            }
        } catch (_: Exception) {
            finish()
            return
        }
        if (intent.getBooleanExtra("clear", false)) {
            clearProfile()
            return
        }
        current = savedInstanceState?.getString("url") ?: intent.getStringExtra("url").orEmpty()
        if (!isPage(current)) {
            finish()
            return
        }
        root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val controls = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        controls.addView(button("Close") { finish() })
        address = EditText(this).apply {
            isSingleLine = true
            setText(current)
            contentDescription = "Article address"
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_URI
            imeOptions = EditorInfo.IME_ACTION_GO
            setOnEditorActionListener { _, action, _ ->
                if (action == EditorInfo.IME_ACTION_GO) {
                    navigate(text.toString())
                    true
                } else false
            }
        }
        controls.addView(address, LinearLayout.LayoutParams(0, -2, 1f))
        controls.addView(button("Reload") {
            recoveries = 0
            if (web == null) createWeb(current) else web?.reload()
        })
        root.addView(controls)
        status = TextView(this).apply {
            setPadding(16, 8, 16, 8)
            text = "Open the article and sign in if the site asks. Then extract it."
        }
        root.addView(status)
        holder = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        root.addView(holder, LinearLayout.LayoutParams(-1, 0, 1f))
        extract = button("Extract article") { extractPage() }
        root.addView(extract, LinearLayout.LayoutParams(-1, -2))
        root.setOnApplyWindowInsetsListener { v, insets ->
            if (Build.VERSION.SDK_INT >= 30) {
                val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            } else {
                @Suppress("DEPRECATION")
                v.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            }
            insets
        }
        setContentView(root)
        root.requestApplyInsets()
        createWeb(current)
    }

    private fun button(label: String, action: () -> Unit) = Button(this).apply {
        text = label
        setOnClickListener { action() }
    }

    private fun isPage(url: String): Boolean {
        val uri = Uri.parse(url)
        return (uri.scheme == "https" || uri.scheme == "http") && !uri.host.isNullOrEmpty()
    }

    private fun navigate(raw: String) {
        val url = raw.trim().let { if (it.contains("://")) it else "https://$it" }
        if (!isPage(url)) {
            status.text = "Enter a web address."
            return
        }
        val keyboard = getSystemService(INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager
        keyboard.hideSoftInputFromWindow(address.windowToken, 0)
        current = url
        recoveries = 0
        if (web == null) createWeb(url) else web?.loadUrl(url)
    }

    private fun createWeb(url: String) {
        if (isFinishing || isDestroyed) return
        val page = try {
            WebView(this)
        } catch (_: Exception) {
            status.text = "The browser is unavailable. Try Reload."
            extract.isEnabled = false
            return
        }
        web = page
        page.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            userAgentString = userAgentString.replace("; wv", "").replace("Version/4.0 ", "")
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(page, true)
        page.webChromeClient = WebChromeClient()
        page.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                !isPage(request.url.toString())

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                if (web !== view) return
                loadFailed = false
                extract.isEnabled = false
                status.text = "Loading the page…"
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (web !== view || loadFailed) return
                current = url
                address.setText(url)
                extract.isEnabled = true
                status.text = "Ready to extract. Sign in or dismiss site banners if needed."
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame && web === view) {
                    loadFailed = true
                    extract.isEnabled = false
                    status.text = "The page could not load. Check the connection or use Reload."
                }
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (web !== view) return true
                holder.removeView(view)
                view.destroy()
                web = null
                extract.isEnabled = false
                if (recoveries++ < MAX_RECOVERIES) {
                    status.text = "The browser stopped. Reopening the article…"
                    holder.post { createWeb(current) }
                } else {
                    status.text = "The browser stopped again. Use Reload to try again, or Close."
                }
                return true
            }
        }
        holder.addView(page, LinearLayout.LayoutParams(-1, -1))
        extract.isEnabled = false
        page.loadUrl(url, mapOf("Accept-Language" to "el,en;q=0.9"))
    }

    private fun extractPage() {
        val page = web ?: return
        extract.isEnabled = false
        status.text = "Finding the article…"
        val readability = assets.open("readability/Readability.js").bufferedReader().use { it.readText() }
        // Run against a clone. Keep the actual page intact so the reader can
        // continue a login or dismiss a banner. Never expose a cookie bridge.
        val script = """
            (function() {
              $readability
              const clone = document.cloneNode(true);
              const images = document.querySelectorAll('img');
              clone.querySelectorAll('img').forEach((img, i) => {
                const live = images[i];
                const src = img.getAttribute('data-src') || img.getAttribute('data-original') ||
                  img.getAttribute('data-lazy-src') || (live && live.currentSrc);
                if (src) img.setAttribute('src', src);
              });
              let article = null;
              try { article = new Readability(clone, {maxElemsToParse: 60000}).parse(); } catch (_) {}
              const out = document.implementation.createHTMLDocument(document.title);
              out.documentElement.lang = document.documentElement.lang || '';
              if (document.head) out.head.innerHTML = document.head.innerHTML;
              if (article && article.content) {
                out.body.innerHTML = '<article>' + article.content + '</article>';
              } else {
                const body = out.createElement('article');
                (document.body ? document.body.innerText : '').split(/\n+/).forEach(line => {
                  if (!line.trim()) return;
                  const p = out.createElement('p');
                  p.textContent = line;
                  body.appendChild(p);
                });
                out.body.appendChild(body);
              }
              return JSON.stringify({url: location.href, html: out.documentElement.outerHTML});
            })()
        """.trimIndent()
        page.evaluateJavascript(script) { result ->
            if (web !== page || isFinishing || isDestroyed) return@evaluateJavascript
            try {
                val json = JSONTokener(result).nextValue() as? String
                    ?: throw IllegalStateException("No article received")
                if (json.toByteArray(Charsets.UTF_8).size > MAX_RESULT) throw IllegalStateException("Article too large")
                val file = File.createTempFile("article-", ".json", cacheDir)
                file.writeText(json)
                CookieManager.getInstance().flush()
                setResult(RESULT_OK, Intent().putExtra("file", file.absolutePath))
                finish()
            } catch (_: Exception) {
                status.text = "Could not extract this page. Try again after it has loaded."
                extract.isEnabled = true
            }
        }
    }

    private fun clearProfile() {
        val cookies = CookieManager.getInstance()
        cookies.removeAllCookies {
            cookies.flush()
            WebStorage.getInstance().deleteAllData()
            val page = WebView(this)
            page.clearCache(true)
            page.destroy()
            setResult(RESULT_OK, Intent().putExtra("cleared", true))
            finish()
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("url", current)
        super.onSaveInstanceState(outState)
    }

    override fun onPause() {
        if (profileReady) CookieManager.getInstance().flush()
        super.onPause()
    }

    override fun onDestroy() {
        web?.let { page ->
            holder.removeView(page)
            page.destroy()
        }
        web = null
        super.onDestroy()
    }
}
