package top.nekoh2o.player.data.repo

import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import retrofit2.HttpException
import top.nekoh2o.player.data.model.MeResp
import top.nekoh2o.player.data.model.User

/** 向服务器核对登录的结果：服务器明确说失效才算失效，连不上只算不知道。 */
sealed interface LoginCheck {
    data class Valid(val user: User) : LoginCheck
    data object Expired : LoginCheck
    data object Unknown : LoginCheck
}

/** 把 /auth/sso/me 的结果归类；只有 401 表示登录真的失效。 */
suspend fun checkLogin(me: suspend () -> MeResp): LoginCheck = try {
    val resp = me()
    when {
        resp.code == 0 && resp.user != null -> LoginCheck.Valid(resp.user)
        resp.code == 401 -> LoginCheck.Expired
        else -> LoginCheck.Unknown
    }
} catch (e: CancellationException) {
    throw e
} catch (e: HttpException) {
    if (e.code() == 401) LoginCheck.Expired else LoginCheck.Unknown
} catch (e: Exception) {
    LoginCheck.Unknown
}

/** 连不上时隔一会儿再试；有效就停，失效要连续两次才算。 */
suspend fun checkLoginPatiently(
    attempts: Int = 3,
    wait: suspend (attempt: Int) -> Unit,
    check: suspend () -> LoginCheck
): LoginCheck {
    var result: LoginCheck = LoginCheck.Unknown
    var expired = 0
    for (attempt in 1..attempts) {
        result = check()
        if (result is LoginCheck.Valid) return result
        // 退出登录代价大：连续两次说失效才信
        if (result == LoginCheck.Expired && ++expired >= 2) return result
        if (result != LoginCheck.Expired) expired = 0
        if (attempt < attempts) wait(attempt)
    }
    return if (result == LoginCheck.Expired) LoginCheck.Unknown else result
}

/** 上次核对成功时的账号信息，启动时先拿来显示，不用等网络。 */
object SavedLogin {
    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    fun decode(text: String): User? =
        text.takeIf { it.isNotBlank() }?.let { runCatching { json.decodeFromString(User.serializer(), it) }.getOrNull() }
            ?.takeIf { it.id.isNotBlank() }

    fun encode(user: User): String = json.encodeToString(User.serializer(), user)
}
