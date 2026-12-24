package top.nekoh2o.player.data.festival

import android.os.SystemClock
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromJsonElement
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.net.ApiFactory
import java.io.IOException
import java.util.TimeZone
import java.util.concurrent.TimeUnit
import kotlin.math.abs

/** 从本站问来的准确时间。 */
data class NetworkTime(
    /** 开机那一刻的准确时间。加上开机后的计时就是现在，用户改了手机时间也不受影响。 */
    val bootedAt: Long,
    /** 按网络位置猜的时区，和 UTC 差多少分钟；猜不出来是 null。 */
    val offset: Int?,
    /** 推荐在零点看的视频；服务器说没有时是 null。 */
    val video: MidnightVideo? = MidnightVideo.Default
)

/** 问一次准确时间，之后自己接着往下数。 */
class FestivalClock(
    private val fetch: suspend () -> NetworkTime = {
        fetchNetworkTime(ApiFactory.client(), (ApiFactory.BASE + "festival/time").toHttpUrl())
    },
    private val ticks: () -> Long = SystemClock::elapsedRealtime
) {
    private val _network = MutableStateFlow<NetworkTime?>(null)

    /** 还没问到是 null，这时用本机时间。 */
    val network: StateFlow<NetworkTime?> = _network

    /** 推荐在零点看的视频；服务器说没有时是 null。 */
    val video: MidnightVideo? get() = _network.value.let { if (it == null) MidnightVideo.Default else it.video }
    private var askedAt = 0L

    /** 界面在前台时一直运行：回来时超过十分钟就再问，一直开着每小时问。没问到不提示，过几分钟再试。 */
    suspend fun keepFresh() {
        refresh(RESUMED)
        while (true) {
            delay(if (_network.value == null) RETRY else (askedAt + OPEN - ticks()).coerceAtLeast(RETRY))
            refresh(OPEN)
        }
    }

    /** 上次问到的超过 [maxAge] 毫秒了才再问；没问到就接着用上次的。 */
    internal suspend fun refresh(maxAge: Long) {
        if (_network.value != null && ticks() - askedAt < maxAge) return
        attempt { fetch() }.onSuccess {
            _network.value = it
            askedAt = ticks()
        }
    }

    internal companion object {
        const val RESUMED = 10 * 60_000L
        const val OPEN = 60 * 60_000L
        private const val RETRY = 5 * 60_000L
    }
}

/** 倒计时按哪个时间、哪个时区走。 */
class FestivalTime(
    private val network: NetworkTime?,
    private val useNetwork: Boolean,
    /** 见 [FestivalZone]。 */
    val zone: String,
    private val ticks: () -> Long = SystemClock::elapsedRealtime,
    private val clock: () -> Long = System::currentTimeMillis,
    private val device: () -> TimeZone = TimeZone::getDefault
) {
    /** 用的是本机时间：自己选的，或者网络时间没问到。 */
    val fromDevice: Boolean = !useNetwork || network == null

    private fun now(): Long = if (useNetwork && network != null) network.bootedAt + ticks() else clock()

    /** 选 [zone] 的话和 UTC 差多少分钟。 */
    fun offset(zone: String = this.zone): Int {
        val device = device().getOffset(now()) / 60_000
        return when (zone) {
            FestivalZone.AUTO -> network?.offset?.takeIf { useNetwork && clockIsWrong(network) } ?: device
            else -> zone.toIntOrNull() ?: device
        }
    }

    /** 本机的钟差了十分钟以上：多半是时区设错了、钟是手动拨的，这时本机时区不能信。 */
    private fun clockIsWrong(network: NetworkTime) = abs(network.bootedAt + ticks() - clock()) >= 10 * 60_000L

    /** 当地时间，给 [NewYear] 用。 */
    fun local(): Long = now() + offset() * 60_000L

    fun moment(): NewYearMoment? = NewYear.at(local())
}

@Serializable
private class FestivalTimeBody(
    val code: Int = -1,
    val now: Long = 0,
    val offset: Int? = null,
    /** 没有这一项和明确写着 null 是两回事。 */
    val video: JsonElement = JsonPrimitive("")
)

private val json = Json { ignoreUnknownKeys = true }

/** 问本站现在几点，路上花的时间按来回的一半算。老服务器没有这个接口，当作没问到。 */
internal suspend fun fetchNetworkTime(client: OkHttpClient, url: HttpUrl): NetworkTime = withContext(Dispatchers.IO) {
    val quick = client.newBuilder().callTimeout(10, TimeUnit.SECONDS).build()
    quick.newCall(Request.Builder().url(url).build()).execute().use { response ->
        val body = json.decodeFromString<FestivalTimeBody>(response.body?.string().orEmpty())
        if (!response.isSuccessful || body.code != 0 || body.now <= 0) throw IOException("没有准确时间")
        // 这两个时刻不含连接和握手，只算请求发出到收到回答，比自己掐表准
        val sent = response.sentRequestAtMillis
        val received = response.receivedResponseAtMillis
        val ahead = body.now + (received - sent) / 2 - received
        val range = FestivalZone.all.first().first..FestivalZone.all.last().first
        NetworkTime(
            ahead + System.currentTimeMillis() - SystemClock.elapsedRealtime(), body.offset?.takeIf { it in range },
            if (body.video is JsonNull) null
            else attempt { json.decodeFromJsonElement<MidnightVideo>(body.video) }.getOrDefault(MidnightVideo.Default)
        )
    }
}
