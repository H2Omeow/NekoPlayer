package top.nekoh2o.player.asr

import android.content.Context
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.nekoh2o.player.AppVisibility
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.bilibili.BiliAudio
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.SongQualityRepository
import top.nekoh2o.player.data.store.LyricFixStore
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.extension.ExtensionState
import top.nekoh2o.player.extension.Extensions
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.playback.localAddress

/** 一首歌（或视频的一 P）生成到哪了。[progress] 是 null 就是还没开始：排着队，或者在等扩展下完。 */
data class GenerateJob(val song: Song, val progress: Float? = null, val waitingExtension: Boolean = false) {
    val key: String get() = LyricFixStore.key(song)
}

/** 一次生成的结局，[message] 是要告诉用户的话。 */
data class GenerateResult(val song: Song, val success: Boolean, val message: String)

/**
 * 生成歌词和字幕的总入口：没装扩展先问，装好了接着做；一次只做一个，其余排队。
 * 不跟着页面走。全部在主线程上改状态。
 */
object LyricGenerator {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    private val _jobs = MutableStateFlow<List<GenerateJob>>(emptyList())
    val jobs: StateFlow<List<GenerateJob>> = _jobs.asStateFlow()

    private val _results = MutableSharedFlow<GenerateResult>(extraBufferCapacity = 8)
    val results: SharedFlow<GenerateResult> = _results.asSharedFlow()

    /** 正在问要不要为这首歌下载扩展。 */
    private val _asking = MutableStateFlow<Song?>(null)
    val asking: StateFlow<Song?> = _asking.asStateFlow()

    private var worker: Job? = null
    private var running: Pair<String, Job>? = null

    fun jobOf(jobs: List<GenerateJob>, song: Song): GenerateJob? = LyricFixStore.key(song).let { key -> jobs.firstOrNull { it.key == key } }

    /** 歌名写明了没有人唱的，不提供生成。 */
    fun offered(song: Song): Boolean = !WITHOUT_VOICE.containsMatchIn(song.nm)

    /** 用户点了「生成」。 */
    fun request(context: Context, song: Song) {
        when (val state = Extensions.asr(context).state.value) {
            is ExtensionState.Unsupported -> tell(GenerateResult(song, false, state.reason))
            ExtensionState.Ready, is ExtensionState.Downloading -> enqueue(context, song)
            else -> _asking.value = song
        }
    }

    /** 回答要不要下载扩展。 */
    fun answer(context: Context, download: Boolean) {
        val song = _asking.value ?: return
        _asking.value = null
        if (!download) return
        // 用流量时弹窗里已经说明了，点了下载就是同意
        Extensions.download(context, AsrModel.SENSE, allowMetered = Extensions.isMetered(context))
        val state = Extensions.asr(context).state.value
        if (state is ExtensionState.Paused) tell(GenerateResult(song, false, state.reason)) else enqueue(context, song)
    }

    fun cancel(song: Song) {
        val key = LyricFixStore.key(song)
        running?.takeIf { it.first == key }?.second?.cancel()
        _jobs.update { list -> list.filter { it.key != key } }
    }

    private fun enqueue(context: Context, song: Song) {
        val app = context.applicationContext
        if (jobOf(_jobs.value, song) != null) return
        _jobs.update { it + GenerateJob(song, waitingExtension = Extensions.asr(app).state.value != ExtensionState.Ready) }
        if (worker?.isActive != true) worker = scope.launch { work(app) }
    }

    private suspend fun work(context: Context) {
        val extension = Extensions.asr(context)
        while (_jobs.value.isNotEmpty()) {
            // 用户暂停的就一直等，接着下完了还会自动做；下载出错要说出来，删掉扩展就算不做了
            val state = extension.state.first { it !is ExtensionState.Downloading && !(it is ExtensionState.Paused && it.reason.isEmpty()) }
            if (state != ExtensionState.Ready) {
                if (state is ExtensionState.Paused) _jobs.value.firstOrNull()?.let { tell(GenerateResult(it.song, false, state.reason)) }
                _jobs.value = emptyList()
                return
            }
            _jobs.update { list -> list.map { it.copy(waitingExtension = false) } }
            val next = _jobs.value.firstOrNull() ?: return
            val job = scope.launch { generate(context, next) }
            running = next.key to job
            job.join()
            running = null
            _jobs.update { list -> list.filter { it.key != next.key } }
            // 等上一个识别进程退干净，再开下一个
            delay(500)
        }
    }

