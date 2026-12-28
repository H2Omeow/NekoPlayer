package top.nekoh2o.player.ui.screens.video

import android.util.LruCache
import top.nekoh2o.player.data.bilibili.BiliOwner
import top.nekoh2o.player.data.bilibili.BiliStat
import top.nekoh2o.player.data.bilibili.VideoDetail
import top.nekoh2o.player.data.bilibili.VideoItem

/** 卡片上已经有的标题、封面、UP 主。点开后详情还没到，播放页先拿这些画出来。 */
internal object VideoPreviews {
    private val items = LruCache<String, VideoItem>(100)

    fun remember(item: VideoItem) {
        if (item.bvid.isNotEmpty()) items.put(item.bvid, item)
    }

    /** 从链接打开的没有卡片，只知道编号。 */
    fun detail(bvid: String): VideoDetail {
        val item = items.get(bvid) ?: VideoItem(bvid = bvid, title = "", cover = "")
        return VideoDetail(
            item = item,
            cid = 0,
            owner = BiliOwner(item.upMid, item.upName, item.upFace),
            stat = BiliStat(view = item.views, danmaku = item.danmakuCount)
        )
    }
}
