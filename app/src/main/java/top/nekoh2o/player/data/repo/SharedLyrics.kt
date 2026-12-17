package top.nekoh2o.player.data.repo

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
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

/** 别人（或自己）修正过、存在本站的歌词。[private] 是只同步到自己账号的，别人看不到。 */
data class SharedLyric(val lines: List<LyricLine>, val userName: String, val owned: Boolean, val private: Boolean = false)

/** 本站的共享歌词：按视频存，服务端见 `deploy/shared-lyrics.mjs`。 */
class SharedLyrics(
    private val base: String = ApiFactory.BASE,
    private val client: () -> OkHttpClient = ApiFactory::client
) {
    /** 先用同步在自己账号里的，没有再用共享的；都没有时是 null。 */
    suspend fun get(song: Song): SharedLyric? = call(song, "GET").let { mine(it) ?: parse(it["lyric"]) }

    suspend fun save(song: Song, text: LyricFormat.Text): SharedLyric? = parse(call(song, "PUT", text)["lyric"])

    /** 只存进自己的账号。走单独的地址：本站没更新时会报错，不会被当成共享。 */
    suspend fun saveMine(song: Song, text: LyricFormat.Text): SharedLyric? = mine(call(song, "PUT", text, MINE))

    suspend fun removeMine(song: Song) { call(song, "DELETE", path = MINE) }

    /** 撤回自己的修正；返回退回到的上一份，没有就是 null。 */
    suspend fun withdraw(song: Song): SharedLyric? = parse(call(song, "DELETE")["lyric"])

    private suspend fun call(song: Song, method: String, text: LyricFormat.Text? = null, path: String = SHARED): JsonObject {
        val (bvid, page) = BiliMusic.parse(song) ?: throw IOException(tr("这首歌缺少 B 站视频编号"))
        val video = BiliMusic.mediaId(bvid, page)
        val url = "$base$path".toHttpUrl().newBuilder()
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
                val field = if (path == MINE) "mine" else "lyric"
                if (root == null || field !in root && response.isSuccessful) {
                    throw IOException(if (path == MINE) tr("本站还没有开放歌词同步") else tr("本站还没有开放歌词共享"))
                }
                if (!response.isSuccessful || root.text("code") != "0") throw IOException(root.text("msg").ifBlank { tr("本站请求失败") })
                root
            }
        }
    }

    private fun mine(root: JsonObject): SharedLyric? = parse(root["mine"])?.copy(owned = true, private = true)

    private fun parse(element: JsonElement?): SharedLyric? {
        val node = element ?: return null
        val lines = LyricFormat.decode(LyricFormat.Text(node.text("lyric"), node.text("translation")))
        return if (lines.isEmpty()) null else SharedLyric(lines, node.text("userName"), node.flag("owned"))
    }

    private companion object {
        const val SHARED = "social/lyrics"
        const val MINE = "social/lyrics/mine"
    }
}
