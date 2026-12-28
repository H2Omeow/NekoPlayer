package top.nekoh2o.player.data.wallpaper

import android.content.Context
import android.net.Uri
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.random.Random
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import top.nekoh2o.player.data.cloud.CategoryChoice
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudTransfer
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.cloud.CloudWallpaper
import top.nekoh2o.player.data.cloud.SharedCloudFile
import top.nekoh2o.player.data.cloud.TransferPhase
import top.nekoh2o.player.data.repo.PlainException
import top.nekoh2o.player.data.store.StoredJson
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 什么时候自动换一张。 */
@Serializable
enum class WallpaperChange { @SerialName("off") OFF, @SerialName("open") OPEN, @SerialName("daily") DAILY }

/** 正在显示的：[still] 是静止的图，[video] 是要放的视频，没有就是 null。 */
data class ShownWallpaper(val still: String?, val video: String?)

data class WallpaperState(
    val ready: Boolean = false,
    /** 我的壁纸库，新加的在前。 */
    val mine: List<Wallpaper> = emptyList(),
    val catalog: WallpaperCatalog = WallpaperCatalog(),
    /** [WallpaperLibrary.ALL]、[WallpaperLibrary.MINE]，或者 `c` 加分类编号。 */
    val range: String = WallpaperLibrary.ALL,
    val change: WallpaperChange = WallpaperChange.OPEN,
    /** 关掉时视频壁纸只显示一帧静止的画面。 */
    val playVideo: Boolean = true,
    val side: WallpaperSide = WallpaperSide.TALL,
    val current: Map<WallpaperSide, String> = emptyMap(),
    val catalogLoading: Boolean = false,
    val catalogError: String? = null,
    val busy: Boolean = false,
    /** 正在下载的那一张和进度，进度不知道时是 null。 */
    val loading: Wallpaper? = null,
    val progress: Float? = null,
    val error: String? = null
) {
    fun inMine(id: String): Boolean = mine.any { it.id == id }
}

