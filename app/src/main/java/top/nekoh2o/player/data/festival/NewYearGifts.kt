package top.nekoh2o.player.data.festival

import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudGift
import top.nekoh2o.player.data.cloud.CloudState
import top.nekoh2o.player.data.model.Song
import kotlin.random.Random

/** 红包里的一份礼物到手没有。 */
enum class GiftStatus {
    /** 还在问服务器。 */
    ASKING,
    ARRIVED,

    /** 送到过，已经用掉了。 */
    USED,

    /** 没登录。 */
    LOGIN,

    /** 登录了，还没开通云存储。 */
    CLOUD,

    /** 还没有送到。 */
    MISSING,

    /** 手里没有，老服务器不说是用掉了还是没送到。 */
    GONE,

    /** 没问到。 */
    UNKNOWN
}

/** 元旦红包里的三份礼物。以服务器返回的为准，没到手的不说到手。 */
data class NewYearGifts(val frame: GiftStatus, val five: GiftStatus, val week: GiftStatus) {
    companion object {
        /** [frames]、[cloud] 还没有回答时是 null。 */
        fun of(year: Int, loggedIn: Boolean, frames: List<String>?, cloud: Result<CloudState>?): NewYearGifts {
            val name = "newyear$year"
            fun card(kind: String) = when {
                !loggedIn -> GiftStatus.LOGIN
                cloud == null -> GiftStatus.ASKING
                else -> cloud.fold(
                    {
                        when {
                            CloudGift(kind, "gift:$name") in it.gifts -> GiftStatus.ARRIVED
                            it.received == null -> GiftStatus.GONE
                            name in it.received -> GiftStatus.USED
                            else -> GiftStatus.MISSING
                        }
                    },
                    { if ((it as? CloudApi.CloudException)?.needSkland == true) GiftStatus.CLOUD else GiftStatus.UNKNOWN }
                )
            }
            val frame = when {
                !loggedIn -> GiftStatus.LOGIN
                frames == null -> GiftStatus.ASKING
                name in frames -> GiftStatus.ARRIVED
                else -> GiftStatus.MISSING
            }
            return NewYearGifts(frame, card("five"), card("week"))
        }
    }
}

/** 新年歌签。 */
object NewYearLots {
    internal val all = listOf(
        "上上签" to "宜单曲循环，忌切歌",
        "上上签" to "今天点的每首歌都好听",
        "上签" to "宜把旧歌重听一遍",
        "上签" to "会遇见一首新的心头好",
        "上签" to "宜开大音量，记得关门",
        "中签" to "宜早睡，睡前只听三首",
        "中签" to "歌单该整理了",
        "中签" to "宜跟着唱，跑调也没关系",
        "小签" to "先听完这首再说",
        "小签" to "耳机记得充电"
    )

    /** 从收藏里抽一首，没有收藏就从最近播放里抽。 */
    fun draw(day: String, favorites: List<Song>, history: List<Song>, random: Random = Random): NewYearLot {
        val (level, line) = all.random(random)
        return NewYearLot(day, level, line, favorites.ifEmpty { history }.randomOrNull(random))
    }
}
