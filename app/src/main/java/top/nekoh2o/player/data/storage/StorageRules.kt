package top.nekoh2o.player.data.storage

import kotlinx.serialization.Serializable
import top.nekoh2o.player.data.model.Song

/** 占地方的东西分成这几类。前四类能设自动清理。 */
enum class StorageKind {
    MUSIC, WALLPAPER, DOWNLOAD, OTHER, ACCOUNT, APP;

    val cleanable: Boolean get() = this <= OTHER
}

enum class StorageOrder { LEAST_USED, LARGEST }

/** 一类东西什么时候自动删、先删哪些。 */
@Serializable
data class StorageRule(
    /** 超过多少字节就删到这个数以内；0 是不限。 */
    val limit: Long = 0,
    val order: StorageOrder = StorageOrder.LEAST_USED,
    /** 多少天没用过就删；0 是不删。 */
    val idleDays: Int = 0
) {
    val active: Boolean get() = limit > 0 || idleDays > 0
}

const val STORAGE_MEGABYTE = 1024L * 1024

/** 音乐缓存一直以来就是最多 2 GB。 */
val DefaultStorageRules = mapOf(
    StorageKind.MUSIC to StorageRule(limit = 2048 * STORAGE_MEGABYTE),
    StorageKind.WALLPAPER to StorageRule(limit = 200 * STORAGE_MEGABYTE)
)

/** 能单独看、单独删的一项：一首歌、一张壁纸、一个文件、一个登录。 */
data class StorageItem(
    val kind: StorageKind,
    val id: String,
    val title: String,
    val size: Long,
    val detail: String = "",
    /** 最近一次用到的时间（毫秒）；没用过就是存下来的时间，0 是不知道。 */
    val used: Long = 0,
    val uses: Int = 0,
    /** 自动清理不动它。 */
    val kept: Boolean = false,
    /** 正在播放、正在当背景或者正在下，这时不能删。 */
    val inUse: Boolean = false,
    /** 只有本机这一份，删了找不回来：不自动删，不算进上限，清空也跳过，只能一项一项地删。 */
    val onlyCopy: Boolean = false,
    /** 封面地址。 */
    val image: String? = null,
    /** 本机上的文件：路径或 content 地址。 */
    val path: String? = null,
    val song: Song? = null,
    /** 架子自己认得的原物，删的时候用。 */
    val source: Any? = null
)

fun storageSize(items: Iterable<StorageItem>): Long = items.sumOf { it.size }

private const val DAY_MS = 24 * 3600 * 1000L

/**
 * 按 [rule] 现在该删哪些。保留的和正在用的从不在内，但它们占的地方照样算进总量。
 *
 * 一天内用过的排在最后：刚存下来的只用过一次，不这样新歌总是第一个被删。刚下载好的文件则完全不动，
 * 不能让人等了半天，下完就没了。和桌面端 `storage_rules.dart` 是同一套规则，改动时两边一起改。
 */
fun cleanupPlan(items: List<StorageItem>, rule: StorageRule, now: Long): List<StorageItem> {
    val fresh = now - DAY_MS
    val free = items.filter {
        !it.kept && !it.inUse && !it.onlyCopy && it.size > 0 && !(it.kind == StorageKind.DOWNLOAD && it.used > fresh)
    }
    val deadline = now - rule.idleDays * DAY_MS
    val (idle, rest) = free.partition { rule.idleDays > 0 && it.used in 1 until deadline }
    var total = storageSize(items.filter { !it.onlyCopy }) - storageSize(idle)
    if (rule.limit <= 0 || total <= rule.limit) return idle
    val first: Comparator<StorageItem> = when (rule.order) {
        StorageOrder.LARGEST -> compareByDescending { it.size }
        StorageOrder.LEAST_USED -> compareBy { it.uses }
    }
    val order = compareBy<StorageItem> { it.used > fresh }.then(first).thenBy { it.used }
    val plan = idle.toMutableList()
    for (item in rest.sortedWith(order)) {
        if (total <= rule.limit) break
        plan += item
        total -= item.size
    }
    return plan
}
