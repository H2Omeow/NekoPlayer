package top.nekoh2o.player.data.festival

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import top.nekoh2o.player.data.model.Song

/** 抽到的一签，[day] 当天不会变。 */
@Serializable
data class NewYearLot(
    /** 当地哪一天抽的，如 2027-01-01。 */
    val day: String,
    val level: String,
    val line: String,
    /** 收藏和播放记录都是空的时候没有。 */
    val song: Song? = null
)

/** 过节要记住的事。 */
class FestivalStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("festival", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    /** 选好的零点放什么。 */
    var plan: MidnightPlan?
        get() = read("plan")
        set(value) = write("plan", value?.let { json.encodeToString(it) })

    var lot: NewYearLot?
        get() = read("lot")
        set(value) = write("lot", value?.let { json.encodeToString(it) })

    /** 已经放过哪一年的跨年烟花。 */
    var celebratedYear: Int
        get() = prefs.getInt("celebrated", 0)
        set(value) = prefs.edit().putInt("celebrated", value).apply()

    /** 已经弹过哪一年的红包，拆没拆都算。 */
    var envelopeShown: Int
        get() = prefs.getInt("envelope_shown", 0)
        set(value) = prefs.edit().putInt("envelope_shown", value).apply()

    var envelopeOpened: Int
        get() = prefs.getInt("envelope_opened", 0)
        set(value) = prefs.edit().putInt("envelope_opened", value).apply()

    private inline fun <reified T> read(key: String): T? =
        prefs.getString(key, null)?.let { runCatching { json.decodeFromString<T>(it) }.getOrNull() }

    private fun write(key: String, value: String?) = prefs.edit().putString(key, value).apply()
}