    private suspend fun generate(context: Context, job: GenerateJob) {
        val song = job.song
        fun progress(value: Float) = _jobs.update { list -> list.map { if (it.key == job.key) it.copy(progress = value) else it } }
        progress(0f)
        val files = Extensions.files(context, video = BiliMusic.isBili(song))
        val result = try {
            if (!AsrJob.enoughMemory(context, files.model.memory)) AsrResult(AsrOutcome.NO_MEMORY, "开始前可用内存不够")
            else {
                val (address, headers) = withContext(Dispatchers.IO) { sound(context, song) }
                AsrClient.run(context, AsrRequest(song.nm, address, headers, GeneratedLyrics.file(context, song).path, files), ::progress)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AsrResult(if (song.isLocal) AsrOutcome.BAD_FILE else AsrOutcome.BAD_SOUND, e.toString())
        }
        if (result.detail.isNotEmpty()) AppLog.warn("LyricGenerator", "生成失败：${result.outcome} ${result.detail}")
        if (result.outcome == AsrOutcome.CANCELLED) return
        val success = result.outcome == AsrOutcome.DONE
        if (success && !AppVisibility.foreground) AsrService.notifyDone(context, song.nm)
        tell(GenerateResult(song, success, message(result.outcome, files.model)))
    }

    private fun tell(result: GenerateResult) { _results.tryEmit(result) }

    internal fun message(outcome: AsrOutcome, model: AsrModel = AsrModel.SENSE): String = when (outcome) {
        AsrOutcome.DONE -> tr("字幕和歌词生成好了，可能有错")
        AsrOutcome.NO_SPEECH -> tr("没听到人声，可能是纯音乐")
        AsrOutcome.NO_MEMORY ->
            if (model == AsrModel.SENSE) tr("可用内存不够，关掉一些软件再试") else tr("可用内存不够，关掉一些软件再试，或者在「扩展功能」里换成标准版")
        AsrOutcome.UNSUPPORTED -> tr("这台设备用不了这个扩展")
        AsrOutcome.BAD_SOUND -> tr("没能取到声音，请检查网络后再试")
        AsrOutcome.BAD_FILE -> tr("这个文件里的声音打不开")
        AsrOutcome.FAILED -> tr("没有生成成功，请再试一次")
        AsrOutcome.CANCELLED -> tr("已取消")
    }

    /** 去哪里读这首歌的声音：手机上有就用手机上的，没有就在线取，音质最低的就够听清了。 */
    private suspend fun sound(context: Context, song: Song): Pair<String, Map<String, String>> {
        if (song.isLocal) return localAddress(context, PlayerApp.instance.localLibrary, song).toString() to emptyMap()
        DownloadIndex.get(song)?.audioUri?.let { saved ->
            val uri = android.net.Uri.parse(saved).let { if (it.scheme == null) android.net.Uri.fromFile(java.io.File(saved)) else it }
            val readable = runCatching { context.contentResolver.openFileDescriptor(uri, "r")!!.close() }.isSuccess
            if (readable) return uri.toString() to emptyMap()
        }
        val audio = if (BiliMusic.isBili(song)) BiliAudio().let { it.resolve(song, it.qualities(song).minBy { quality -> quality.rank }) }
        else SongQualityRepository().resolvePlayback(song, "standard") ?: throw IOException("取不到播放地址")
        return audio.url to audio.headers
    }

    private val WITHOUT_VOICE = Regex("伴奏|instrumental|off[ _-]?vocal|カラオケ", RegexOption.IGNORE_CASE)
}
