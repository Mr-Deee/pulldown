package com.pulldown.pulldown

import android.annotation.SuppressLint
import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast

/** A plain browser window on the site's own login page, with a Done button. */
class LoginActivity : Activity() {
    private lateinit var web: WebView

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val domain = intent.getStringExtra(EXTRA_DOMAIN) ?: return finish()
        val pad = (16 * resources.displayMetrics.density).toInt()

        val address = TextView(this).apply { textSize = 15f; maxLines = 1 }
        val done = Button(this).apply {
            text = "Done"
            setOnClickListener { finishLogin(domain) }
        }
        val bar = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(pad, pad / 4, pad / 2, pad / 4)
            addView(address, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            addView(done)
        }
        web = WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            webViewClient = object : WebViewClient() {
                // Stay on web pages; "open in app" links would lose the login.
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
                    request.url.scheme != "https" && request.url.scheme != "http"

                // Always show the real host, so it's clear whose page is asking for a password.
                override fun doUpdateVisitedHistory(view: WebView, url: String?, isReload: Boolean) {
                    address.text = android.net.Uri.parse(url ?: "").host ?: ""
                }
            }
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
            addView(bar, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
            addView(web, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
        })
        web.loadUrl("https://www.$domain/")
    }

    private fun finishLogin(domain: String) {
        CookieManager.getInstance().flush()
        val store = Store.of(this)
        store.userAgent = web.settings.userAgentString
        val saved = Logins.capture(this, domain)
        store.refresh()
        Toast.makeText(
            applicationContext,
            if (saved) "Login saved for $domain" else "No login found for $domain",
            Toast.LENGTH_SHORT,
        ).show()
        finish()
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (web.canGoBack()) web.goBack() else finish()
    }

    override fun onDestroy() {
        if (::web.isInitialized) web.destroy()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_DOMAIN = "domain"
    }
}
