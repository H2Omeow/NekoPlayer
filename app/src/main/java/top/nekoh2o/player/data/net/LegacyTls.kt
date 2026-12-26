package top.nekoh2o.player.data.net

import android.content.Context
import android.os.Build
import android.util.Log
import java.security.KeyStore
import java.security.cert.CertificateFactory
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import okhttp3.OkHttpClient
import top.nekoh2o.player.R

/**
 * Android 7.1.1 之前的系统不认识 Let's Encrypt 的根证书，用它签发证书的网站全都连不上。
 * 在这些系统上把 ISRG 的两张根证书加进信任列表；系统自己的根证书照常有效，校验一步不少。
 * 新系统上什么都不做。
 */
object LegacyTls {
    private const val TAG = "LegacyTls"

    private class Trust(val manager: X509TrustManager, val sockets: SSLSocketFactory)

    @Volatile
    private var trust: Trust? = null

    /** 在创建任何网络客户端之前调用。媒体播放走 HttpsURLConnection，也在这里一起换掉。 */
    fun init(context: Context) {
        if (Build.VERSION.SDK_INT > Build.VERSION_CODES.N_MR1) return
        trust = runCatching { load(context) }
            .onFailure { Log.w(TAG, "补充根证书失败，只用系统自带的", it) }
            .getOrNull()
            ?.also { HttpsURLConnection.setDefaultSSLSocketFactory(it.sockets) }
    }

    private fun load(context: Context): Trust {
        val roots = KeyStore.getInstance(KeyStore.getDefaultType()).apply { load(null, null) }
        val system = KeyStore.getInstance("AndroidCAStore").apply { load(null, null) }
        for (alias in system.aliases()) {
            // 7.0 起应用默认不信任用户自己装的证书，这里保持一致
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !alias.startsWith("system:")) continue
            system.getCertificate(alias)?.let { roots.setCertificateEntry(alias, it) }
        }
        context.resources.openRawResource(R.raw.isrg_roots).use { input ->
            CertificateFactory.getInstance("X.509").generateCertificates(input)
                .forEachIndexed { index, certificate -> roots.setCertificateEntry("isrg$index", certificate) }
        }
        val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(roots) }
        val manager = factory.trustManagers.filterIsInstance<X509TrustManager>().first()
        val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(manager), null) }
        return Trust(manager, tls.socketFactory)
    }

    internal fun install(builder: OkHttpClient.Builder) {
        trust?.let { builder.sslSocketFactory(it.sockets, it.manager) }
    }
}

/** 所有 OkHttpClient 都从这里过一下，旧系统才认得新的根证书。 */
fun OkHttpClient.Builder.withModernRoots(): OkHttpClient.Builder = also(LegacyTls::install)
