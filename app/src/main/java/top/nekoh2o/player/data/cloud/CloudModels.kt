package top.nekoh2o.player.data.cloud

import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

internal fun JsonObject.text(key: String): String =
    (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content.orEmpty()

internal fun JsonObject.long(key: String): Long = text(key).let { it.toLongOrNull() ?: it.toDoubleOrNull()?.toLong() ?: 0L }
internal fun JsonObject.int(key: String): Int = long(key).toInt()
internal fun JsonObject.flag(key: String): Boolean = text(key) == "true"
internal fun JsonObject.child(key: String): JsonObject = this[key] as? JsonObject ?: JsonObject(emptyMap())
internal fun JsonElement?.objects(): List<JsonObject> = (this as? JsonArray)?.filterIsInstance<JsonObject>().orEmpty()

data class CloudFile(
    val id: String,
    val name: String,
    val size: Long,
    val category: String,
    val createdAt: Long,
    /** 正在公开时是它在公开文件库里的编号。 */
    val publicId: String = "",
    /** 转存来的文件：从哪里存的，public 或 wallpaper；自己传的为空。 */
    val savedFrom: String = "",
    /** 缩略图的地址，没有时为空。 */
    val thumb: String = ""
) {
    constructor(json: JsonObject) : this(
        json.text("id"), json.text("name"), json.long("size"), json.text("category"), json.long("created_at"),
        json.text("public_id"), json.text("source_via"), cloudThumbUrl(json.text("thumb"))
    )
}

private val THUMB_PATH = Regex("/cloud/thumb/[A-Za-z0-9_-]{16,40}")

/** 只收本站缩略图的路径，别的地址一律不要。 */
internal fun cloudThumbUrl(path: String): String = if (THUMB_PATH.matches(path)) CloudApi.base + path else ""

/** 用户自己新建的分类还在等审核，或者没通过；[reason] 是没通过的原因。 */
data class NewCategory(val name: String, val refused: Boolean = false, val reason: String = "") {
    companion object {
        fun of(json: JsonObject?): NewCategory? =
            json?.text("name")?.takeIf { it.isNotEmpty() }?.let { NewCategory(it, json.text("state") == "rejected", json.text("reason")) }
    }
}

/** 今天还能新建几个分类；服务器还不支持新建，或者关掉了，就是 null。 */
data class NewCategoryQuota(val left: Int, val maxName: Int = 12) {
    companion object {
        fun of(json: JsonObject?): NewCategoryQuota? =
            json?.takeIf { it.int("limit") > 0 }?.let { NewCategoryQuota(it.int("left"), it.int("maxName").takeIf { max -> max > 0 } ?: 12) }
    }
}

/** 选好的分类：现有的看 [id]，要新建的看 [newName]，[parent] 是放在哪个大类下面。 */
data class CategoryChoice(val id: String = "", val newName: String = "", val parent: String = "")

data class CloudTier(
    val id: String,
    val label: String,
    /** 原样的价格数字，例如 7.99。 */
    val price: String,
    val storageBytes: Long,
    val fiveBytes: Long,
    val weekBytes: Long,
    /** 每隔多少天送一张每周重置卡，0 表示不送。 */
    val weekCardDays: Int = 0,
    /** 数字的来历，例如「= 免费 × 3.25」。 */
    val storageNote: String = "",
    val trafficNote: String = "",
    val expiresAt: Long = 0,
    /** 单个视频、图片、音乐、自定义文件的大小上限，0 表示不限；服务器没给时为空。 */
    val fileLimits: List<Long>? = null,
    /** 打折前的价格，没打折时为空。 */
    val originalPrice: String = ""
) {
    val free: Boolean get() = id == "free"

    constructor(id: String, json: JsonObject) : this(
        id, json.text("label").ifEmpty { id }, json.text("price"), json.long("storageBytes"), json.long("fiveBytes"),
        if ("weekBytes" in json) json.long("weekBytes") else json.long("trafficBytes"), json.int("weekCardDays"),
        json.child("notes").text("storage"), json.child("notes").text("traffic"), json.long("expiresAt"),
        LIMIT_KEYS.takeIf { keys -> keys.all { it in json } }?.map(json::long),
        json.text("originalPrice").takeIf { it != json.text("price") }.orEmpty()
    )

    private companion object {
        val LIMIT_KEYS = listOf("maxVideo", "maxImage", "maxAudio", "maxCustom")
    }
}

/** 正在进行的打折活动：[percent] 是付原价的百分之几，80 就是 8 折；[until] 是结束时间，没写时为 0。 */
data class CloudDiscount(val name: String, val percent: Double, val until: Long) {
    /** 中文写「8 折」，别的语言写便宜了多少。 */
    val label: String get() =
        if (NekoI18n.currentLocale().language == "zh") tr("{fold} 折", "fold" to number(percent / 10))
        else tr("便宜 {off}%", "off" to number(100 - percent))

    private fun number(value: Double) = "%.1f".format(Locale.ROOT, value).removeSuffix(".0")
}

/** 除免费以外的档位和正在进行的活动。 */
data class CloudPricing(val tiers: List<CloudTier>, val discount: CloudDiscount? = null) {
    constructor(json: JsonObject) : this(
        json.child("tiers").entries.filter { it.key != "free" }
            .mapNotNull { (id, value) -> (value as? JsonObject)?.let { CloudTier(id, it) } },
        json.child("discount").let { CloudDiscount(it.text("name"), it.text("percent").toDoubleOrNull() ?: 0.0, it.long("until")) }
            .takeIf { it.name.isNotEmpty() && it.percent > 0 && it.percent < 100 }
    )
}

data class CloudMeter(val used: Long, val limit: Long, val resetAt: Long = 0) {
    constructor(json: JsonObject) : this(json.long("used"), json.long("limit"), json.long("resetAt"))

    val fraction: Float get() = if (limit > 0) (used.toFloat() / limit).coerceIn(0f, 1f) else 0f
    val full: Boolean get() = limit in 1..used
}

/** 每日、每周任务的进度。[weekNeed] 是 0 说明服务器还没有每周任务。 */
data class CloudTasks(
    val checkedIn: Boolean = false,
    val transferred: Boolean = false,
    val listenSeconds: Int = 0,
    val listenNeed: Int = 0,
    val todayDone: Boolean = false,
    val points: Int = 0,
    val weekNeed: Int = 0,
    val weekDone: Boolean = false,
    /** 靠邀请提前进了下一周。 */
    val ahead: Boolean = false,
    val weekEndsAt: Long = 0,
    val weeks: Int = 0,
    val weeksNeed: Int = 0,
    val hidden: Boolean = false,
    val inviteCode: String = "",
    val invited: Int = 0,
    /** 邀请成功、还在排队生效的人数。 */
    val waiting: Int = 0,
    val canEnterInvite: Boolean = false
) {
    constructor(json: JsonObject) : this(
        checkedIn = json.flag("checkin"),
        transferred = json.flag("transfer"),
        listenSeconds = json.child("listen").int("seconds"),
        listenNeed = json.child("listen").int("need"),
        todayDone = json.child("today").flag("done"),
        points = json.child("week").int("points"),
        weekNeed = json.child("week").int("need"),
        weekDone = json.child("week").flag("done"),
        ahead = json.child("week").flag("ahead"),
        weekEndsAt = json.child("week").long("endsAt"),
        weeks = json.child("weeks").int("count"),
        weeksNeed = json.child("weeks").int("need"),
        hidden = json.flag("hidden"),
        inviteCode = json.child("invite").text("code"),
        invited = json.child("invite").int("count"),
        waiting = json.child("invite").int("waiting"),
        canEnterInvite = json.child("invite").flag("canEnter")
    )

    val listened: Boolean get() = listenNeed in 1..listenSeconds
}

/** 活动送的一张重置卡：[kind] 是 five 或 week，[source] 如 gift:newyear2027。 */
data class CloudGift(val kind: String, val source: String)

/** 账号当前的额度、重置卡和任务。 */
data class CloudState(
    val tier: CloudTier,
    val storage: CloudMeter,
    val files: Int,
    val fileLimit: Int,
    val five: CloudMeter,
    val extra: CloudMeter,
    val week: CloudMeter,
    val available: Long,
    val sitePaused: Boolean,
    val borrowMax: Int,
    val borrowBytes: Long,
    val borrowHours: Int,
    val borrowDays: Int,
    val fiveCards: Int,
    val weekCards: Int,
    val tasks: CloudTasks,
    /** 手里活动送的重置卡。 */
    val gifts: List<CloudGift> = emptyList(),
    /** 领过哪些节日的礼物，如 newyear2027，卡用掉了也在里面；老服务器不说，是 null。 */
    val received: List<String>? = null
) {
    constructor(json: JsonObject) : this(
        tier = json.child("tier").let { CloudTier(it.text("id").ifEmpty { "free" }, it) },
        storage = CloudMeter(json.child("storage")),
        files = json.child("storage").int("files"),
        fileLimit = json.child("storage").int("fileLimit"),
        five = CloudMeter(json.child("five")),
        extra = CloudMeter(json.child("extra")),
        week = CloudMeter(json.child("week")),
        available = json.long("available"),
        sitePaused = json.flag("sitePaused"),
        borrowMax = json.child("borrow").int("max"),
        borrowBytes = json.child("borrow").long("bytes"),
        borrowHours = json.child("borrow").int("hours"),
        borrowDays = json.child("borrow").int("days"),
        fiveCards = json.child("cards").int("five"),
        weekCards = json.child("cards").int("week"),
        tasks = CloudTasks(json.child("tasks")),
        gifts = json.child("cards")["items"].objects().map { CloudGift(it.text("kind"), it.text("source")) }
            .filter { it.source.startsWith("gift:") },
        received = (json.child("cards")["gifts"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.content }
    )
}

data class CloudShare(
    val token: String,
    val name: String,
    val direct: Boolean,
    val url: String,
    val downloads: Int,
    val maxDownloads: Int,
    val expiresAt: Long
)

/** 云端的一张壁纸。[fileId] 只有自己传的才有，别人分享来的是空的。 */
data class CloudWallpaper(
    val id: String = "",
    val fileId: String = "",
    val name: String = "",
    val size: Long = 0,
    val video: Boolean = false,
    val width: Int = 0,
    val height: Int = 0,
    val duration: Long = 0,
    val thumb: String = "",
    /** 自己传的，正在分享。 */
    val shared: Boolean = false,
    /** 分享时选的分类，没分类是空的。 */
    val label: String = "",
    val labelId: Int = 0,
    val newLabel: NewCategory? = null
) {
    constructor(json: JsonObject) : this(
        json.text("id"), json.text("fileId"), json.text("name"), json.long("size"), json.text("kind") == "video",
        json.int("width"), json.int("height"), json.long("duration"), json.text("thumb"), json.flag("shared"),
        // 打开分享时只有名字
        json.child("label").text("name").ifEmpty { json.text("label") }, json.child("label").int("id"), NewCategory.of(json["newLabel"] as? JsonObject)
    )
}

/** 别人分享给我的文件；是壁纸时 [wallpaper] 有值。 */
data class SharedCloudFile(val token: String, val name: String, val size: Long, val wallpaper: CloudWallpaper? = null)

/** 一段下载许可：链接只能取 [start]..[end] 这一段。 */
data class CloudChunk(val url: String, val range: String, val start: Long, val end: Long, val size: Long = 0)

data class CloudNotice(val title: String, val body: String, val createdAt: Long, val read: Boolean)

data class CloudOrder(
    val id: String,
    val tier: String,
    val months: Int,
    val amount: String,
    val status: String,
    val createdAt: Long,
    val hasReceipt: Boolean,
    val rejectReason: String
) {
    constructor(json: JsonObject) : this(
        json.text("id"), json.text("tier"), json.int("months"), json.text("amount"), json.text("status"),
        json.long("created_at"), json.text("receipt_key").isNotEmpty(), json.text("reject_reason")
    )
}

private val SHARE_LINK = Regex("(?:https?://player\\.nekoh2o\\.top/[cds]/|nekoplayer://cloud/)([A-Za-z0-9_-]{8,64})")

/** 从粘贴的文字里找出文件分享链接的口令；不是本站的分享链接时返回 null。 */
fun cloudShareToken(text: String): String? = SHARE_LINK.find(text)?.groupValues?.get(1)

fun cloudCategoryOf(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
    "mp4", "mkv", "webm", "mov", "avi" -> "video"
    "jpg", "jpeg", "png", "gif", "webp", "heic" -> "image"
    "mp3", "flac", "m4a", "wav", "ogg", "opus", "aac" -> "audio"
    else -> "custom"
}

fun formatBytes(bytes: Long, digits: Int = 2): String {
    if (bytes <= 0) return "0B"
    val units = arrayOf("B", "KB", "MB", "GB", "TB")
    var value = bytes.toDouble()
    var index = 0
    while (value >= 1024 && index < units.lastIndex) {
        value /= 1024
        index++
    }
    if (index == 0 || value >= 100) return String.format(Locale.US, "%.0f%s", value, units[index])
    return String.format(Locale.US, "%.${digits}f", value).trimEnd('0').trimEnd('.') + units[index]
}

/** 额度上限用三位小数，Pro 的 1.625GB 才不会显示成 1.63GB。 */
fun formatLimit(bytes: Long): String = formatBytes(bytes, 3)

fun cloudDate(ms: Long): String = if (ms <= 0) "" else SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(ms))

/** 恢复时间：今天只写钟点，别的日子带上日期。 */
fun cloudTime(ms: Long): String {
    if (ms <= 0) return ""
    val now = Calendar.getInstance()
    val then = Calendar.getInstance().apply { timeInMillis = ms }
    val today = now[Calendar.YEAR] == then[Calendar.YEAR] && now[Calendar.DAY_OF_YEAR] == then[Calendar.DAY_OF_YEAR]
    return SimpleDateFormat(if (today) "HH:mm" else "M-dd HH:mm", Locale.US).format(Date(ms))
}
