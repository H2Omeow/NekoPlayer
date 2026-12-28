package top.nekoh2o.player.data.repo

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.data.plugins.pluginQuality
import top.nekoh2o.player.data.plugins.qualityKey
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.playback.UnplayableSongException
import java.io.IOException
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/** 现在能不能用 Cit。[UNKNOWN] 是还没问过服务器。 */
enum class CitAccess { UNKNOWN, OK, CLOSED, LOGIN, SPONSOR, DOWN }

/** [used] / [limit] 是全站最近一分钟取了几次地址，所有人共用；[limit] 是 0 表示还不知道。 */
data class CitState(
    val access: CitAccess = CitAccess.UNKNOWN,
    val used: Int = 0,
    val limit: Int = 0,
    /** 到这个时刻之前不能再取地址。 */
    val blockedUntil: Long = 0,
    /** 上一首没走成 Cit、改走官方的原因。 */
    val note: String? = null
) {
    fun waitSeconds(now: Long): Int = ((blockedUntil - now).coerceAtLeast(0) + 999).div(1000).toInt()
}

/** 次数用完了。这时不改走官方，也不再去问服务器，等到点再说。 */
class CitBusyException(message: String) : IOException(message)

/** [body] 是空的，说明回来的不是 JSON：服务器还没有这个接口。 */
class CitReply(val status: Int, val body: JsonObject?)

