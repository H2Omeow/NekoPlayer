package top.nekoh2o.player.recognize

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlin.math.abs
import kotlin.math.log10
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import top.nekoh2o.player.data.store.StoredJson
import top.nekoh2o.player.i18n.NekoI18n.tr

internal enum class ListenStage { IDLE, OPENING, WAITING, LISTENING, FOUND, MISSED, FAILED }

internal data class ListenState(
    val source: SoundSource = SoundSource.MICROPHONE,
    val stage: ListenStage = ListenStage.IDLE,
    /** 没认出来或出错时的说明。 */
    val message: String = "",
    val song: RecognizedSong? = null,
    /** 认出过的歌，新的在前。 */
    val history: List<RecognizedSong> = emptyList()
) {
    val busy get() = stage == ListenStage.OPENING || stage == ListenStage.WAITING || stage == ListenStage.LISTENING
}

/** 听歌识曲：一边录一边算声纹，录到第 4、8、12 秒各问一次，认出来就停。和桌面的 recognize_controller.dart 一样。 */
@Stable
internal class SongListener(
    private val scope: CoroutineScope,
    private val recognizer: SongRecognizer = SongRecognizer(),
    /** 用麦克风听时先把自己正在放的停下，返回的用来接着放；没在放返回 null。 */
    private val hush: () -> (() -> Unit)? = { null },
    load: () -> String? = { null },
    private val save: (String) -> Unit = {},
    work: CoroutineDispatcher = Dispatchers.Default,
    /** 等这么多毫秒再去拿新录到的声音。 */
    private val rest: suspend (Long) -> Unit = ::delay
) {
    @Serializable
    private data class Saved(val source: String = "", val songs: List<RecognizedSong> = emptyList())

    // 一次只在一个线程上算，声纹和下面的计数不用上锁
    @OptIn(ExperimentalCoroutinesApi::class)
    private val work = work.limitedParallelism(1)
    private val main = scope.coroutineContext.minusKey(Job)
    private var job: Job? = null

    var state by mutableStateOf(
        runCatching { StoredJson.decodeFromString<Saved>(load() ?: "{}") }.getOrDefault(Saved()).let { saved ->
            ListenState(
                SoundSource.entries.find { it.name == saved.source } ?: SoundSource.MICROPHONE,
                history = saved.songs.filter { it.title.isNotEmpty() }.take(MAX_HISTORY)
            )
        }
    )
        private set

    /** 现在有多响，0 到 1，只给动画用。 */
    var level by mutableFloatStateOf(0f)
        private set

    /** 录了多少，0 到 1。 */
    var progress by mutableFloatStateOf(0f)
        private set

    fun choose(source: SoundSource) {
        if (source == state.source) return
        stop()
        state = state.copy(source = source)
        store()
    }

    /** [open] 打开要听的声音，打不开给 null；[onDone] 在自己听完（不是被停下）以后调用。 */
    fun start(onDone: (ListenState) -> Unit = {}, open: suspend () -> SoundRecorder?) {
        val before = job
        before?.cancel()
        val source = state.source
        state = state.copy(stage = ListenStage.OPENING, message = "", song = null)
        level = 0f
        progress = 0f
        job = scope.launch {
            before?.join()
            val resume = if (source == SoundSource.MICROPHONE) hush() else null
            var recorder: SoundRecorder? = null
            try {
                val result = withContext(work) {
                    // 打开到一半被停下也要拿到手，不然没人去关它
                    recorder = withContext(NonCancellable) { open() }
                    listen(source, recorder ?: throw RecognizeException(
                        if (source == SoundSource.MICROPHONE) tr("打不开麦克风，可能有别的软件正在用") else tr("录不到手机放的声音，可以改用麦克风")
                    ))
                }
                state = if (result == null) state.copy(stage = ListenStage.MISSED) else state.copy(
                    stage = ListenStage.FOUND, song = result,
                    history = (listOf(result) + state.history.filterNot(result::sameSong)).take(MAX_HISTORY)
                )
                if (result != null) store()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                fail(if (failure is RecognizeException) failure.message.orEmpty() else tr("录音中断了，再试一次"))
            } finally {
                recorder?.close()
                level = 0f
                resume?.invoke()
            }
            onDone(state)
        }
    }

    private suspend fun listen(source: SoundSource, recorder: SoundRecorder): RecognizedSong? = coroutineScope {
        show(ListenStage.WAITING)
        val print = SongFingerprint()
        var found: RecognizedSong? = null
        var problem: RecognizeException? = null
        var asked = 0
        var waiting = 0
        var started = false
        // 有声音以前等一会儿：听手机放的时候，要留出切到别的软件去放的时间
        var left = if (source == SoundSource.MICROPHONE) 10_000L else 60_000L
        while (true) {
            rest(TICK)
            if (found != null || asked == ASK_AT.size && waiting == 0 && problem == null) break
            problem?.let { if (it.busy || asked == ASK_AT.size && waiting == 0) throw it }
            if (asked == ASK_AT.size) continue
            val sound = recorder.read() ?: throw RecognizeException(tr("录音中断了，再试一次"))
            left -= TICK
            if (!started) {
                if (sound.none { abs(it.toInt()) >= QUIET }) {
                    if (left > 0) continue
                    throw RecognizeException(
                        if (source == SoundSource.MICROPHONE) tr("没听到声音，检查一下麦克风")
                        else tr("没听到声音。没有在放，或者放声音的软件不让录，可以改用麦克风")
                    )
                }
                started = true
                left = 16_000L
                show(ListenStage.LISTENING)
            }
            print.add(sound)
            level = loudness(sound)
            progress = (print.milliseconds.toFloat() / ASK_AT.last()).coerceAtMost(1f)
            // 放到一半停了，录不满也用手上的问最后一次
            if (print.milliseconds < ASK_AT[asked] && left > 0) continue
            asked = if (left <= 0) ASK_AT.size else asked + 1
            if (print.peakCount < 10) continue
            waiting++
            launch {
                try {
                    recognizer.ask(print)?.let { if (found == null) found = it }
                    problem = null
                } catch (failure: RecognizeException) {
                    problem = failure
                } finally {
                    waiting--
                }
            }
        }
        coroutineContext.cancelChildren()
        found
    }

    private suspend fun show(stage: ListenStage) = withContext(main) { state = state.copy(stage = stage) }

    fun stop() {
        if (!state.busy) return
        job?.cancel()
        progress = 0f
        state = state.copy(stage = ListenStage.IDLE)
    }

    /** 还没开始就不行了，比如没给权限。 */
    fun fail(message: String) {
        state = state.copy(stage = ListenStage.FAILED, message = message)
    }

    fun remove(song: RecognizedSong) = restore(state.history.filterNot { it === song })

    /** 换成这些：清空，或者清空以后反悔。 */
    fun restore(songs: List<RecognizedSong>) {
        state = state.copy(history = songs)
        store()
    }

    private fun store() = save(StoredJson.encodeToString(Saved(state.source.name, state.history)))

    companion object {
        const val MAX_HISTORY = 50
        private const val TICK = 100L
        private val ASK_AT = intArrayOf(4000, 8000, 12000)

        /** 比这还轻的当成没有声音。 */
        private const val QUIET = 60

        private fun loudness(sound: ShortArray): Float {
            if (sound.isEmpty()) return 0f
            val power = sound.sumOf { it.toDouble() * it } / sound.size / (32768.0 * 32768)
            return ((10 * log10(power + 1e-9) + 50) / 45).toFloat().coerceIn(0f, 1f)
        }
    }
}