/** 壁纸库：本站的、自己的、随机换、横竖各一张。文件都交给 [cache]。所有状态只在 [scope] 的线程上改。 */
class WallpaperLibrary(
    val cache: WallpaperCache,
    private val store: WallpaperStore,
    private val remote: WallpaperRemote,
    private val probe: WallpaperProbe,
    private val transfers: () -> CloudTransfers,
    private val scope: CoroutineScope,
    private val random: Random = Random.Default,
    private val now: () -> Long = System::currentTimeMillis
) {
    @Serializable
    private data class Saved(
        val mine: List<Wallpaper> = emptyList(),
        val range: String = ALL,
        val change: WallpaperChange = WallpaperChange.OPEN,
        val playVideo: Boolean = true,
        val current: Map<WallpaperSide, String> = emptyMap(),
        val changedAt: Map<WallpaperSide, Long> = emptyMap(),
        val lucky: Boolean = true,
        val day: String = "",
        val fetched: Set<String> = emptySet(),
        val catalog: WallpaperCatalog = WallpaperCatalog()
    )

    private val _state = MutableStateFlow(WallpaperState())
    val state: StateFlow<WallpaperState> = _state.asStateFlow()
    private val _shown = MutableStateFlow<ShownWallpaper?>(null)

    /** 要显示的图；null 是纯色。 */
    val shown: StateFlow<ShownWallpaper?> = _shown.asStateFlow()

    /** 用户选了一张或变回纯色时，壁纸背景要跟着打开或关上。 */
    var onTurn: (Boolean) -> Unit = {}

    /** 上次是随机换的。另一个方向还没有图时，只有这样才自动去取一张。 */
    private var lucky = true
    private var changedAt = mapOf<WallpaperSide, Long>()

    /** 今天在哪些范围里下过新图。 */
    private var day = ""
    private var fetched = setOf<String>()

    /** 这次打开以后已经自动换过的方向。 */
    private val refreshed = mutableSetOf<WallpaperSide>()
    private var enabled = false

    /** 知道屏幕是横是竖以后才自动换，免得白下一张。 */
    private var shaped = false
    private var running: Job? = null

    /** 记着在用、文件却被系统清掉了的，要再下一次。 */
    private var lost = mapOf<WallpaperSide, String>()
    private var catalogAt = 0L

    private inline fun change(block: WallpaperState.() -> WallpaperState) = _state.update { it.block() }

    // ---------- 读写 ----------

    private val starting: Deferred<Unit> = scope.async(start = CoroutineStart.LAZY) {
        // 目录用不了、记录坏了都照样能用，重新选就好
        runCatching { cache.load() }.onFailure { AppLog.warn("wallpaper", "壁纸文件夹打不开", it) }
        val saved = runCatching { store.read()?.let { StoredJson.decodeFromString<Saved>(it) } }.getOrNull()
        if (saved != null) {
            lucky = saved.lucky
            changedAt = saved.changedAt
            day = saved.day
            fetched = saved.fetched
            change {
                copy(
                    mine = saved.mine.mapNotNull { it.checked() },
                    range = saved.range, change = saved.change, playVideo = saved.playVideo, current = saved.current,
                    catalog = saved.catalog.copy(items = saved.catalog.items.mapNotNull { it.checked() })
                )
            }
        }
        lost = _state.value.current.filterValues { !cache.has(it) }
        change { copy(ready = true, current = current - lost.keys) }
        apply()
        scope.launch { cache.items.collect { cacheChanged() } }
        scope.launch {
            // 每天换一张时，软件一直开着也要换
            while (true) {
                delay(3_600_000)
                if (_state.value.change == WallpaperChange.DAILY) auto()
            }
        }
        // 不能等它：它会反过来等这里
        auto()
    }

    suspend fun start() = starting.await()

    private fun save() {
        val now = _state.value
        if (!now.ready) return
        runCatching {
            store.write(
                StoredJson.encodeToString(
                    Saved(now.mine, now.range, now.change, now.playVideo, now.current, changedAt, lucky, day, fetched, now.catalog)
                )
            )
        }.onFailure { AppLog.warn("wallpaper", "壁纸设置没存上", it) }
    }

    // ---------- 显示 ----------

    /** 这个方向现在用的；没有时返回 null。 */
    fun current(side: WallpaperSide): Wallpaper? = cache[_state.value.current[side]]?.wallpaper

    /** 真正显示的：这个方向没有就用另一个方向的。 */
    val showing: Wallpaper? get() = _state.value.side.let { current(it) ?: current(it.other) }

    private suspend fun apply() {
        cache.use(_state.value.current.values.toSet())
        show()
    }

    private fun show() {
        _shown.value = cache[showing?.id]?.let { ShownWallpaper(it.still, it.path.takeIf { _ -> it.wallpaper.video }) }
    }

    /** 壁纸会不会被看到。用不上时不再下载。 */
    fun setEnabled(on: Boolean) = onScope {
        enabled = on
        start()
        if (on) auto() else cancel()
    }

    /** 屏幕转了方向，或者分屏改了形状。接近正方形时不来回换。 */
    fun reshape(width: Int, height: Int) = onScope {
        if (width <= 0 || height <= 0) return@onScope
        val ratio = width.toFloat() / height
        val before = _state.value.side
        val next = if (ratio >= 1.1f) WallpaperSide.WIDE else if (ratio <= .9f) WallpaperSide.TALL else before
        if (shaped && next == before) return@onScope
        shaped = true
        change { copy(side = next) }
        start()
        show()
        auto()
    }

    private fun onScope(block: suspend () -> Unit) {
        scope.launch { block() }
    }

    private fun cancel() {
        val job = running ?: return
        running = null
        job.cancel()
        change { copy(busy = false, loading = null, progress = null) }
    }

    /** 该自动换的时候换：每次打开、每天，或者这个方向还没有图。 */
    private fun auto() {
        val now = _state.value
        if (!now.ready || !shaped || !enabled || now.busy) return
        val due = when (now.change) {
            WallpaperChange.OFF -> lucky && current(now.side) == null && now.current.isNotEmpty()
            WallpaperChange.OPEN -> now.side !in refreshed
            WallpaperChange.DAILY -> dayOf(changedAt[now.side] ?: 0) != dayOf(this.now())
        }
        if (due) {
            refreshed += now.side
            random(quiet = true)
            return
        }
        val id = lost[now.side] ?: return
        lost = lost - now.side
        val item = (now.mine + now.catalog.items).firstOrNull { it.id == id } ?: return
        work(quiet = true) { put(obtain(item), setOf(now.side)) }
    }

    private suspend fun cacheChanged() {
        val before = _state.value
        // 文件被清掉了：只在本机的从库里去掉，云端的下次再下
        val mine = before.mine.mapNotNull {
            when {
                it.source != WallpaperSource.LOCAL || cache.has(it.id) -> it
                it.inCloud -> it.copy(source = WallpaperSource.CLOUD)
                else -> null
            }
        }
        val current = before.current.filterValues(cache::has)
        if (mine == before.mine && current == before.current) return
        change { copy(mine = mine, current = current) }
        if (current != before.current) apply()
        save()
    }

    // ---------- 换一张 ----------

    /** 一个范围里、某个方向的全部壁纸。 */
    fun candidates(side: WallpaperSide = _state.value.side, range: String = _state.value.range): List<Wallpaper> {
        val now = _state.value
        val all = when (range) {
            MINE -> now.mine
            ALL -> now.catalog.items
            else -> now.catalog.items.filter { "c${it.category}" == range }
        }
        return all.filter { it.side == side }
    }

    /** 在选好的范围里换一张。先用本机有的，省流量和额度。返回换成没有。 */
    suspend fun next(quiet: Boolean = false): Boolean = random(quiet).done()

    private fun random(quiet: Boolean) = work(quiet) {
        val side = _state.value.side
        val range = _state.value.range
        if (range != MINE) ensureCatalog()
        var pool = candidates(side, range)
        // 分类被删了、或者这个方向一张都没有
        if (pool.isEmpty() && range == MINE) throw PlainException(tr("我的壁纸库里还没有{side}壁纸。", "side" to side.label))
        if (pool.isEmpty() && range != ALL) pool = candidates(side, ALL)
        if (pool.isEmpty()) throw PlainException(tr("本站暂时没有{side}壁纸。", "side" to side.label))
        val stored = pool.count { cache.has(it.id) }
        if (pool.size > 1) pool = pool.filter { it.id != _state.value.current[side] }
        val (here, fresh) = pool.shuffled(random).partition { cache.has(it.id) }

        val today = dayOf(now())
        if (day != today) {
            day = today
            fetched = emptySet()
        }
        val key = "$range|${side.name}"
        var chosen: Wallpaper? = null
        var failure: Exception? = null
        if (fresh.isNotEmpty() && (stored < ENOUGH || key !in fetched)) {
            for (item in fresh.take(3)) {
                try {
                    chosen = obtain(item)
                    fetched = fetched + key
                    break
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    failure = e
                    // 没网、额度用完了，换一张也一样；只有这一张坏了才试下一张
                    if (!onlyThisOne(e)) break
                }
            }
        }
        chosen = chosen ?: here.firstOrNull() ?: throw checkNotNull(failure)
        lucky = true
        put(chosen, setOf(side))
        if (!quiet) onTurn(true)
    }

    private fun onlyThisOne(e: Exception) =
        e is PlainException || e is CloudApi.CloudException && e.quotaReason.isEmpty() && e.code in 1..499 && e.code != 401

    /** 就用这张。现在的方向一定换上；图本身是另一个方向的，那边也用它。 */
    suspend fun use(wallpaper: Wallpaper): Boolean = work {
        val ready = obtain(wallpaper)
        // 特意选了一张，就不要再自动换掉
        lucky = false
        change { copy(change = WallpaperChange.OFF) }
        put(ready, setOf(_state.value.side, ready.side))
        onTurn(true)
    }.done()

    private suspend fun put(wallpaper: Wallpaper, sides: Set<WallpaperSide>) {
        val time = now()
        changedAt = changedAt + sides.associateWith { time }
        change { copy(current = current + sides.associateWith { wallpaper.id }) }
        apply()
    }

    /** 变回纯色，图还留在本机。 */
    suspend fun stop() = withContext(scope.coroutineContext.minusKey(Job)) {
        cancel()
        change { copy(current = emptyMap()) }
        apply()
        save()
        onTurn(false)
    }

    fun setRange(range: String) = settings { copy(range = range) }
    fun setPlayVideo(play: Boolean) = settings { copy(playVideo = play) }
    fun setChange(change: WallpaperChange) = settings {
        // 改成每次打开：这次已经打开了，下次再换
        if (change == WallpaperChange.OPEN) refreshed += WallpaperSide.entries
        if (change == WallpaperChange.DAILY) changedAt = current.keys.associateWith { now() } + changedAt
        copy(change = change)
    }

    private fun settings(block: WallpaperState.() -> WallpaperState) = onScope {
        start()
        _state.value = _state.value.block()
        save()
    }

    /** 一次只做一件；后来的顶掉前面的。离开页面也接着做。 */
    private fun work(quiet: Boolean = false, block: suspend () -> Unit): Deferred<Boolean> {
        val before = running
        val job = scope.async(start = CoroutineStart.LAZY) {
            val began = _state.value.side
            try {
                before?.cancelAndJoin()
                start()
                block()
                true
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                if (!quiet) change { copy(error = wallpaperError(e)) }
                false
            } finally {
                if (running === currentCoroutineContext().job) {
                    running = null
                    change { copy(busy = false, loading = null, progress = null) }
                    save()
                    // 下载时屏幕转了方向，那边也看看要不要换
                    if (_state.value.side != began) auto()
                }
            }
        }
        running = job
        change { copy(busy = true, loading = null, progress = null, error = null) }
        job.start()
        return job
    }

    /** 被后来的顶掉时算没做成，不把等它的一起取消。 */
    private suspend fun Deferred<Boolean>.done(): Boolean = try {
        await()
    } catch (e: CancellationException) {
        currentCoroutineContext().ensureActive()
        false
    }

    /** 本机有就直接用，没有就下下来。 */
    private suspend fun obtain(wallpaper: Wallpaper): Wallpaper {
        cache[wallpaper.id]?.let { return it.wallpaper }
        change { copy(loading = wallpaper, progress = null) }
        val job = currentCoroutineContext().job
        val part = cache.partFile(wallpaper)
        var reported = 0f
        try {
            remote.download(wallpaper, part) { received, total ->
                val value = if (total > 0) (received.toFloat() / total).coerceIn(0f, 1f) else 0f
                if (value - reported >= .02f) {
                    reported = value
                    scope.launch { if (running === job) change { copy(progress = value) } }
                }
            }
            currentCoroutineContext().ensureActive()
            val poster = if (wallpaper.video) probe.facts(part, wallpaper.kind).poster else null
            return cache.put(wallpaper, part, poster).wallpaper
        } catch (e: Exception) {
            // 云端的大文件留着半截，下次接着下；下完了却打不开的不留
            if (!wallpaper.inCloud || e is PlainException) part.delete()
            throw e
        }
    }

    // ---------- 本站 ----------

    private suspend fun ensureCatalog() {
        if (_state.value.catalog.items.isEmpty()) fetchCatalog()
        // 有存着的就先用，顺便在后面更新
        else scope.launch { runCatching { fetchCatalog() } }
    }

    private var catalogJob: Deferred<Unit>? = null

    /** 取本站的列表，十分钟内取过就不再取；失败写在 [WallpaperState.catalogError] 里。 */
    fun loadCatalog(force: Boolean = false) = onScope {
        start()
        if (force) catalogAt = 0
        try {
            fetchCatalog()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.warn("wallpaper", "取不到本站壁纸", e)
        }
    }

    private suspend fun fetchCatalog() {
        if (catalogAt > 0 && now() - catalogAt < 600_000) return
        val job = catalogJob ?: scope.async {
            change { copy(catalogLoading = true, catalogError = null) }
            try {
                val fresh = remote.catalog()
                catalogAt = now()
                change { copy(catalog = fresh) }
                save()
            } catch (e: Exception) {
                change { copy(catalogError = wallpaperError(e)) }
                throw e
            } finally {
                catalogJob = null
                change { copy(catalogLoading = false) }
            }
        }.also { if (it.isActive) catalogJob = it }
        job.await()
    }

    /** 小图文件，拿不到时是 null。 */
    suspend fun thumb(wallpaper: Wallpaper): File? = cache.thumb(wallpaper, remote::thumb)

    // ---------- 我的壁纸库 ----------

    /** 从本机加一张，复制一份进来，原文件不动。 */
    suspend fun importFrom(name: String, open: () -> InputStream): Wallpaper {
        start()
        val part = withContext(Dispatchers.IO) { File.createTempFile("wallpaper", ".part", cache.ownFolder) }
        try {
            var type = withContext(Dispatchers.IO) { open().use { copyIn(it, part) } }
            if (type == FileType.HEIC) {
                probe.toJpeg(part)
                type = FileType.IMAGE
            }
            val id = "local-" + withContext(Dispatchers.IO) { digest(part) }
            _state.value.mine.firstOrNull { it.id == id && cache.has(id) }?.let { return it }
            val kind = if (type == FileType.VIDEO) WallpaperKind.VIDEO else WallpaperKind.IMAGE
            val facts = probe.facts(part, kind)
            val item = cache.put(
                Wallpaper(
                    id, WallpaperSource.LOCAL, kind, name.substringBeforeLast('.'),
                    facts.width, facts.height, facts.duration
                ),
                part, facts.poster, facts.thumb
            ).wallpaper
            onMain { change { copy(mine = listOf(item) + mine.filter { it.id != id }) } }
            return item
        } finally {
            withContext(kotlinx.coroutines.NonCancellable + Dispatchers.IO) { part.delete() }
        }
    }

    private enum class FileType { IMAGE, HEIC, VIDEO }

    private fun copyIn(input: InputStream, target: File): FileType {
        val head = ByteArray(16)
        var got = 0
        while (got < head.size) {
            val n = input.read(head, got, head.size - got)
            if (n < 0) break
            got += n
        }
        val type = typeOf(head) ?: throw PlainException(tr("只能用 PNG、JPG、WebP 图片，或 MP4、WebM、MKV、MOV 视频。"))
        val limit = if (type == FileType.VIDEO) MAX_WALLPAPER_VIDEO else MAX_WALLPAPER_IMAGE
        target.outputStream().use { out ->
            out.write(head, 0, got)
            var total = got.toLong()
            val buffer = ByteArray(1 shl 16)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                total += n
                if (total > limit) {
                    throw PlainException(
                        if (type == FileType.VIDEO) tr("视频最多 200 MB，请先压缩或剪短。") else tr("图片最多 16 MB，请先缩小。")
                    )
                }
                out.write(buffer, 0, n)
            }
        }
        return type
    }

    private suspend fun onMain(block: () -> Unit) = withContext(scope.coroutineContext.minusKey(Job)) {
        block()
        save()
    }

    /** 把本站的一张收进我的壁纸库。 */
    suspend fun addToMine(wallpaper: Wallpaper) {
        start()
        onMain { if (!_state.value.inMine(wallpaper.id)) change { copy(mine = listOf(wallpaper) + mine) } }
    }

    /** 从我的壁纸库去掉。[cloud] 是云端的也一起删（自己传的会空出空间，别人分享的只去掉自己这条）。 */
    suspend fun removeFromMine(wallpaper: Wallpaper, cloud: Boolean = false) {
        if (cloud && wallpaper.inCloud) remote.remove(wallpaper.cloudId)
        onMain { change { copy(mine = mine.filter { it.id != wallpaper.id }) } }
        if (wallpaper.source != WallpaperSource.SITE) cache.remove(wallpaper.id)
    }

    // ---------- 云端 ----------

    val signedIn: Boolean get() = remote.signedIn

    private fun needAccount() {
        if (!signedIn) throw PlainException(tr("请先登录 NekoPlayer 账号"))
    }

    private var account: Boolean? = null

    /** 登录和退出时调用。 */
    fun accountChanged(signedIn: Boolean) = onScope {
        val before = account
        account = signedIn
        if (before == null || before == signedIn) return@onScope
        try {
            if (signedIn) syncCloud() else forgetCloud()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.warn("wallpaper", "云端壁纸没对上", e)
        }
    }

    /** 和云端对一遍。没登录、没网时保持原样。 */
    suspend fun syncCloud() {
        start()
        needAccount()
        val found = remote.mine().associateByTo(LinkedHashMap()) { it.id }
        withContext(scope.coroutineContext.minusKey(Job)) {
            val gone = mutableSetOf<String>()
            val mine = _state.value.mine.map { item ->
                if (!item.inCloud) return@map item
                val same = found.remove(item.cloudId)
                if (same == null) item.also { gone += it.id }
                else item.copy(
                    fileId = same.fileId, shared = same.shared, thumb = if (item.source == WallpaperSource.LOCAL) "" else item.thumb
                ).labeled(same.label, same.labelId, same.newLabel)
            }
            change { copy(mine = found.values.map { Wallpaper.fromCloud(it) } + mine) }
            // 云端没了（别的设备删的、分享的人删的），本机这份还能用
            for (id in gone) {
                val kept = cache.adopt(id)
                change { copy(mine = this.mine.mapNotNull { if (it.id == id) kept else it }) }
            }
            // 正在用的那张可能挪了地方
            apply()
            save()
        }
    }

    /** 退出登录：云端的不再列出来，本机的留下。正用着的那张接着用，免得一退出背景就没了。 */
    suspend fun forgetCloud() {
        start()
        withContext(scope.coroutineContext.minusKey(Job)) {
            val (cloud, rest) = _state.value.mine.partition { it.inCloud }
            val own = cloud.filter { it.source == WallpaperSource.LOCAL }.map { it.copy(cloudId = "", fileId = "", shared = false).labeled("", 0, null) }
            val using = _state.value.current.values
            change { copy(mine = this.mine.mapNotNull { item -> own.firstOrNull { it.id == item.id } ?: item.takeIf { it in rest } }) }
            own.forEach { cache.describe(it) }
            cloud.filter { it.source != WallpaperSource.LOCAL && it.id !in using }.forEach { cache.remove(it.id) }
            save()
        }
    }

    /** 存到云端，走云存储的上传队列，占自己的空间。 */
    suspend fun upload(wallpaper: Wallpaper) {
        needAccount()
        val entry = cache[wallpaper.id] ?: return
        if (wallpaper.inCloud) return
        val small = thumb(wallpaper)
        val (bytes, extension) = withContext(Dispatchers.IO) {
            small?.readBytes()?.takeIf { it.size <= MAX_WALLPAPER_THUMB } to extensionOf(entry)
        }
        val queue = transfers()
        val task = queue.upload(sourceOf(entry), "${wallpaper.title}.$extension", entry.bytes) { fileId ->
            val saved = remote.add(
                CloudWallpaper(
                    fileId = fileId, video = wallpaper.video, width = wallpaper.width, height = wallpaper.height,
                    duration = wallpaper.duration
                ),
                bytes
            )
            val own = (cache[wallpaper.id]?.wallpaper ?: wallpaper).copy(cloudId = saved.id, fileId = saved.fileId)
            cache.describe(own)
            onMain { change { copy(mine = mine.map { if (it.id == own.id) own else it }) } }
        }
        val end = queue.tasks.map { list -> list.firstOrNull { it.id == task } }.first { it == null || !it.active }
        when (end?.phase) {
            null, TransferPhase.PAUSED, TransferPhase.DONE -> Unit
            else -> throw PlainException(end?.error ?: tr("连接中断，请重试"))
        }
    }

    /** 上传队列；页面靠它显示存到云端的进度。 */
    val uploads: StateFlow<List<CloudTransfer>> get() = transfers().tasks

    /** 正在存到云端的那张传到哪了；没有在传是 null。 */
    fun uploading(wallpaper: Wallpaper, tasks: List<CloudTransfer>): Float? {
        val source = cache[wallpaper.id]?.let(::sourceOf) ?: return null
        return tasks.firstOrNull { it.upload && it.active && it.uri == source }?.progress
    }

    private fun sourceOf(entry: CachedWallpaper) = "file://${entry.path}"

    /** 分享链接，一直有效，直到 [unshare]。要先存到云端。[label] 是选的分类，null 是不改。 */
    suspend fun share(wallpaper: Wallpaper, label: CategoryChoice? = null): String {
        needAccount()
        val done = remote.share(wallpaper.cloudId, label)
        update(wallpaper) { it.copy(shared = true).labeled(done.label, done.labelId, done.newLabel) }
        return done.url
    }

    /** 分享时能选的分类；服务器还没有这个功能时是 null。 */
    suspend fun labels(): CloudApi.WallpaperLabels? = try {
        remote.labels()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        null
    }

    /** 取消分享。链接打不开了，已经存过的人不受影响。 */
    suspend fun unshare(wallpaper: Wallpaper) {
        needAccount()
        remote.unshare(wallpaper.cloudId)
        // 不分享了，新分类也就不用审了
        update(wallpaper) { it.copy(shared = false).labeled(it.label, it.labelId, null) }
    }

    private suspend fun update(wallpaper: Wallpaper, block: (Wallpaper) -> Wallpaper) =
        onMain { change { copy(mine = mine.map { if (it.id == wallpaper.id) block(it) else it }) } }

    /** 看看分享的是什么。 */
    suspend fun peek(token: String): SharedCloudFile {
        needAccount()
        return remote.shared(token)
    }

    /** 把别人分享的壁纸存进来，和原图是同一份，不占空间。 */
    suspend fun save(token: String): Wallpaper {
        start()
        needAccount()
        val saved = remote.save(token)
        _state.value.mine.firstOrNull { it.cloudId == saved.id }?.let { return it }
        val item = Wallpaper.fromCloud(saved)
        onMain { change { copy(mine = listOf(item) + mine) } }
        return item
    }

    companion object {
        const val ALL = "all"
        const val MINE = "mine"

        /** 同一个范围在本机攒够这么多张，就轮着用，每天最多再下一张新的。 */
        const val ENOUGH = 8

        @Volatile private var shared: WallpaperLibrary? = null

        fun get(context: Context): WallpaperLibrary = shared ?: synchronized(this) {
            shared ?: context.applicationContext.let { app ->
                WallpaperLibrary(
                    cache = WallpaperCache(PreferencesWallpaperStore(app, "cache"), app.cacheDir, app.filesDir),
                    store = PreferencesWallpaperStore(app, "library"),
                    remote = LiveWallpaperRemote,
                    probe = DeviceProbe,
                    transfers = { CloudTransfers.get(app) },
                    scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
                )
            }.also { shared = it }
        }

        /** 从系统的文件选择器加一张。 */
        suspend fun WallpaperLibrary.importFrom(context: Context, uri: Uri): Wallpaper {
            val name = withContext(Dispatchers.IO) { CloudTransfers.describe(context, uri).first }
            return importFrom(name) { context.contentResolver.openInputStream(uri) ?: throw java.io.FileNotFoundException(name) }
        }

        private fun dayOf(time: Long): String =
            if (time <= 0) "" else SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(Date(time))

        private fun digest(file: File): String {
            val sha = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(1 shl 16)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    sha.update(buffer, 0, n)
                }
            }
            return sha.digest().take(12).joinToString("") { "%02x".format(it) }
        }

        private fun ByteArray.has(text: String, at: Int) = text.indices.all { this[at + it] == text[it].code.toByte() }

        /** 看文件开头认类型，文件名不可靠。 */
        private fun typeOf(head: ByteArray): FileType? = when {
            head[0] == 0xFF.toByte() && head[1] == 0xD8.toByte() -> FileType.IMAGE
            head.has("PNG", 1) -> FileType.IMAGE
            head.has("RIFF", 0) && head.has("WEBP", 8) -> FileType.IMAGE
            head.has("ftyp", 4) && listOf("heic", "heix", "hevc", "mif1", "msf1").any { head.has(it, 8) } -> FileType.HEIC
            head.has("ftyp", 4) && !head.has("avif", 8) -> FileType.VIDEO
            isMatroska(head) -> FileType.VIDEO
            else -> null
        }

        private fun isMatroska(head: ByteArray) = head[0] == 0x1A.toByte() && head[1] == 0x45.toByte() && head[2] == 0xDF.toByte()

        /** 云存储和网页要靠后缀认类型。 */
        private fun extensionOf(entry: CachedWallpaper): String {
            val head = ByteArray(16)
            File(entry.path).inputStream().use { it.read(head) }
            return when {
                isMatroska(head) -> "mkv"
                entry.wallpaper.video -> if (head.has("qt  ", 8)) "mov" else "mp4"
                head.has("PNG", 1) -> "png"
                head.has("RIFF", 0) -> "webp"
                else -> "jpg"
            }
        }
    }
}

/** 给用户看的原因。 */
fun wallpaperError(error: Throwable): String = when (error) {
    is PlainException -> error.message.orEmpty()
    is CloudApi.CloudException -> tr(error.message)
    is java.io.FileNotFoundException, is SecurityException -> tr("文件打不开，它可能被移动或删除了。")
    is IOException -> tr("壁纸没下完，请检查网络后重试。")
    else -> tr("壁纸打不开，可能已经损坏。")
}
