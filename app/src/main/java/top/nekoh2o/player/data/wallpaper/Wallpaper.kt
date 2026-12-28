package top.nekoh2o.player.data.wallpaper

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import top.nekoh2o.player.data.cloud.CloudWallpaper
import top.nekoh2o.player.data.cloud.NewCategory
import top.nekoh2o.player.data.cloud.int
import top.nekoh2o.player.data.cloud.long
import top.nekoh2o.player.data.cloud.objects
import top.nekoh2o.player.data.cloud.text
import top.nekoh2o.player.i18n.NekoI18n.tr

@Serializable
enum class WallpaperKind { @SerialName("image") IMAGE, @SerialName("video") VIDEO }

/** 图从哪来：本站提供的、自己从本机加的、云端的（自己传的或别人分享的）。 */
@Serializable
enum class WallpaperSource { @SerialName("site") SITE, @SerialName("local") LOCAL, @SerialName("cloud") CLOUD }

/** 横屏和竖屏各用一张。 */
@Serializable
enum class WallpaperSide(private val rawLabel: String) {
    @SerialName("wide") WIDE("横屏"),
    @SerialName("tall") TALL("竖屏");

    val label: String get() = tr(rawLabel)
    val other: WallpaperSide get() = if (this == WIDE) TALL else WIDE
}

/** 一张壁纸。[id] 也用来当文件名，只含字母、数字、横线和下划线。 */
@Serializable
data class Wallpaper(
    val id: String,
    val source: WallpaperSource = WallpaperSource.SITE,
    val kind: WallpaperKind = WallpaperKind.IMAGE,
    val name: String = "",
    val width: Int = 0,
    val height: Int = 0,
    /** 视频有多长，毫秒。 */
    val duration: Long = 0,
    val size: Long = 0,
    /** 本站分类，0 是没分类。 */
    val category: Int = 0,
    /** 本站图片的地址，只有路径。 */
    val url: String = "",
    /** 小图的地址，只有路径；自己从本机加的没有。 */
    val thumb: String = "",
    /** 云端那一份的编号，空的就是只在本机。 */
    val cloudId: String = "",
    /** 云存储里的文件编号，自己传的才有，有它才能分享。 */
    val fileId: String = "",
    /** 正在分享。 */
    val shared: Boolean = false,
    /** 分享时选的分类，编号和 [category] 是同一套；没分类时是空的。 */
    val label: String = "",
    val labelId: Int = 0,
    /** 新建的分类还在等审核，或者没通过。 */
    val newLabel: String = "",
    val labelRefused: Boolean = false,
    val labelReason: String = ""
) {
    val video: Boolean get() = kind == WallpaperKind.VIDEO
    val inCloud: Boolean get() = cloudId.isNotEmpty()

    /** 别人分享来的。 */
    val fromShare: Boolean get() = inCloud && fileId.isEmpty()
    val side: WallpaperSide get() = if (width > height) WallpaperSide.WIDE else WallpaperSide.TALL

    /** 云端说的分类，照着更新。 */
    internal fun labeled(name: String, id: Int, fresh: NewCategory?) = copy(
        label = name, labelId = id, newLabel = fresh?.name.orEmpty(), labelRefused = fresh?.refused == true, labelReason = fresh?.reason.orEmpty()
    )
    val title: String get() = name.ifEmpty { tr("壁纸") }

    /** 编号能当文件名、地址是本站的才要。 */
    internal fun checked(): Wallpaper? =
        if (!ID.matches(id)) null else copy(url = sitePath(url), thumb = sitePath(thumb))

    companion object {
        private val ID = Regex("[A-Za-z0-9_-]{1,80}")
        private val PATH = Regex("/cloud/wallpapers/[A-Za-z0-9_/-]+\\.jpg")

        /** 只收本站壁纸目录下的路径，别的地址一律不要。 */
        fun sitePath(value: String): String = if (PATH.matches(value) && "//" !in value) value else ""

        internal fun fromCloud(item: CloudWallpaper) = Wallpaper(
            id = "cloud-${item.id}",
            source = WallpaperSource.CLOUD,
            kind = if (item.video) WallpaperKind.VIDEO else WallpaperKind.IMAGE,
            name = item.name.substringBeforeLast('.'),
            width = item.width,
            height = item.height,
            duration = item.duration,
            size = item.size,
            thumb = sitePath(item.thumb),
            cloudId = item.id,
            fileId = item.fileId,
            shared = item.shared
        ).labeled(item.label, item.labelId, item.newLabel)
    }
}

@Serializable
data class WallpaperCategory(val id: Int, val name: String)

/** 本站提供的壁纸和分类。 */
@Serializable
data class WallpaperCatalog(
    val categories: List<WallpaperCategory> = emptyList(),
    val items: List<Wallpaper> = emptyList()
) {
    companion object {
        /** 服务器给的编号不带前缀。 */
        fun parse(json: JsonObject) = WallpaperCatalog(
            categories = json["categories"].objects()
                .map { WallpaperCategory(it.int("id"), it.text("name")) }
                .filter { it.id > 0 && it.name.isNotEmpty() },
            items = json["items"].objects().mapNotNull {
                Wallpaper(
                    id = "site-" + it.text("id"), name = it.text("name"), category = it.int("category"),
                    width = it.int("width"), height = it.int("height"), size = it.long("size"),
                    url = it.text("url"), thumb = it.text("thumb")
                ).checked()?.takeIf { item -> item.url.isNotEmpty() && item.width > 0 && item.height > 0 }
            }
        )
    }
}
