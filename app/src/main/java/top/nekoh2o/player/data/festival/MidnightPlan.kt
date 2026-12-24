package top.nekoh2o.player.data.festival

import kotlinx.serialization.Serializable
import top.nekoh2o.player.data.model.Song

/** 推荐在零点看的视频：放到 [at] 毫秒时正好唱到「恭喜」。 */
@Serializable
data class MidnightVideo(val bvid: String, val title: String, val artist: String, val at: Long) {
    companion object {
        /** 服务器没说、还没问到时用的。 */
        val Default = MidnightVideo("BV1ad4y1V7wb", "恭喜发财", "刘德华", 25_400)
    }
}

/** 零点那一刻要放什么：推荐的视频（[song] 是 null），或者自己选的歌和其中一句。 */
@Serializable
data class MidnightPlan(
    /** 迎接的是哪一年，过了就作废。 */
    val year: Int,
    val song: Song? = null,
    /** 歌放到这一刻正好是零点，毫秒。推荐的视频不看这个，以服务器给的为准。 */
    val at: Long = 0,
    /** 选的那句歌词；没有歌词的是空的。 */
    val line: String = ""
)

/** 踩点的算法。left 是离零点还有多少毫秒，过了零点是负的；at 是零点时该放到哪里。 */
object MidnightTiming {
    /** 现在该放到哪里；还没到开始的时候是负的。 */
    fun position(at: Long, left: Long, speed: Float): Long = at - (left * speed.toDouble()).toLong()

    /** 离该开始放还有多久；已经晚了是负的。 */
    fun untilStart(at: Long, left: Long, speed: Float): Long = left - (at / speed.toDouble()).toLong()

    /** 当地几点几分几秒开始放，如 23:59:34。 */
    fun startsAt(at: Long, speed: Float): String {
        val second = Math.floorMod(DAY_MS - (at / speed.toDouble()).toLong(), DAY_MS) / 1000
        return "%02d:%02d:%02d".format(java.util.Locale.ROOT, second / 3600, second / 60 % 60, second % 60)
    }

    private const val DAY_MS = 86_400_000L
}
