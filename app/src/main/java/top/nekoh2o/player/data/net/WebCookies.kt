package top.nekoh2o.player.data.net

import android.os.Build
import android.webkit.CookieManager
import android.webkit.WebView

/** 清掉网页登录留下的 Cookie。安卓 5.0 之前只有旧写法。 */
fun CookieManager.clearAll() {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
        removeAllCookies(null)
        flush()
    } else {
        @Suppress("DEPRECATION")
        removeAllCookie()
    }
}

/** 允许登录页里嵌入的第三方页面存 Cookie。安卓 5.0 之前本来就允许。 */
fun CookieManager.allowThirdParty(view: WebView) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) setAcceptThirdPartyCookies(view, true)
}
