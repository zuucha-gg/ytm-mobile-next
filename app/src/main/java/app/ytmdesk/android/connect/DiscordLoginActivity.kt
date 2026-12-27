package app.ytmdesk.android.connect

import android.annotation.SuppressLint
import android.content.Intent
import android.graphics.Bitmap
import android.os.Bundle
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.lifecycle.lifecycleScope
import app.ytmdesk.android.core.Diagnostics
import app.ytmdesk.android.ui.DeskLanguage
import app.ytmdesk.android.ui.DeskStrings
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

class DiscordLoginActivity : ComponentActivity() {
    private lateinit var root: LinearLayout
    private lateinit var status: TextView
    private var web: WebView? = null
    private var pollJob: Job? = null
    private var captured = false
    private val strings by lazy { DeskStrings.load(this, DeskLanguage.load(this)) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
        }
        status = TextView(this).apply {
            text = strings("请登录 Discord，登录成功后将自动提取 Token 并返回。")
            setPadding(32, 24, 32, 16)
        }
        val controls = LinearLayout(this).apply {
            setPadding(24, 0, 24, 8)
            addView(Button(this@DiscordLoginActivity).apply {
                text = strings("刷新")
                setOnClickListener { web?.loadUrl(DISCORD_LOGIN_URL) }
            })
            addView(Button(this@DiscordLoginActivity).apply {
                text = strings("取消")
                setOnClickListener {
                    setResult(RESULT_CANCELED)
                    finish()
                }
            })
        }
        root.addView(status)
        root.addView(controls)
        setContentView(root)
        createWebView()
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun createWebView() {
        try {
            CookieManager.getInstance().setAcceptCookie(true)
            val view = WebView(this)
            web = view
            view.settings.javaScriptEnabled = true
            view.settings.domStorageEnabled = true
            view.settings.allowFileAccess = false
            view.settings.allowContentAccess = false
            view.webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    val host = request.url.host.orEmpty()
                    val allowed = request.url.scheme == "https" &&
                        (host == "discord.com" || host.endsWith(".discord.com") ||
                            host == "discordapp.com" || host.endsWith(".discordapp.com") ||
                            host.endsWith(".hcaptcha.com") || host == "hcaptcha.com" ||
                            host.endsWith(".cloudflare.com") || host == "challenges.cloudflare.com")
                    return !allowed
                }

                override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                    super.onPageStarted(view, url, favicon)
                    startTokenPolling()
                }

                override fun onPageFinished(view: WebView, url: String) {
                    super.onPageFinished(view, url)
                    extractTokenOnce()
                }
            }
            root.addView(view, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
            view.loadUrl(DISCORD_LOGIN_URL)
            startTokenPolling()
        } catch (e: RuntimeException) {
            Diagnostics.record("discord.login.webview_unavailable", e)
            status.text = strings("无法启动登录页面，请确认 Android System WebView 或 Chrome 可以正常使用。")
        }
    }

    private fun startTokenPolling() {
        if (pollJob?.isActive == true || captured) return
        pollJob = lifecycleScope.launch {
            while (isActive && !captured) {
                extractTokenOnce()
                delay(800L)
            }
        }
    }

    private fun extractTokenOnce() {
        if (captured) return
        val view = web ?: return
        view.evaluateJavascript(EXTRACT_TOKEN_JS) { rawResult ->
            if (captured || rawResult.isNullOrBlank() || rawResult == "null") return@evaluateJavascript
            val unescaped = rawResult
                .trim()
                .removeSurrounding("\"")
                .replace("\\\"", "\"")
                .replace("\\\\", "\\")
            val token = DiscordGatewayPresence.sanitizeToken(unescaped) ?: return@evaluateJavascript
            captured = true
            pollJob?.cancel()
            status.text = strings("已获取 Discord Token，正在返回…")
            setResult(RESULT_OK, Intent().putExtra(EXTRA_TOKEN, token))
            finish()
        }
    }

    override fun onDestroy() {
        pollJob?.cancel()
        pollJob = null
        web?.let { view ->
            root.removeView(view)
            view.stopLoading()
            view.destroy()
        }
        web = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_TOKEN = "discord_token"
        private const val DISCORD_LOGIN_URL = "https://discord.com/login"

        // Discord deletes window.localStorage on the main window; reading via a temporary hidden iframe works reliably.
        private const val EXTRACT_TOKEN_JS = """
            (function() {
              try {
                var t = null;
                try { t = window.localStorage && window.localStorage.getItem('token'); } catch (e) {}
                if (!t && document.body) {
                  var f = document.createElement('iframe');
                  f.style.display = 'none';
                  document.body.appendChild(f);
                  try {
                    t = f.contentWindow && f.contentWindow.localStorage && f.contentWindow.localStorage.getItem('token');
                  } catch (e) {}
                  document.body.removeChild(f);
                }
                return t || '';
              } catch (e) {
                return '';
              }
            })();
        """
    }
}
