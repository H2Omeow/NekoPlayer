package top.nekoh2o.player.data.repo

import kotlinx.serialization.json.JsonObject
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.data.net.items
import top.nekoh2o.player.data.net.number
import top.nekoh2o.player.data.net.obj
import top.nekoh2o.player.data.net.text
import top.nekoh2o.player.data.plugins.validPluginUrl
import java.io.IOException

data class MusicVideo(val id: String, val title: String, val artist: String,
    val artwork: String? = null, val source: String = "netease")

data class MvPage(val videos: List<MusicVideo>, val hasMore: Boolean)

/** 音乐视频：网易云、酷狗直接问平台要，B 站的点开进视频页。 */
class MvRepository(private val kugou: KugouRepository = KugouRepository()) {
    suspend fun search(source: String, keyword: String, page: Int = 1): MvPage = when (source) {
        BiliMusic.SOURCE -> BiliClient().search(keyword, page = page).let { found ->
            MvPage(found.items.map { MusicVideo(it.bvid, it.title, it.upName, it.cover, source) }, found.hasMore && found.items.isNotEmpty())
        }
        "kugou" -> kugouPage(kugou.searchMv(keyword, page), page)
        else -> {
            ApiFactory.awaitReady()
            neteasePage(ApiFactory.nativeMusic.get("search", mapOf(
                "keywords" to keyword, "type" to "1004", "limit" to "$PAGE", "offset" to "${(page - 1) * PAGE}"
            )), page)
        }
    }

    suspend fun url(video: MusicVideo): String? = when (video.source) {
        "kugou" -> kugouUrl(kugou.mvAddress(video.id))
        else -> {
            ApiFactory.awaitReady()
            ApiFactory.nativeMusic.get("mv/url", mapOf("id" to video.id, "r" to "1080")).obj("data").text("url")
        }
    }?.takeIf(::validPluginUrl)

    companion object {
        /** 有音乐视频可搜的来源。 */
        val sources = listOf("netease", "kugou", BiliMusic.SOURCE)
        private const val PAGE = 30

        internal fun neteasePage(body: JsonObject, page: Int): MvPage {
            if (body.text("code") != "200") throw IOException(body.text("message", "msg"))
            val result = body.obj("result")
            return page(result.items("mvs").map {
                MusicVideo(it.text("id"), it.text("name"), it.text("artistName"), it.text("cover", "imgurl16v9", "imgurl").ifBlank { null })
            }, result.number("mvCount"), page)
        }

        internal fun kugouPage(data: JsonObject, page: Int): MvPage = page(data.items("lists").map {
            MusicVideo(it.text("MvHash").lowercase(), plain(it.text("MvName")), plain(it.text("SingerName")), kugouCover(it.text("Pic")), "kugou")
        }, data.number("total"), page)

        internal fun kugouUrl(data: JsonObject): String? =
            data.values.filterIsInstance<JsonObject>().map { it.text("downurl") }.firstOrNull { it.isNotBlank() }

        private fun page(videos: List<MusicVideo>, total: Long, page: Int) =
            MvPage(videos.filter { it.id.isNotBlank() && it.title.isNotBlank() }, videos.isNotEmpty() && page * PAGE < total)

        /** 酷狗会用标签标出搜中的字。 */
        private fun plain(value: String) = value.replace(Regex("<[^>]+>"), "")

        /** 酷狗只给文件名，前 8 位是日期，也是目录名。 */
        private fun kugouCover(name: String): String? =
            if (Regex("""\d{8}\w*\.\w+""").matches(name)) "https://imge.kugou.com/mvhdpic/480/${name.take(8)}/$name" else null
    }
}
