package top.nekoh2o.player.ui.screens.video

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlin.random.Random
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.bilibili.SteinChoice
import top.nekoh2o.player.data.bilibili.SteinNode
import top.nekoh2o.player.i18n.NekoI18n.tr

/**
 * 互动视频的进度：当前剧情节点、变量和走过的路。
 * 只管「该不该出选项、选了去哪」，取数据和播放由外面传进来的函数完成。
 */
@Stable
class SteinPlay(
    private val scope: CoroutineScope,
    private val fetch: suspend (edgeId: Long) -> SteinNode,
    /** 播放某一段：cid 和起始位置。 */
    private val play: (cid: Long, startMs: Long) -> Unit,
    private val pause: () -> Unit,
    private val random: () -> Double = { Random.nextInt(1, 101).toDouble() }
) {
    private class Step(val node: SteinNode, val cid: Long, val vars: Map<String, Double>, val askedAtMs: Long)

    var node by mutableStateOf<SteinNode?>(null)
        private set
    var vars by mutableStateOf<Map<String, Double>>(emptyMap())
        private set
    /** 现在要显示的选项；空表示不用选。 */
    var choices by mutableStateOf<List<SteinChoice>>(emptyList())
        private set
    /** 倒计时剩余毫秒；0 表示没有倒计时。 */
    var countdownMs by mutableLongStateOf(0)
        private set
    /** 走到结局并播完了。 */
    var finished by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var canGoBack by mutableStateOf(false)
        private set

    private val path = ArrayDeque<Step>()
    private var cid = 0L
    private var rootCid = 0L
    private var asked = false
    private var askedAtMs = 0L
    /** 剧情还没取回来这一段就播完了：记下位置，取到后马上接着走。 */
    private var endedAtMs: Long? = null
    private var loading: Job? = null
    private var countdown: Job? = null
    private var retry: (() -> Unit)? = null

    /** 要显示给用户看的变量，如「好感度 3」。 */
    val shownVars: List<Pair<String, Double>>
        get() = node?.variables.orEmpty().filter { it.shown && it.name.isNotBlank() }.map { it.name to (vars[it.id] ?: it.value) }

    fun start(cid: Long) {
        rootCid = cid
        path.clear()
        canGoBack = false
        vars = emptyMap()
        enter(edgeId = 0, cid = cid)
    }

    fun restart() = start(rootCid)

    private fun reset() {
        countdown?.cancel()
        choices = emptyList()
        countdownMs = 0
        finished = false
        error = null
        asked = false
        askedAtMs = 0
        endedAtMs = null
    }

    private fun enter(edgeId: Long, cid: Long) {
        reset()
        this.cid = cid
        node = null
        play(cid, 0)
        loadNode(edgeId)
    }

    private fun loadNode(edgeId: Long) {
        loading?.cancel()
        error = null
        retry = { loadNode(edgeId) }
        loading = scope.launch {
            try {
                val next = fetch(edgeId)
                // 已经有的变量保留当前值；随机变量每进一段重新取一次
                vars = vars + next.variables.filter { it.random || it.id !in vars }
                    .associate { it.id to if (it.random) random() else it.value }
                node = next
                endedAtMs?.let { endedAtMs = null; onEnded(it) }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                error = tr("剧情加载失败：{reason}", "reason" to (e.message ?: ""))
            }
        }
    }

    fun retry() { retry?.invoke() }

    /** 播放进度变化时调用，到时间就出选项。 */
    fun onProgress(positionMs: Long, durationMs: Long) {
        if (asked || durationMs <= 0) return
        val question = node?.question ?: return
        if (question.silent || node?.isLeaf == true) return
        if (positionMs >= durationMs - question.startBeforeEndMs.coerceAtLeast(END_SLACK_MS)) {
            askedAtMs = positionMs
            ask()
        }
    }

    fun onEnded(positionMs: Long) {
        val current = node ?: run { endedAtMs = positionMs; return }
        val question = current.question
        when {
            question == null || current.isLeaf -> finished = true
            question.silent -> defaultChoice(available())?.let(::choose) ?: run { finished = true }
            !asked -> { askedAtMs = positionMs; ask() }
        }
    }

    private fun available(): List<SteinChoice> =
        node?.question?.choices.orEmpty().filter { SteinScript.test(it.condition, vars) }

    private fun defaultChoice(from: List<SteinChoice>) = from.firstOrNull { it.isDefault } ?: from.firstOrNull()

    private fun ask() {
        asked = true
        val question = node?.question ?: return
        val options = available().ifEmpty { question.choices }
        choices = options
        if (question.pause) pause()
        if (question.durationMs > 0) {
            countdown = scope.launch {
                countdownMs = question.durationMs
                while (countdownMs > 0) {
                    delay(100)
                    countdownMs = (countdownMs - 100).coerceAtLeast(0)
                }
                defaultChoice(options)?.let(::choose)
            }
        }
    }

    fun choose(choice: SteinChoice) {
        val from = node ?: return
        path.addLast(Step(from, cid, vars, askedAtMs))
        canGoBack = true
        vars = SteinScript.apply(choice.action, vars)
        enter(choice.edgeId, choice.cid)
    }

    /** 回到上一次选择之前一点点，重新选。 */
    fun back() {
        val step = path.removeLastOrNull() ?: return
        canGoBack = path.isNotEmpty()
        loading?.cancel()
        reset()
        node = step.node
        vars = step.vars
        cid = step.cid
        play(step.cid, (step.askedAtMs - BACK_LEAD_MS).coerceAtLeast(0))
    }

    private companion object {
        /** 配置成「片尾出现」时也提前一点点出，免得先闪一下播放完毕。 */
        const val END_SLACK_MS = 250L
        const val BACK_LEAD_MS = 3000L
    }
}
