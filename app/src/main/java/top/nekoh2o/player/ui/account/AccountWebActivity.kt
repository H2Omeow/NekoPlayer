package top.nekoh2o.player.ui.account

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.http.SslError
import android.os.Bundle
import android.view.ViewGroup
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.addCallback
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.OpenInBrowser
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.net.LegacyTls
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoTheme

/** 打开账户中心的网页。系统浏览器认识我们的证书就交给它，不认识就在应用里打开。 */
fun openAccountPage(context: Context, page: Uri) = context.startActivity(
    if (LegacyTls.knownToSystem) Intent(Intent.ACTION_VIEW, page)
    else Intent(context, AccountWebActivity::class.java).setData(page)
)

/**
 * 应用内的账户中心网页，只有安卓 7.1 之前的系统会用到：它们的浏览器不认识我们网站的根证书，
 * 一打开就是安全警告。这里的证书由应用自己核对，登录或注册完和在浏览器里一样，跳回 nekoplayer://auth。
 */
class AccountWebActivity : ComponentActivity() {
    private lateinit var web: WebView
    private var loaded by mutableIntStateOf(0)
    private var failed by mutableStateOf(false)

    override fun attachBaseContext(newBase: Context) = super.attachBaseContext(NekoI18n.wrap(newBase))

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        )
        super.onCreate(savedInstanceState)
        web = WebView(this).apply {
            layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            webViewClient = Pages()
            // 注册页会弹提示框，没有这个就不显示
            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView, newProgress: Int) { loaded = newProgress }
            }
        }
        onBackPressedDispatcher.addCallback(this) { if (web.canGoBack()) web.goBack() else finish() }
        setContent {
            NekoTheme {
                Column(
                    Modifier
                        .fillMaxSize()
                        .background(MaterialTheme.colorScheme.background)
                        .windowInsetsPadding(WindowInsets.safeDrawing)
                ) {
                    DetailTopBar(tr("NekoPlayer 账号"), onBack = ::finish) {
                        IconButton(onClick = { leave(Uri.parse(web.url ?: intent.dataString)) }) {
                            Icon(Icons.Filled.OpenInBrowser, contentDescription = tr("在浏览器中打开"))
                        }
                    }
                    Box(Modifier.fillMaxSize()) {
                        AndroidView(factory = { web }, modifier = Modifier.fillMaxSize())
                        if (loaded < 100 && !failed) LinearProgressIndicator({ loaded / 100f }, Modifier.fillMaxWidth())
                        if (failed) Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background), Alignment.Center) {
                            EmptyState(
                                Icons.Filled.CloudOff,
                                tr("网页打不开"),
                                description = tr("请检查网络，以及这台设备的日期和时间是否正确。")
                            ) { Button(onClick = ::open) { Text(tr("重试")) } }
                        }
                    }
                }
            }
        }
        open()
    }

    override fun onDestroy() {
        if (::web.isInitialized) {
            web.stopLoading()
            (web.parent as? ViewGroup)?.removeView(web)
            web.destroy()
        }
        super.onDestroy()
    }

    private fun open() {
        failed = false
        web.loadUrl(web.url?.takeIf { it.startsWith("https://") } ?: intent.dataString ?: return finish())
    }

    /** 离开这个网页：登录结果交回主界面，其余的交给系统。 */
    private fun leave(target: Uri) {
        val back = target.scheme == "nekoplayer"
        val intent = Intent(Intent.ACTION_VIEW, target)
        if (back) {
            // 主界面就在下面，回到它，不要再开一个
            intent.setPackage(packageName).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        } else {
            intent.addCategory(Intent.CATEGORY_BROWSABLE)
        }
        runCatching { startActivity(intent) }
            .onSuccess { if (back) finish() }
            .onFailure { Toast.makeText(this, tr("没有能打开它的应用"), Toast.LENGTH_SHORT).show() }
    }

    private inner class Pages : WebViewClient() {
        @Deprecated("Deprecated in Java")
        override fun shouldOverrideUrlLoading(view: WebView, url: String): Boolean {
            val target = Uri.parse(url)
            if (target.scheme == "https" || target.scheme == "http") return false
            leave(target)
            return true
        }

        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
            lifecycleScope.launch {
                if (withContext(Dispatchers.IO) { LegacyTls.confirms(error.url, error.certificate) }) {
                    handler.proceed()
                } else {
                    handler.cancel()
                    if (Uri.parse(error.url).host == Uri.parse(view.url ?: error.url).host) failed = true
                }
            }
        }

        @Deprecated("Deprecated in Java")
        override fun onReceivedError(view: WebView, code: Int, description: String?, url: String?) {
            // 有的旧内核不先问一声就去打开 nekoplayer:// 开头的地址，打不开再报到这里
            val target = url?.let(Uri::parse)
            if (target?.scheme == "nekoplayer") leave(target) else failed = true
        }
    }
}
