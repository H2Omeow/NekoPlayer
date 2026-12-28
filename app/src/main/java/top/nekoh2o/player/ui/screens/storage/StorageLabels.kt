package top.nekoh2o.player.ui.screens.storage

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Article
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.AudioFile
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.LibraryMusic
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.SystemUpdateAlt
import androidx.compose.material.icons.outlined.Wallpaper
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import java.util.Calendar
import java.util.concurrent.TimeUnit
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.data.storage.StorageItem
import top.nekoh2o.player.data.storage.StorageKind
import top.nekoh2o.player.data.storage.StorageOrder
import top.nekoh2o.player.data.storage.StorageRule
import top.nekoh2o.player.i18n.NekoI18n.tr

internal fun kindLabel(kind: StorageKind) = when (kind) {
    StorageKind.MUSIC -> tr("音乐缓存")
    StorageKind.WALLPAPER -> tr("壁纸缓存")
    StorageKind.DOWNLOAD -> tr("下载的文件")
    StorageKind.OTHER -> tr("其他缓存")
    StorageKind.ACCOUNT -> tr("账户信息")
    StorageKind.APP -> tr("软件本体")
}

/** 分段条的颜色，和桌面端深色的那套一样：按这个顺序排时相邻两段连色觉不同的人也分得开。 */
internal val StorageKind.color: Color
    get() = when (this) {
        StorageKind.MUSIC -> Color(0xff338ced)
        StorageKind.WALLPAPER -> Color(0xffe76624)
        StorageKind.DOWNLOAD -> Color(0xff00a888)
        StorageKind.OTHER -> Color(0xffd28e05)
        StorageKind.ACCOUNT -> Color(0xffe24d8b)
        StorageKind.APP -> Color(0xff0aac23)
    }

internal fun kindIcon(kind: StorageKind): ImageVector = when (kind) {
    StorageKind.MUSIC -> Icons.Outlined.MusicNote
    StorageKind.WALLPAPER -> Icons.Outlined.Wallpaper
    StorageKind.DOWNLOAD -> Icons.Outlined.Download
    StorageKind.OTHER -> Icons.Outlined.Folder
    StorageKind.ACCOUNT -> Icons.Outlined.Person
    StorageKind.APP -> Icons.Outlined.Apps
}

internal fun itemIcon(item: StorageItem): ImageVector = when {
    item.kind == StorageKind.DOWNLOAD -> when (item.title.substringAfterLast('.', "").lowercase()) {
        "mp4", "mkv", "webm", "mov" -> Icons.Outlined.Movie
        "mp3", "flac", "m4a", "wav", "ogg" -> Icons.Outlined.AudioFile
        "jpg", "jpeg", "png", "gif", "webp" -> Icons.Outlined.Image
        else -> if (item.id.startsWith("video:")) Icons.Outlined.Movie else Icons.AutoMirrored.Outlined.InsertDriveFile
    }
    item.id == "covers" -> Icons.Outlined.Image
    item.id == "updates" -> Icons.Outlined.SystemUpdateAlt
    item.id == "logs" -> Icons.AutoMirrored.Outlined.Article
    item.id == "web" -> Icons.Outlined.Public
    item.id == "data" -> Icons.Outlined.LibraryMusic
    else -> kindIcon(item.kind)
}

/** 删掉以后会失去什么。 */
internal fun lossLabel(kind: StorageKind) = when (kind) {
    StorageKind.MUSIC -> tr("没网时这些歌就听不了了，再听会重新缓存。")
    StorageKind.WALLPAPER -> tr("再用到时会重新下载，正在用的这张会留下。")
    StorageKind.DOWNLOAD -> tr("文件会从设备上删掉，没网时用不了，要再用得重新下载。")
    else -> tr("都是软件自己存的，删了不影响使用。")
}

/** 退出这个登录会失去什么。 */
internal fun accountLossLabel(id: String) = when (id) {
    "site" -> tr("云同步、云存储和社区会用不了，已经同步到云端的不会丢。")
    "bili" -> tr("只能看低清晰度，也看不到收藏夹、历史记录和关注。")
    else -> tr("会员歌曲和高音质会放不了，要重新登录才行。")
}

internal fun limitLabel(bytes: Long) = if (bytes <= 0) tr("不限") else formatBytes(bytes)

internal fun orderLabel(order: StorageOrder) = when (order) {
    StorageOrder.LEAST_USED -> tr("用得最少的")
    StorageOrder.LARGEST -> tr("最大的")
}

internal fun idleLabel(days: Int) = if (days <= 0) tr("不删") else tr("{count} 天没用过", "count" to days)

/** 一句话说清这一类现在怎么自动清理。 */
internal fun ruleLabel(rule: StorageRule): String = listOfNotNull(
    if (rule.limit > 0) tr("最多 {size}", "size" to formatBytes(rule.limit)) else null,
    if (rule.idleDays > 0) tr("{count} 天没用过就删", "count" to rule.idleDays) else null
).joinToString(" · ").ifEmpty { tr("不自动清理") }

internal fun dayLabel(time: Long, now: Long): String {
    fun day(at: Long) = Calendar.getInstance().run {
        timeInMillis = at
        TimeUnit.MILLISECONDS.toDays(at + timeZone.getOffset(at))
    }
    val days = (day(now) - day(time)).toInt()
    return when {
        days <= 0 -> tr("今天")
        days == 1 -> tr("昨天")
        days < 60 -> tr("{count} 天前", "count" to days)
        days < 730 -> tr("{count} 个月前", "count" to days / 30)
        else -> tr("{count} 年前", "count" to days / 365)
    }
}

/** 「12MB · 用过 3 次 · 上次用到：昨天」 */
internal fun usageLabel(item: StorageItem, now: Long): String = listOfNotNull(
    formatBytes(item.size),
    if (item.uses > 0) tr("用过 {count} 次", "count" to item.uses) else null,
    if (item.used <= 0) null else dayLabel(item.used, now).let {
        if (item.uses > 0) tr("上次用到：{time}", "time" to it) else tr("{time}存的", "time" to it)
    }
).joinToString(" · ")

internal fun busyLabel(item: StorageItem) = when {
    item.kind == StorageKind.WALLPAPER || item.kind == StorageKind.OTHER -> tr("正在用")
    item.kind == StorageKind.DOWNLOAD && item.path == null -> tr("正在下载")
    else -> tr("正在播放")
}