/** Cit 音源：向自己的服务器要播放地址，汽水和咪咕也在那里搜。密钥只在服务器上。 */
class CitSource internal constructor(
    private val token: suspend () -> String,
    private val send: suspend (method: String, path: String, token: String, body: JsonObject?) -> CitReply,
    internal val clock: () -> Long = System::currentTimeMillis
) {
    private val mutableState = MutableStateFlow(CitState())
    val state: StateFlow<CitState> = mutableState

    private class Ready(val key: String, val token: String, val audio: ResolvedAudio, val at: Long)

    /** 播放器拖一下进度、接着缓冲都会重新要地址，几分钟内用同一个，不多算次数。 */
    private val ready = ArrayDeque<Ready>()
    private val broken = HashMap<String, Pair<Int, Long>>()

    /** 问一下能不能用、最近一分钟用了几次。 */
    suspend fun refresh() {
        val who = token()
        val reply = try { send("GET", "/cloud/cit", who, null) }
        catch (e: CancellationException) { throw e } catch (_: Exception) { null }
        if (who != token()) return
        val data = reply?.body?.get("data") as? JsonObject
        val access = when {
            reply == null || reply.status >= 500 -> CitAccess.DOWN
            reply.status == 401 -> CitAccess.LOGIN
            else -> when (data.text("access")) {
                "ok" -> CitAccess.OK
                "login" -> CitAccess.LOGIN
                "sponsor" -> CitAccess.SPONSOR
                "down" -> CitAccess.DOWN
                else -> CitAccess.CLOSED
            }
        }
        mutableState.update { it.copy(access = access).with(data?.get("usage")) }
    }

    /** 在 Cit 上搜汽水、咪咕，也算全站的次数。它只给一页。 */
    suspend fun search(source: String, keyword: String): List<Song> {
        val plat = own.getValue(source)
        val who = token()
        if (who.isEmpty()) fail(CitAccess.LOGIN, tr("Cit 音源需要登录后使用"))
        state.value.waitSeconds(clock()).let { if (it > 0) throw CitBusyException(busyMessage(it)) }
        val data = ask("/cloud/cit/search", who, buildJsonObject { put("plat", plat); put("keyword", keyword) })
        return (data?.get("songs") as? JsonArray).orEmpty().filterIsInstance<JsonObject>().mapNotNull { row ->
            val id = row.text("id")
            val title = row.text("title")
            if (id.isEmpty() || title.isEmpty()) null else songOf(platforms.entries.first { it.value == plat }.key, id, title, row)
        }.distinctBy { it.providerMediaId }
    }

    /** 每首歌只问一次想要的音质，不一个个试：每问一次都算全站的次数。 */
    suspend fun resolve(song: Song, preferred: String, exact: Boolean = false): ResolvedAudio {
        val quality = serverQuality(preferred)
        val key = "${song.source}:${mediaId(song)}:$quality"
        val who = token()
        if (who.isEmpty()) fail(CitAccess.LOGIN, tr("Cit 音源需要登录后使用"))
        val now = clock()
        synchronized(ready) {
            ready.removeAll { now - it.at > KEEP_MS || it.token != who }
            broken.values.removeAll { now - it.second > KEEP_MS }
            ready.lastOrNull { it.key == key }?.let { return it.audio }
            if ((broken[key]?.first ?: 0) > 1) null else Unit
        } ?: fail(null, tr("Cit 给的地址放不了"))
        state.value.waitSeconds(now).let { if (it > 0) throw CitBusyException(busyMessage(it)) }
        val data = ask("/cloud/cit/url", who, buildJsonObject {
            put("plat", platforms.getValue(song.source)); put("id", mediaId(song)); put("quality", quality)
        })
        val url = data.text("url")
        if (!url.startsWith("https://") && !url.startsWith("http://")) fail(null, tr("Cit 暂时用不了，请稍后再试"))
        val got = data.text("quality").ifEmpty { quality }
        if (exact && got != quality) fail(null, tr("没有这种音质"))
        val audio = ResolvedAudio(pluginQuality(got).copy(size = data.number("size")?.toLong() ?: 0), url)
        synchronized(ready) {
            ready.addLast(Ready(key, who, audio, clock()))
            while (ready.size > 8) ready.removeFirst()
        }
        mutableState.update { it.copy(access = CitAccess.OK, note = null) }
        return audio
    }

    /** 问一次服务器，返回 data；没给时说明原因，并记下现在能不能用。 */
    private suspend fun ask(path: String, who: String, question: JsonObject): JsonObject? {
        val reply = try { send("POST", path, who, question) }
        catch (e: CancellationException) { throw e }
        catch (_: Exception) { fail(null, tr("无法连接服务器，请检查网络")) }
        val body = reply.body ?: fail(CitAccess.CLOSED, tr("Cit 音源暂未开放"))
        val data = body["data"] as? JsonObject
        mutableState.update { it.with(data?.get("usage") ?: body["usage"]) }
        val message = body.text("msg").ifEmpty { null }?.let { tr(it) } ?: tr("Cit 暂时用不了，请稍后再试")
        val reason = body.text("reason")
        if (reply.status == 429 && reason == "cit") {
            val seconds = (body.number("retryAfter")?.toInt() ?: 60).coerceIn(1, 600)
            mutableState.update { it.copy(access = CitAccess.OK, blockedUntil = clock() + seconds * 1000L) }
            throw CitBusyException(busyMessage(seconds))
        }
        if (reply.status == 401) fail(CitAccess.LOGIN, message)
        if (reply.status != 200) fail(
            when (reason) {
                "cit_sponsor" -> CitAccess.SPONSOR
                "cit_closed" -> CitAccess.CLOSED
                "cit_down" -> CitAccess.DOWN
                else -> null
            }, message
        )
        return data
    }

    /** 这个地址放不了：下次重新取，连着坏两次就先不走 Cit。 */
    fun reportBroken(url: String) = synchronized(ready) {
        val bad = ready.filter { it.audio.url == url }
        ready.removeAll(bad.toSet())
        for (item in bad) broken[item.key] = (broken[item.key]?.first ?: 0) + 1 to clock()
    }

    /** 这首没走成 Cit，用官方的放了。 */
    fun fellBack(reason: String) = mutableState.update { it.copy(note = reason) }

    /** 次数用完时说还要等几秒，没用完是 null。 */
    fun busyText(): String? = state.value.waitSeconds(clock()).takeIf { it > 0 }?.let(::busyMessage)

    private fun busyMessage(seconds: Int) = tr("现在用 Cit 的人太多，请 {count} 秒后再试", "count" to seconds)

    private fun fail(access: CitAccess?, message: String): Nothing {
        if (access != null) mutableState.update { it.copy(access = access) }
        throw UnplayableSongException(message)
    }

    private fun CitState.with(value: JsonElement?): CitState {
        val usage = value as? JsonObject
        val used = usage.number("used")?.toInt() ?: return this
        val limit = usage.number("limit")?.toInt() ?: return this
        val wait = usage.number("wait")?.toLong() ?: 0
        return copy(used = used, limit = limit, blockedUntil = if (used >= limit && wait > 0) clock() + wait else 0)
    }

    companion object {
        const val VIA = "cit"
        private const val KEEP_MS = 5 * 60_000L

        /** 在官方那里搜、经 Cit 取地址的来源。 */
        private val official = mapOf("cit:wy" to "netease", "cit:kg" to "kugou")

        /** 搜索也要经 Cit 的来源。酷我（kw）多半取不到歌，QQ（tx）搜不出来，等 Cit 那边好了再放进来。 */
        private val own = mapOf("cit:qs" to "qs", "cit:mg" to "mg")
        val sources = official.keys + own.keys

        /** 要用 [search] 来搜的来源。 */
        fun searchesItself(source: String) = source in own
        private val platforms = mapOf(
            "netease" to "wy", "kugou" to "kg",
            "animemusic-kw" to "kw", "animemusic-tx" to "tx", "animemusic-qishui" to "qs",
            "animemusic-mg" to "mg"
        )

        /** 选着 Cit 时，歌实际在哪个平台上搜；别的来源照原样。 */
        fun searchSource(source: String): String = official[source] ?: source

        /** 经 Cit 搜到的歌带上标记。歌还是同一首，收藏、评论、歌词和旧版本都认得。 */
        fun tag(source: String, songs: List<Song>): List<Song> =
            if (source in sources) songs.map { it.copy(via = VIA) } else songs

        /** 只能经 Cit 放的歌，没有官方可换。 */
        fun ownSong(song: Song): Boolean = handles(song) && platforms[song.source] in own.values

        /** 编号照内置音源的算法来，同一首歌两边认得。 */
        private fun songOf(source: String, id: String, title: String, row: JsonObject) = Song(
            ByteBuffer.wrap(MessageDigest.getInstance("SHA-256").digest("$source:$id".toByteArray())).long,
            title, row.text("artist").ifEmpty { tr("未知艺术家") }, row.text("artwork").ifEmpty { null },
            source = source, hash = id, albumId = row.text("album"),
            providerSource = source.removePrefix("animemusic-"), providerMediaId = id, via = VIA
        )

        fun handles(song: Song): Boolean = song.via == VIA && song.source in platforms

        private fun mediaId(song: Song): String = when (song.source) {
            "netease" -> song.id.toString()
            "kugou" -> song.hash
            else -> song.providerMediaId.ifBlank { song.hash }
        }

        /** 设置里的音质和两个平台自己的叫法，换成服务器认的几种。 */
        fun serverQuality(preferred: String): String =
            qualityKey(preferred).takeIf { it in listOf("128k", "192k", "320k", "flac") } ?: "hires"

        /** 反过来，改走官方时要用平台自己的叫法。 */
        fun officialQuality(quality: String): String =
            mapOf("128k" to "standard", "192k" to "higher", "320k" to "exhigh", "flac" to "lossless")[quality] ?: quality

        val qualities get() = listOf("hires", "flac", "320k", "192k", "128k").map(::pluginQuality)

        val shared by lazy {
            CitSource(token = { CookieStore.awaitReady(); CookieStore.appTokenValue() }, send = ::sendToServer)
        }

        private val client by lazy {
            // 不跟着跳转，登录身份只给自己的服务器
            OkHttpClient.Builder().withModernRoots().connectTimeout(10, TimeUnit.SECONDS).callTimeout(20, TimeUnit.SECONDS)
                .followRedirects(false).build()
        }

        private suspend fun sendToServer(method: String, path: String, token: String, body: JsonObject?): CitReply =
            withContext(Dispatchers.IO) {
                val request = Request.Builder().url("https://player.nekoh2o.top$path")
                    .method(method, body?.toString()?.toRequestBody("application/json".toMediaType()))
                if (token.isNotEmpty()) request.header("Authorization", "Bearer $token")
                client.newCall(request.build()).execute().use { response ->
                    val text = response.body?.string().orEmpty()
                    CitReply(response.code, runCatching { Json.parseToJsonElement(text) as? JsonObject }.getOrNull())
                }
            }

        private fun JsonObject?.text(key: String) = (this?.get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()
        private fun JsonObject?.number(key: String) = (this?.get(key) as? JsonPrimitive)?.doubleOrNull
    }
}
