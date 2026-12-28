package top.nekoh2o.player.data.net

import android.content.Context
import android.net.http.SslCertificate
import android.os.Build
import android.util.Log
import java.security.KeyStore
import java.security.cert.CertificateFactory
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.R

/**
 * Android 7.1.1 之前的系统不认识 Let's Encrypt 的根证书，用它签发证书的网站全都连不上。
 * 在这些系统上把 ISRG 的两张根证书（还有识曲服务用的一张）加进信任列表；系统自己的根证书照常有效，校验一步不少。
 * 新系统上什么都不做。
 */
object LegacyTls {
    private const val TAG = "LegacyTls"

    /** [known]：系统自己就认识这些根证书。 */
    private class Trust(val manager: X509TrustManager, val sockets: SSLSocketFactory, val known: Boolean)

    @Volatile
    private var trust: Trust? = null

    /** 系统自己认识我们网站的根证书。不认识时，用系统浏览器打开我们的网站只会看到安全警告。 */
    val knownToSystem: Boolean get() = trust?.known ?: true

    private val probe by lazy {
        OkHttpClient.Builder().withModernRoots().followRedirects(false).followSslRedirects(false).build()
    }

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
        fun read(resource: Int) = context.resources.openRawResource(resource).use {
            CertificateFactory.getInstance("X.509").generateCertificates(it)
        }
        val ours = read(R.raw.isrg_roots)
        val known = ours.any { roots.getCertificateAlias(it) != null }
        ours.forEachIndexed { index, certificate -> roots.setCertificateEntry("isrg$index", certificate) }
        // 听歌识曲要连的 Shazam 用这一张，4.4 自带的列表里没有
        read(R.raw.digicert_g2).forEach { roots.setCertificateEntry("digicert", it) }
        val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(roots) }
        val manager = factory.trustManagers.filterIsInstance<X509TrustManager>().first()
        val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(manager), null) }
        return Trust(manager, tls.socketFactory, known)
    }

    /**
     * 网页窗口只用系统的根证书，打开我们的网站时会报证书错误。这里用补过的列表重新连一次同一个网站：
     * 域名、有效期和签发链都通过，而且拿到的和网页窗口看到的是同一张证书，才算数。会联网，不要在主线程调用。
     */
    fun confirms(url: String, shown: SslCertificate): Boolean {
        val site = url.toHttpUrlOrNull()?.takeIf { it.isHttps } ?: return false
        val expected = SslCertificate.saveState(shown)?.getByteArray("x509-certificate") ?: return false
        val request = Request.Builder().url(site.newBuilder().encodedPath("/").query(null).build()).head().build()
        return runCatching {
            probe.newCall(request).execute().use { it.handshake?.peerCertificates?.firstOrNull()?.encoded.contentEquals(expected) }
        }.getOrDefault(false)
    }

    internal fun install(builder: OkHttpClient.Builder) {
        trust?.let { builder.sslSocketFactory(it.sockets, it.manager) }
    }
}

/** 所有 OkHttpClient 都从这里过一下，旧系统才认得新的根证书。 */
fun OkHttpClient.Builder.withModernRoots(): OkHttpClient.Builder = also(LegacyTls::install)
