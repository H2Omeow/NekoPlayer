package top.nekoh2o.player.data.store

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import top.nekoh2o.player.data.bilibili.DanmakuStyle
import top.nekoh2o.player.data.bilibili.VideoItem

/** 在本机点过「不感兴趣」的视频、UP 主和评论，新的在后面。 */
@Serializable
data class HiddenVideos(
    val videos: List<String> = emptyList(),
    val ups: List<Long> = emptyList(),
    val comments: List<Long> = emptyList()
) {
    val count: Int get() = videos.size + ups.size + comments.size

    fun hides(item: VideoItem): Boolean = item.bvid in videos || (item.upMid != 0L && item.upMid in ups)
}

/** 视频页的小块本机记录：不想看的，和上次发弹幕用的样式。 */
class VideoLocalStore private constructor(context: Context) {
    private val prefs = context.getSharedPreferences("video_local", Context.MODE_PRIVATE)

    private val _hidden = MutableStateFlow(
        runCatching { StoredJson.decodeFromString(HiddenVideos.serializer(), prefs.getString(HIDDEN, null)!!) }.getOrDefault(HiddenVideos())
    )
    val hidden: StateFlow<HiddenVideos> = _hidden.asStateFlow()

    private val _style = MutableStateFlow(
        runCatching { StoredJson.decodeFromString(DanmakuStyle.serializer(), prefs.getString(STYLE, null)!!).normalized() }.getOrDefault(DanmakuStyle())
    )
    val danmakuStyle: StateFlow<DanmakuStyle> = _style.asStateFlow()

    fun hideVideo(bvid: String) = change { it.copy(videos = it.videos.plusNew(bvid)) }
    fun hideUp(mid: Long) = change { it.copy(ups = it.ups.plusNew(mid)) }
    fun hideComment(rpid: Long) = change { it.copy(comments = it.comments.plusNew(rpid)) }
    fun clearHidden() = change { HiddenVideos() }

    fun saveDanmakuStyle(style: DanmakuStyle) {
        _style.value = style.normalized()
        prefs.edit().putString(STYLE, StoredJson.encodeToString(DanmakuStyle.serializer(), _style.value)).apply()
    }

    private fun change(edit: (HiddenVideos) -> HiddenVideos) {
        val next = edit(_hidden.value)
        _hidden.value = next
        prefs.edit().putString(HIDDEN, StoredJson.encodeToString(HiddenVideos.serializer(), next)).apply()
    }

    /** 太久以前的丢掉，免得越攒越多。 */
    private fun <T> List<T>.plusNew(value: T): List<T> = (this - value + value).takeLast(LIMIT)

    companion object {
        private const val HIDDEN = "hidden"
        private const val STYLE = "danmaku_style"
        internal const val LIMIT = 2000

        @Volatile private var shared: VideoLocalStore? = null

        fun get(context: Context): VideoLocalStore =
            shared ?: synchronized(this) { shared ?: VideoLocalStore(context.applicationContext).also { shared = it } }

        internal fun fresh(context: Context) = VideoLocalStore(context.applicationContext)
    }
}
