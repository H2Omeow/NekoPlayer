package top.nekoh2o.player.data.bilibili

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * B 站登录态。
 *
 * Cookie 只保存在应用私有目录（`getSharedPreferences`，其它应用读不到）；
 * 这里刻意不写网络请求：宿主只负责存/取，Cookie 由 [BiliClient] 显式塞进请求头，
 * 与桌面端"插件不带 Cookie 罐"的约束保持一致。
 */
object BiliSession {

    private const val PREFS = "bilibili_session"
    private const val KEY_COOKIE = "cookie"
    private const val KEY_MID = "mid"
    private const val KEY_NAME = "name"
    private const val KEY_FACE = "face"
    private const val KEY_VIP = "vip"
    private const val KEY_DEVICE = "device_cookie"

    private var prefs: SharedPreferences? = null

    private val _account = MutableStateFlow(BiliAccount())
    val account: StateFlow<BiliAccount> = _account.asStateFlow()

    fun init(context: Context) {
        if (prefs != null) return
        val p = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs = p
        _account.value = BiliAccount(
            mid = p.getLong(KEY_MID, 0),
            name = p.getString(KEY_NAME, "").orEmpty(),
            face = p.getString(KEY_FACE, "").orEmpty(),
            isLogin = !p.getString(KEY_COOKIE, "").isNullOrEmpty(),
            vip = p.getBoolean(KEY_VIP, false)
        )
    }

    fun isLogin(): Boolean = _account.value.isLogin

    fun cookieHeader(): String = prefs?.getString(KEY_COOKIE, "").orEmpty()

    /**
     * 设备标识（buvid3/buvid4）。只随写操作发送：点赞、投币等接口缺少 buvid3 会被判为
     * 「账号异常」，而把一个未激活的 buvid3 带到读接口上反而更容易触发风控。
     */
    fun deviceCookie(): String = prefs?.getString(KEY_DEVICE, "").orEmpty()

    fun saveDeviceCookie(cookie: String) {
        prefs?.edit()?.putString(KEY_DEVICE, cookie)?.apply()
    }

    /** 发弹幕/点赞需要的 csrf，就是 bili_jct。 */
    fun csrf(): String = cookieValue("bili_jct")

    fun cookieValue(key: String): String {
        val raw = cookieHeader()
        if (raw.isEmpty()) return ""
        return raw.split(';').map { it.trim() }.firstOrNull { it.startsWith("$key=") }
            ?.substringAfter('=').orEmpty()
    }

    /** 把 Set-Cookie 里需要的字段并进现有 Cookie（保留 buvid3 之类的设备标识）。 */
    fun mergeCookies(incoming: Map<String, String>) {
        val merged = linkedMapOf<String, String>()
        cookieHeader().split(';').map { it.trim() }.filter { it.contains('=') }.forEach {
            merged[it.substringBefore('=')] = it.substringAfter('=')
        }
        incoming.forEach { (k, v) -> if (v.isNotEmpty()) merged[k] = v }
        val cookie = merged.entries.joinToString("; ") { "${it.key}=${it.value}" }
        saveCookie(cookie)
    }

    /** 导入 Cookie；必须包含 SESSDATA 才认为是有效登录态。 */
    fun importCookie(raw: String): Boolean {
        val cookie = raw.trim().removePrefix("Cookie:").trim()
        val sess = Regex("SESSDATA=([^;]+)").find(cookie)?.groupValues?.getOrNull(1).orEmpty()
        if (sess.isBlank()) return false
        saveCookie(cookie)
        val mid = cookieValue("DedeUserID").toLongOrNull() ?: 0
        val updated = _account.value.copy(mid = mid, isLogin = true)
        _account.value = updated
        prefs?.edit()?.putLong(KEY_MID, mid)?.apply()
        return true
    }

    fun updateProfile(mid: Long, name: String, face: String, vip: Boolean = false) {
        val updated = _account.value.copy(mid = mid, name = name, face = face, vip = vip)
        _account.value = updated
        prefs?.edit()?.putLong(KEY_MID, mid)?.putString(KEY_NAME, name)?.putString(KEY_FACE, face)?.putBoolean(KEY_VIP, vip)?.apply()
    }

    private fun saveCookie(cookie: String) {
        prefs?.edit()?.putString(KEY_COOKIE, cookie)?.apply()
        if (_account.value.isLogin != cookie.isNotEmpty()) {
            _account.value = _account.value.copy(isLogin = cookie.isNotEmpty())
        }
    }

    /** 换登录态之前记下现在的，新的用不了时放回去。 */
    internal class Saved(val account: BiliAccount, val values: Map<String, Any?>)

    internal fun save() = Saved(_account.value, prefs?.all.orEmpty())

    internal fun restore(saved: Saved) {
        val edit = prefs?.edit()?.clear() ?: return
        saved.values.forEach { (key, value) ->
            when (value) {
                is String -> edit.putString(key, value)
                is Long -> edit.putLong(key, value)
                is Boolean -> edit.putBoolean(key, value)
            }
        }
        edit.apply()
        _account.value = saved.account
    }

    fun logout() {
        prefs?.edit()?.clear()?.apply()
        _account.value = BiliAccount()
    }

    /** 供测试/调试：当前 Cookie 的键名集合。 */
    fun cookieKeys(): Set<String> =
        cookieHeader().split(';').map { it.trim().substringBefore('=') }.filter { it.isNotEmpty() }.toSet()
}
