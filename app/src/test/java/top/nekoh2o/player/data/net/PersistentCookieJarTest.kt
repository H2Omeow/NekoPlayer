package top.nekoh2o.player.data.net

import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class PersistentCookieJarTest {
    private val context = RuntimeEnvironment.getApplication()
    private val site = "https://player.nekoh2o.top/auth/sso/me".toHttpUrl()

    @Test fun `the web session cookie never goes with the app token`() {
        // 旧版本存下的会话
        context.getSharedPreferences("cookies", 0).edit()
            .putString("player.nekoh2o.top", "sp.sid=old; Path=/\u0000other=1; Path=/").commit()
        val jar = PersistentCookieJar(context)
        assertEquals(listOf("other"), jar.loadForRequest(site).map { it.name })
        jar.saveFromResponse(site, listOf(Cookie.parse(site, "sp.sid=new; Path=/")!!, Cookie.parse(site, "lang=zh; Path=/")!!))
        assertEquals(listOf("other", "lang"), PersistentCookieJar(context).loadForRequest(site).map { it.name })
        val other = "https://music.example.com/".toHttpUrl()
        jar.saveFromResponse(other, listOf(Cookie.parse(other, "sp.sid=x; Path=/")!!))
        assertEquals("别的网站不受影响", listOf("sp.sid"), jar.loadForRequest(other).map { it.name })
    }
}
