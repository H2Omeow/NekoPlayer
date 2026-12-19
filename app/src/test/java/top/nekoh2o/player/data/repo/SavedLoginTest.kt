package top.nekoh2o.player.data.repo

import java.io.IOException
import kotlinx.coroutines.runBlocking
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import retrofit2.HttpException
import retrofit2.Response
import top.nekoh2o.player.data.model.MeResp
import top.nekoh2o.player.data.model.User

class SavedLoginTest {
    private val user = User(id = "u1", username = "neko", nickname = "猫")

    @Test fun `only the server saying 401 logs out`() = runBlocking {
        assertEquals(LoginCheck.Valid(user), checkLogin { MeResp(0, user) })
        assertEquals(LoginCheck.Expired, checkLogin { MeResp(401) })
        assertEquals(LoginCheck.Expired, checkLogin { throw HttpException(Response.error<MeResp>(401, "".toResponseBody())) })
        assertEquals("服务器出错不算失效", LoginCheck.Unknown, checkLogin { throw HttpException(Response.error<MeResp>(502, "".toResponseBody())) })
        assertEquals("连不上不算失效", LoginCheck.Unknown, checkLogin { throw IOException("timeout") })
        assertEquals(LoginCheck.Unknown, checkLogin { MeResp(0, null) })
    }

    @Test fun `retries while the network is down and stops at an answer`() = runBlocking {
        val answers = ArrayDeque(listOf(LoginCheck.Unknown, LoginCheck.Unknown, LoginCheck.Valid(user)))
        val waits = mutableListOf<Int>()
        assertEquals(LoginCheck.Valid(user), checkLoginPatiently(wait = { waits += it }) { answers.removeFirst() })
        assertEquals(listOf(1, 2), waits)
        var calls = 0
        assertEquals(LoginCheck.Expired, checkLoginPatiently(wait = {}) { calls++; LoginCheck.Expired })
        assertEquals("连续两次失效就不再试", 2, calls)
        val flaky = ArrayDeque(listOf(LoginCheck.Expired, LoginCheck.Valid(user)))
        assertEquals("偶尔一次 401 不退出", LoginCheck.Valid(user), checkLoginPatiently(wait = {}) { flaky.removeFirst() })
        assertEquals(LoginCheck.Unknown, checkLoginPatiently(attempts = 1, wait = {}) { LoginCheck.Expired })
        assertEquals(LoginCheck.Unknown, checkLoginPatiently(attempts = 2, wait = {}) { LoginCheck.Unknown })
    }

    @Test fun `saved account survives a restart`() {
        assertEquals(user, SavedLogin.decode(SavedLogin.encode(user)))
        assertNull(SavedLogin.decode(""))
        assertNull("坏数据当没存", SavedLogin.decode("{oops"))
        assertNull("没有 id 不算账号", SavedLogin.decode("""{"nickname":"x"}"""))
    }
}
