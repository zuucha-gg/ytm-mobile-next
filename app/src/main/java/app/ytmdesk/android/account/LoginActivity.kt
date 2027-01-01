package app.ytmdesk.android.account

import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.net.http.SslError
import android.os.Bundle
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.lifecycleScope
import app.ytmdesk.android.DeskApplication
import app.ytmdesk.android.core.Diagnostics
import app.ytmdesk.android.ui.DeskLanguage
import app.ytmdesk.android.ui.DeskStrings
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import org.json.JSONTokener

class LoginActivity : ComponentActivity() {
    private lateinit var root: LinearLayout
    private lateinit var status: TextView
    private lateinit var progressBar: ProgressBar
    private lateinit var save: Button
    private var web: WebView? = null
    private var lastStage: String? = null
    private var failedNavigation = false
    private var savingSession = false
    private var cookiePollJob: Job? = null
    private val strings by lazy { DeskStrings.load(this, DeskLanguage.load(this)) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        ViewCompat.setOnApplyWindowInsetsListener(root) { view, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            view.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            insets
        }
        val pad = (12 * resources.displayMetrics.density).toInt()
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, pad / 2, pad, pad / 2)
        }
        status = TextView(this).apply { text = strings("正在打开 Google 登录。") }
        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            isIndeterminate = false
            visibility = View.GONE
        }
        save = Button(this).apply {
            text = strings("完成登录并返回")
            isEnabled = false
            setOnClickListener { saveSession() }
        }
        val controls = LinearLayout(this).apply {
            addView(Button(this@LoginActivity).apply {
                text = strings("重试")
                setOnClickListener { if (web == null) createWebView() else web?.loadUrl(SIGN_IN) }
            })
            addView(Button(this@LoginActivity).apply {
                text = strings("浏览器检查登录")
                setOnClickListener {
                    runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(SIGN_IN))) }
                        .onFailure {
                            Diagnostics.record("account.login.browser_unavailable", it)
                            status.text = strings("无法打开系统浏览器。")
                        }
                }
            })
        }
        header.addView(status)
        header.addView(save)
        header.addView(controls)
        root.addView(header)
        root.addView(progressBar, LinearLayout.LayoutParams(-1, (3 * resources.displayMetrics.density).toInt().coerceAtLeast(4)))
        setContentView(root)
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                val view = web
                if (view != null && view.canGoBack()) {
                    view.goBack()
                } else {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                }
            }
        })
        if (intent?.getBooleanExtra(EXTRA_FRESH_LOGIN, false) == true) {
            runCatching {
                val cm = CookieManager.getInstance()
                WebStorage.getInstance().deleteAllData()
                cm.removeAllCookies {
                    runCatching { cm.flush() }
                    if (!isFinishing && !isDestroyed && web == null) createWebView()
                }
            }.onFailure {
                createWebView()
            }
        } else {
            createWebView()
        }
    }

    private fun createWebView() {
        try {
            val cookieManager = CookieManager.getInstance()
            cookieManager.setAcceptCookie(true)
            val provider = WebView.getCurrentWebViewPackage()
            Diagnostics.record("account.login.open", operation = provider?.let { "${it.packageName}.${it.versionName}" },
                includeNetwork = true)
            val view = WebView(this)
            web = view
            cookieManager.setAcceptThirdPartyCookies(view, true)
            view.settings.javaScriptEnabled = true
            view.settings.domStorageEnabled = true
            view.settings.allowFileAccess = false
            view.settings.allowContentAccess = false
            view.settings.setSupportMultipleWindows(false)
            view.webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView?, newProgress: Int) {
                    progressBar.progress = newProgress
                    progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
                }
            }
            view.webViewClient = loginClient
            root.addView(view, LinearLayout.LayoutParams(-1, 0, 1f))
            view.loadUrl(SIGN_IN)
        } catch (error: RuntimeException) {
            Diagnostics.record("account.login.webview_unavailable", error)
            web?.let(::closeView)
            status.text = strings("无法启动登录页面，请确认 Android System WebView 或 Chrome 可以正常使用。")
        }
    }

    private val loginClient = object : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val url = request.url
            val host = url.host.orEmpty()
            val allowed = isAllowedLoginNavigation(url.scheme, host)
            if (!allowed && request.isForMainFrame) {
                Diagnostics.record("account.login.navigation_blocked", operation = host.take(64))
            }
            return !allowed
        }

        override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
            failedNavigation = false
            val stage = if (Uri.parse(url).host == MUSIC_HOST) "music" else "google"
            if (stage != lastStage) Diagnostics.record("account.login.page_started", operation = stage)
            lastStage = stage
            save.isEnabled = stage == "music"
            status.text = strings(if (stage == "music") "已进入 YouTube Music，正在自动检测登录状态…" else "请在 Google 页面完成账号验证，完成后将自动同步。")
            if (stage == "music") startAutoCookiePoll() else stopAutoCookiePoll()
        }

        override fun onPageFinished(view: WebView, url: String) {
            val uri = Uri.parse(url)
            if (failedNavigation) return
            val host = uri.host.orEmpty()
            if ((host == "www.youtube.com" || host == "m.youtube.com") && !savingSession) {
                val cookie = CookieManager.getInstance().getCookie("https://music.youtube.com").orEmpty()
                if (hasSupportedLoginCookie(cookie)) {
                    view.loadUrl("https://music.youtube.com/")
                    return
                }
            }
            if (host == MUSIC_HOST && !savingSession) {
                val cookie = CookieManager.getInstance().getCookie("https://music.youtube.com").orEmpty()
                if (hasSupportedLoginCookie(cookie)) {
                    stopAutoCookiePoll()
                    saveSession()
                    return
                }
                startAutoCookiePoll()
            }
            if (uri.host != "accounts.google.com") return
            if (uri.pathSegments.any { it in setOf("rejected", "deniedsigninrejected", "disallowed_useragent") }) {
                Diagnostics.record("account.login.google_rejected")
                status.text = strings("Google 拒绝了这次登录。可以在系统浏览器检查账号能否登录。")
            }
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (!request.isForMainFrame) return
            Diagnostics.record("account.login.page_failed", operation = "webview_${error.errorCode}", includeNetwork = true)
            pageFailed(strings("登录页面加载失败，请检查网络并重试。"))
        }

        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
            if (!request.isForMainFrame) return
            Diagnostics.record("account.login.http_failed", operation = "http_${response.statusCode}", includeNetwork = true)
            pageFailed(strings("登录页面加载失败（HTTP ${response.statusCode}）。"))
        }

        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
            handler.cancel()
            Diagnostics.record("account.login.ssl_failed", operation = "ssl_${error.primaryError}", includeNetwork = true)
            if (error.url == view.url) pageFailed(strings("登录页面的安全连接验证失败。"))
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            Diagnostics.record("account.login.renderer_gone", operation = if (detail.didCrash()) "crashed" else "terminated")
            closeView(view)
            pageFailed(strings("网页组件已中断，点重试可重新打开。"))
            return true
        }
    }

    private fun startAutoCookiePoll() {
        if (cookiePollJob?.isActive == true || savingSession) return
        cookiePollJob = lifecycleScope.launch {
            while (isActive && !savingSession && !failedNavigation) {
                val cookie = CookieManager.getInstance().getCookie("https://music.youtube.com").orEmpty()
                if (hasSupportedLoginCookie(cookie)) {
                    status.text = strings("登录成功，正在自动同步…")
                    saveSession()
                    break
                }
                delay(600)
            }
        }
    }

    private fun stopAutoCookiePoll() {
        cookiePollJob?.cancel()
        cookiePollJob = null
    }

    private fun pageFailed(message: String) {
        stopAutoCookiePoll()
        failedNavigation = true
        save.isEnabled = false
        status.text = message
    }

    private fun saveSession() {
        val view = web ?: return
        if (savingSession) return
        if (view.url?.let { Uri.parse(it).host } != MUSIC_HOST) return
        val manager = CookieManager.getInstance()
        runCatching { manager.flush() }
        val cookie = manager.getCookie("https://music.youtube.com").orEmpty()
        if (!hasSupportedLoginCookie(cookie)) {
            Diagnostics.record("account.login.session_missing")
            status.text = strings("YouTube Music 还没有有效的登录会话，请确认网页已登录。")
            return
        }
        savingSession = true
        save.isEnabled = false
        status.text = strings("正在保存登录资料。")
        view.evaluateJavascript(READ_MUSIC_CONFIG) { raw ->
            if (web !== view || isFinishing || view.url?.let { Uri.parse(it).host } != MUSIC_HOST) return@evaluateJavascript
            val config = runCatching { JSONObject(JSONTokener(raw).nextValue() as String) }.getOrNull()
            val visitor = config?.optString("visitor").orEmpty()
            val sync = config?.optString("sync").orEmpty().substringBefore("||")
            val user = config?.optString("user").orEmpty().takeIf { it.isNotBlank() && it.all(Char::isDigit) } ?: "0"
            val acctName = config?.optString("name").orEmpty().trim()
            if (visitor.isBlank()) Diagnostics.record("account.login.visitor_missing")
            lifecycleScope.launch {
                try {
                    withContext(Dispatchers.IO) {
                        val store = SessionStore(applicationContext)
                        store.save(cookie, visitor, sync, user, name = acctName)
                        check(store.restore((application as DeskApplication).gateway.api))
                        runCatching { manager.flush() }.onFailure { Diagnostics.record("account.login.cookie_flush_failed", it) }
                    }
                    Diagnostics.record("account.login.saved")
                    finish()
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (failure: Exception) {
                    Diagnostics.record("account.login.save_failed", failure)
                    savingSession = false
                    status.text = strings("无法保存登录会话，请重试。")
                    save.isEnabled = true
                }
            }
        }
    }

    private fun closeView(view: WebView) {
        if (web === view) web = null
        root.removeView(view)
        view.destroy()
    }

    override fun onDestroy() {
        stopAutoCookiePoll()
        web?.let(::closeView)
        super.onDestroy()
    }

    companion object {
        const val EXTRA_FRESH_LOGIN = "fresh_login"
        private const val MUSIC_HOST = "music.youtube.com"
        private const val SIGN_IN = "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F"
        private const val READ_MUSIC_CONFIG = """(function () {
          function read(key) {
            var ytcfg = window.ytcfg;
            var value = ytcfg && typeof ytcfg.get === 'function' ? ytcfg.get(key) : null;
            if (value != null) return value;
            var legacy = window.yt && window.yt.config_;
            return legacy && legacy[key] != null ? legacy[key] : '';
          }
          return JSON.stringify({visitor: String(read('VISITOR_DATA')), sync: String(read('DATASYNC_ID')),
            user: String(read('SESSION_INDEX') || 0), name: String(read('ACCOUNT_NAME') || '')});
        })()"""
    }
}
