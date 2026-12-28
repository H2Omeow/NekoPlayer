package top.nekoh2o.player.extension

import android.content.Context
import android.net.ConnectivityManager
import android.os.SystemClock
import android.util.Log
import java.io.File
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import top.nekoh2o.player.asr.AsrChoice
import top.nekoh2o.player.asr.AsrFiles
import top.nekoh2o.player.asr.AsrModel
import top.nekoh2o.player.asr.asrModelTitle
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.hotfix.Hotfix
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.update.UpdateManager

/** 一个扩展现在怎么样。 */
sealed interface ExtensionState {
    /** 这台设备用不了。 */
    data class Unsupported(val reason: String) : ExtensionState
    data object Missing : ExtensionState
    data class Downloading(val received: Long, val total: Long) : ExtensionState

    /** 下到一半停着，可以接着下；[reason] 是自己停下的原因，用户点的暂停就是空的。 */
    data class Paused(val received: Long, val total: Long, val reason: String = "") : ExtensionState
    data object Ready : ExtensionState
}

/**
 * 一个按需下载的扩展。下载不跟着页面走；软件重开后，状态从文件夹里看出来：
 * 文件齐了就是能用，有下到一半的就是暂停着。
 */
class Extension internal constructor(
    /** 给人看的名字，语言可能中途换，所以用时再取。 */
    val title: () -> String,
    val folder: File,
    blocked: String?,
    private val download: ExtensionDownload?,
    private val scope: CoroutineScope,
    private val metered: () -> Boolean,
    private val space: () -> Long = { generateSequence(folder) { it.parentFile }.first { it.isDirectory }.usableSpace }
) {
    private val _state = MutableStateFlow(
        when {
            blocked != null || download == null -> ExtensionState.Unsupported(blocked.orEmpty())
            else -> look(download)
        }
    )
    val state: StateFlow<ExtensionState> = _state.asStateFlow()

    /** 一共要下载多少字节。 */
    val size: Long get() = download?.total ?: 0

    /** 接着下完还要空出多少字节，用不着下就是 0。 */
    val need: Long get() = if (download == null || _state.value == ExtensionState.Ready) 0 else (download.room - download.received()).coerceAtLeast(0)
    private var job: Job? = null

    private fun look(download: ExtensionDownload, reason: String = ""): ExtensionState = when {
        download.installed() -> ExtensionState.Ready
        reason.isNotEmpty() || download.received() > 0 -> ExtensionState.Paused(download.received(), download.total, reason)
        else -> ExtensionState.Missing
    }

    /**
     * 开始或接着下。[allowMetered] 是用户同意用流量；不同意时换到流量就停下。
     * [need] 是要空出多少字节，几个一起下时传加起来的。只在主线程调用。
     */
    fun start(allowMetered: Boolean, need: Long = this.need) {
        val download = download ?: return
        if (_state.value !is ExtensionState.Missing && _state.value !is ExtensionState.Paused) return
        val have = download.received()
        if (space() < need) {
            _state.value = ExtensionState.Paused(have, download.total, tr("剩余空间不够 {size}，先清理一些再下载", "size" to extensionSize(need)))
            return
        }
        _state.value = ExtensionState.Downloading(have, download.total)
        val before = job
        job = scope.launch {
            before?.join()
            var checked = -10_000L
            var shown = 0L
            val self = coroutineContext[Job]!!
            val reason = try {
                download.run {
                    // 正好在两次请求之间点了暂停，没有连接可断，靠这里停下
                    self.ensureActive()
                    val now = SystemClock.elapsedRealtime()
                    if (now - checked > 2_000) {
                        checked = now
                        if (!allowMetered && metered()) throw ExtensionDownload.Stop(tr("换成了流量，先停下了"))
                    }
                    if (now - shown > 300) {
                        shown = now
                        _state.value = ExtensionState.Downloading(download.received(), download.total)
                    }
                }
                ""
            } catch (e: CancellationException) {
                throw e
            } catch (e: ExtensionDownload.Stop) {
                e.message.orEmpty()
            } catch (e: Exception) {
                AppLog.warn(TAG, "扩展下载失败", e)
                if (space() < 20L * 1024 * 1024) tr("存储空间不够了") else tr("没有下载成功，请检查网络后再试")
            }
            _state.value = look(download, reason)
        }
    }

    fun pause() {
        val download = download ?: return
        if (_state.value !is ExtensionState.Downloading) return
        job?.cancel()
        download.interrupt()
        _state.value = look(download)
    }

    /** 全部删掉，腾出空间。 */
    fun delete() {
        val download = download ?: return
        val before = job
        download.interrupt()
        _state.value = ExtensionState.Missing
        job = scope.launch {
            before?.cancelAndJoin()
            folder.deleteRecursively()
            _state.value = look(download)
        }
    }

    private companion object {
        const val TAG = "Extension"
    }
}

