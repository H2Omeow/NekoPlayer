package top.nekoh2o.player.data.cloud

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 公开文件库的标签，由服务器下发。有 [children] 的大类只能用来筛选，公开时要选到下面的小类。 */
data class PublicTag(val id: String, val name: String, val children: List<PublicTag> = emptyList()) {
    constructor(json: JsonObject) : this(json.text("id"), json.text("name"), json["children"].objects().map(::PublicTag))
}

/** 公开文件库里的一条。[id] 是公开库自己的编号，不是文件编号。 */
data class PublicFile(
    val id: String,
    val name: String,
    val size: Long,
    val category: String,
    val owner: String,
    val tagId: String,
    val tag: String,
    /** 标签所在的大类，没有时为空。 */
    val group: String,
    /** 下载过的人数。 */
    val downloads: Int,
    val publishedAt: Long,
    val mine: Boolean = false,
    /** 我已经转存过。 */
    val saved: Boolean = false,
    val thumb: String = ""
) {
    constructor(json: JsonObject) : this(
        json.text("id"), json.text("name"), json.long("size"), json.text("category"), json.text("owner"),
        json.child("tag").text("id"), json.child("tag").text("name"), json.child("tag").text("group"),
        json.int("downloads"), json.long("publishedAt"), json.flag("mine"), json.flag("saved"),
        cloudThumbUrl(json.text("thumb"))
    )

    val tagLabel: String get() = listOf(group, tag).filter { it.isNotEmpty() }.joinToString(" / ") { tr(it) }
}

/** [next] 是下一页的位置，空的就是到底了。 */
data class PublicPage(val items: List<PublicFile>, val next: String) {
    constructor(json: JsonObject) : this(json["items"].objects().map(::PublicFile), json.text("next"))
}

/** 我公开的一个文件；[down] 是被管理员下架了。 */
data class MyPublicFile(
    val file: PublicFile, val fileId: String, val down: Boolean, val reason: String, val saves: Int, val newTag: NewCategory? = null
) {
    constructor(json: JsonObject) :
        this(PublicFile(json), json.text("fileId"), json.flag("down"), json.text("reason"), json.int("saves"), NewCategory.of(json["newTag"] as? JsonObject))
}

data class MyPublic(
    val items: List<MyPublicFile>,
    val tags: List<PublicTag>,
    val banned: Boolean = false,
    val banReason: String = "",
    /** 今天还能公开几个，-1 是不限。 */
    val left: Int = -1,
    /** 有多少人下载就送一张重置卡，0 是没有这个活动；[rewardKind] 是 five 或 week。 */
    val rewardDownloads: Int = 0,
    val rewardKind: String = "",
    val newTag: NewCategoryQuota? = null
) {
    constructor(json: JsonObject) : this(
        json["items"].objects().map(::MyPublicFile), json["tags"].objects().map(::PublicTag),
        json.flag("banned"), json.text("banReason"), json.int("left"),
        json.child("reward").int("downloads"), json.child("reward").text("kind"),
        NewCategoryQuota.of(json["newTag"] as? JsonObject)
    )
}

data class PublicQuery(val tag: String = "", val text: String = "", val hot: Boolean = false)

/** 浏览公开文件库：筛选、搜索、一页页往下加载。换了条件以后，之前还没回来的结果就不要了。 */
class PublicBrowser(
    private val scope: CoroutineScope,
    private val load: suspend (query: PublicQuery, after: String) -> PublicPage
) {
    var query by mutableStateOf(PublicQuery())
        private set
    var items by mutableStateOf<List<PublicFile>>(emptyList())
        private set
    var loading by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    /** 至少加载成功过一次，才能说「没有文件」。 */
    var loaded by mutableStateOf(false)
        private set
    private var next = ""
    private var job: Job? = null

    val hasMore: Boolean get() = next.isNotEmpty()

    fun change(value: PublicQuery) {
        if (value == query) return
        val typing = value.text != query.text
        query = value
        refresh(if (typing) 350 else 0)
    }

    /** 从头加载。[wait] 是先等多久，打字时用，免得每个字都查一次。 */
    fun refresh(wait: Long = 0) = run("", wait)

    fun more() {
        if (!loading && hasMore) run(next, 0)
    }

    /** 转存、取消公开以后，不用整页重来。 */
    fun change(id: String, block: (PublicFile) -> PublicFile?) {
        items = items.mapNotNull { if (it.id == id) block(it) else it }
    }

    private fun run(after: String, wait: Long) {
        job?.cancel()
        loading = true
        error = null
        job = scope.launch {
            try {
                if (wait > 0) delay(wait)
                val page = load(query, after)
                ensureActive()
                // 翻页时排名可能变了，同一条不显示两次
                items = if (after.isEmpty()) page.items else (items + page.items).distinctBy { it.id }
                next = page.next
                loaded = true
                loading = false
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                ensureActive()
                if (after.isEmpty()) items = emptyList()
                error = if (e is CloudApi.CloudException) tr(e.message) else tr("连接中断，请重试")
                loading = false
            }
        }
    }
}
