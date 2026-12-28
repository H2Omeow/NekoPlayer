package top.nekoh2o.player.data.net

import okhttp3.Interceptor
import okhttp3.Response

class KugouInterceptor(private val sessions: KugouSessionStore) : Interceptor {
    private var last = 0L

    /** 现在的时间，并且每次都比上一次大。 */
    @Synchronized
    private fun timestamp(): Long = maxOf(System.currentTimeMillis(), last + 1).also { last = it }

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val platform = request.url.queryParameter("platform")?.toIntOrNull() ?: 0
        require(platform in 0..1)
        // The API caches by URL, including POSTs and QR status requests.
        val url = request.url.newBuilder().setQueryParameter("timestamp", timestamp().toString()).build()
        val next = request.newBuilder().url(url)
            .removeHeader("Authorization")
            .header("Cookie", sessions.cookie(platform))
            .header("Cache-Control", "no-store").build()
        val response = chain.proceed(next)
        // Login credentials are committed only after the repository validates success.
        sessions.mergeResponse(platform, url, response.headers.values("Set-Cookie"))
        return response
    }
}
