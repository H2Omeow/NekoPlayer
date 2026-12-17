package top.nekoh2o.player.data.repo

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.flag
import top.nekoh2o.player.data.bilibili.text
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.LyricFormat

/** 别人（或自己）修正过、存在本站的歌词。 */
data class SharedLyric(val lines: List<LyricLine>, val userName: String, val owned: Boolean)

/** 本站的共享歌词：按视频存，服务端见 `deploy/shared-lyrics.mjs`。 */
class SharedLyrics(
    private val base: String = ApiFactory.BASE,
    private val client: () -> OkHttpClient = ApiFactory::client
) {
    /** 没人修正过时是 null。 */
    suspend fun get(song: Song): SharedLyric? = parse(call(song, "GET"))

    suspend fun save(song: Song, text: LyricFormat.Text): SharedLyric? = parse(call(song, "PUT", text))

    /** 撤回自己的修正；返回退回到的上一份，没有就是 null。 */
    suspend fun withdraw(song: Song): SharedLyric? = parse(call(song, "DELETE"))

    private suspend fun call(song: Song, method: String, text: LyricFormat.Text? = null): JsonElement {
        val (bvid, page) = BiliMusic.parse(song) ?: throw IOException(tr("这首歌缺少 B 站视频编号"))
        val video = BiliMusic.mediaId(bvid, page)
        val url = "${base}social/lyrics".toHttpUrl().newBuilder()
        val body = text?.let {
            buildJsonObject { put("video", video); put("lyric", it.lyric); put("translation", it.translation) }
                .toString().toRequestBody("application/json".toMediaType())
        }
        if (body == null) url.addQueryParameter("video", video)
        val request = Request.Builder().url(url.build()).method(method, body).build()
        // 读取放在播放的路上，本站慢的时候不能一直等
        val call = client().newBuilder().callTimeout(if (method == "GET") 4 else 15, TimeUnit.SECONDS).build().newCall(request)
        return runInterruptible(Dispatchers.IO) {
            call.execute().use { response ->
                val root = runCatching { Json.parseToJsonElement(response.body?.string().orEmpty()) as? JsonObject }.getOrNull()
                if (root == null || "lyric" !in root && response.isSuccessful) throw IOException(tr("本站还没有开放歌词共享"))
                if (!response.isSuccessful || root.text("code") != "0") throw IOException(root.text("msg").ifBlank { tr("本站请求失败") })
                root["lyric"] ?: JsonNull
            }
        }
    }

    private fun parse(node: JsonElement): SharedLyric? {
        val lines = LyricFormat.decode(LyricFormat.Text(node.text("lyric"), node.text("translation")))
        return if (lines.isEmpty()) null else SharedLyric(lines, node.text("userName"), node.flag("owned"))
    }
}