/** 说个大概就行：取整到 10 MB，上了 GB 就留一位小数。 */
internal fun extensionSize(bytes: Long): String =
    if (bytes >= 1_000_000_000) String.format(Locale.ROOT, "%.1f GB", bytes / 1e9) else "${(bytes + 5_000_000) / 10_000_000 * 10} MB"

/** 软件有哪些扩展。 */
object Extensions {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** 识别用的清单和各个模型的扩展。 */
    private class Asr(val libraries: List<ExtensionFile>, val models: Map<AsrModel, Extension>)

    @Volatile
    private var asr: Asr? = null

    @Volatile
    private var choice: AsrChoice? = null

    /** 测试里换成假的。 */
    internal var client: OkHttpClient? = null

    /** 建过的扩展；没用过的不会因为来问一句就建起来。 */
    internal val started: List<Extension> get() = asr?.models?.values.orEmpty().toList()

    /** 生成字幕和歌词用的标准版，没有它什么都做不了。 */
    fun asr(context: Context): Extension = models(context).getValue(AsrModel.SENSE)

    /** 这台设备能用的识别模型，按介绍的先后排；一定有标准版。 */
    fun models(context: Context): Map<AsrModel, Extension> = open(context).models

    fun choice(context: Context): AsrChoice = choice ?: synchronized(this) {
        choice ?: AsrChoice(context.applicationContext.getSharedPreferences("asr_models", Context.MODE_PRIVATE)).also { choice = it }
    }

    /** 开始下载；大模型要用到标准版，没有就一起下。 */
    fun download(context: Context, model: AsrModel, allowMetered: Boolean) {
        val models = models(context)
        val wanted = listOf(AsrModel.SENSE, model).distinct().mapNotNull { models[it] }
        val need = wanted.sumOf { it.need }
        wanted.forEach { it.start(allowMetered, need) }
    }

    /** 这次用哪个模型、文件都在哪。 */
    internal fun files(context: Context, video: Boolean): AsrFiles {
        val asr = open(context)
        val base = asr.models.getValue(AsrModel.SENSE).folder
        val model = AsrChoice.pick(ready(asr.models.mapValues { it.value.state.value }), choice(context).chosen.value, video)
        return AsrFiles(
            asr.libraries.map { File(base, it.name).path }, base.path, model,
            if (model == AsrModel.SENSE) "" else asr.models.getValue(model).folder.path
        )
    }

    /** 现在就能用的。大模型离不开标准版。 */
    internal fun ready(states: Map<AsrModel, ExtensionState>): List<AsrModel> =
        if (states[AsrModel.SENSE] != ExtensionState.Ready) emptyList() else states.filterValues { it == ExtensionState.Ready }.keys.toList()

    private fun open(context: Context): Asr = asr ?: synchronized(this) { asr ?: build(context.applicationContext).also { asr = it } }

    private fun build(app: Context): Asr {
        val abi = AsrSupport.abi(app)
        val manifest = runCatching {
            AsrManifest.parse(Hotfix.open(app.assets, AsrManifest.ASSET).use { it.readBytes().toString(Charsets.UTF_8) })
        }.onFailure { Log.e("Extensions", "读不出扩展清单", it) }.getOrNull()
        val libs = manifest?.libs?.get("android-$abi")
        val blocked = AsrSupport.blocked(android.os.Build.VERSION.SDK_INT, abi)
            ?: if (libs == null) tr("这台设备的处理器用不了") else null
        // 4.4 没有这个目录，那里也用不了扩展
        val root = File(if (android.os.Build.VERSION.SDK_INT >= 21) app.noBackupFilesDir else app.filesDir, "extensions")
        val client = client ?: OkHttpClient.Builder().withModernRoots()
            .connectTimeout(10, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS).build()
        fun extension(model: AsrModel, folder: String, files: List<ExtensionFile>?) = Extension(
            title = { tr("识别模型（{name}）", "name" to asrModelTitle(model)) },
            folder = File(root, folder),
            blocked = blocked,
            download = if (blocked != null || manifest == null || files == null) null else ExtensionDownload(
                File(root, folder), manifest.release, files, client,
                { UpdateManager.sourceSetting(app).value.let { UpdateManager.allSources(it ?: UpdateManager.SourceSetting()) } }
            ),
            scope = scope,
            metered = { isMetered(app) }
        )
        val models = LinkedHashMap<AsrModel, Extension>()
        // 先下小的识别库：下不到就早点知道，不用等模型下完
        models[AsrModel.SENSE] = extension(AsrModel.SENSE, "asr-1", manifest?.let { libs.orEmpty() + it.model.sortedBy { file -> file.size } })
        if (blocked == null && AsrSupport.big(abi)) for (model in AsrModel.entries) {
            manifest?.more?.get(model.id)?.let { files -> models[model] = extension(model, "asr-1-${model.id}", files.sortedBy { it.size }) }
        }
        return Asr(libs.orEmpty(), models)
    }

    /** 现在用的是流量（或者热点之类按量算的网络）。 */
    fun isMetered(context: Context): Boolean = runCatching {
        (context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).isActiveNetworkMetered
    }.getOrDefault(false)
}
