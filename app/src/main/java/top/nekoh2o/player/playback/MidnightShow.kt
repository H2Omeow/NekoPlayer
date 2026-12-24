package top.nekoh2o.player.playback

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.festival.FestivalStore
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.MidnightPlan
import top.nekoh2o.player.data.festival.MidnightTiming
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.festival.NewYear
import kotlin.math.abs

/** 零点时用哪个播放器放：视频页，或者音乐播放器。 */
interface MidnightPlayer {
    /** 比该开始的时候早这么多毫秒打开，加载好了先停在开头等。 */
    val early: Long
    val speed: Float

    /** 打开以后没有被用户关掉，也没有换成别的。 */
    val mine: Boolean

    /** 提前把播放地址取好。 */
    suspend fun prepare()

    /** 打开并从 [startMs] 开始，返回能直接控制的一方；放不了是 null。 */
    suspend fun open(startMs: Long): SoundSide?

    /** 放不了时换个办法，不用对齐；没有别的办法是 false。 */
    suspend fun rescue(): Boolean = false
}

/**
 * 踩点跨年：记住选了什么，算好时间，到点打开，和零点对齐一次。
 *
 * 电脑端的 `midnight_show.dart` 是同一套规则，改动时两边一起改。
 */
class MidnightShow(
    private val scope: CoroutineScope,
    private val store: FestivalStore,
    /** 这个计划用哪个播放器；没得放（服务器说没有推荐的视频）是 null。 */
    private val player: (MidnightPlan, MidnightVideo?) -> MidnightPlayer?,
    /** 选的那个放不了。 */
    private val trouble: (MidnightPlan) -> Unit,
    private val wait: suspend (Long) -> Unit = { delay(it) }
) {
    private val _plan = MutableStateFlow(store.plan)
    val plan: StateFlow<MidnightPlan?> = _plan

    private val _showing = MutableStateFlow(false)

    /** 到点了，已经打开；零点过后一会儿才算完。 */
    val showing: StateFlow<Boolean> = _showing
    private var show: Job? = null

    /** null 是取消。 */
    fun choose(plan: MidnightPlan?) {
        show?.cancel()
        _showing.value = false
        set(plan)
    }

    private fun set(plan: MidnightPlan?) {
        store.plan = plan
        _plan.value = plan
    }

    /** 一直等到点。时间或者设置变了，取消掉重新等就行，已经开场的不受影响。 */
    suspend fun follow(time: FestivalTime, video: MidnightVideo?) = _plan.collectLatest { plan ->
        if (plan != null && show?.isActive != true) await(plan, time, video)
    }

    private suspend fun await(plan: MidnightPlan, time: FestivalTime, video: MidnightVideo?) {
        fun left() = NewYear.left(plan.year, time.local())
        if (left() <= 0) return set(null)
        val player = player(plan, video) ?: return
        val at = if (plan.song != null) plan.at else video?.at ?: return
        var prepared = false
        while (true) {
            val until = MidnightTiming.untilStart(at, left(), player.speed) - player.early
            if (until <= 0) break
            if (until <= PREPARE_MS && !prepared) {
                prepared = true
                // 没取到也不要紧，到点会再试
                scope.launch { attempt { player.prepare() } }
            }
            // 等得越久越不准，分几次走近
            wait((if (prepared) until else until - PREPARE_MS).coerceIn(1, STEP_MS))
        }
        // 手机睡过了零点才醒来，就不放了
        if (left() <= 0) return set(null)
        show = scope.launch {
            _showing.value = true
            if (!start(player) { speed -> MidnightTiming.position(at, left(), speed) }) {
                _showing.value = false
                trouble(plan)
            }
            // 零点前后的画面要知道歌正在放，过一会儿才算完
            wait((left() + AFTER_MS).coerceAtLeast(0))
            _showing.value = false
            set(null)
        }
    }

    /** [should] 是按某个倍速现在该放到哪里。返回 false 是放不了。 */
    private suspend fun start(player: MidnightPlayer, should: (Float) -> Long): Boolean {
        val side = attempt { player.open(should(player.speed).coerceAtLeast(0)) }.getOrNull()
            ?: return attempt { player.rescue() }.getOrDefault(false)
        fun off() = should(side.speed) - side.positionMs
        if (!side.playing || abs(off()) > TOLERANCE_MS) {
            if (!cue(side, player) { should(side.speed) }) return !player.mine
            side.setGain(1f)
            side.play()
        }
        // 真正出声以后核对一次
        wait(SETTLE_MS)
        if (player.mine && side.playing && side.ready && abs(off()) > TOLERANCE_MS) {
            side.seekTo((should(side.speed) + (START_MS * side.speed).toLong()).coerceAtLeast(0))
        }
        return true
    }

    /**
     * 停在该放的地方，等到时间。开早了停在开头；晚了停在稍后一点，留出缓冲的时间，这样一放出来就是准的。
     * 返回 false 是一直没缓冲好，或者用户不看了。
     */
    private suspend fun cue(side: SoundSide, player: MidnightPlayer, should: () -> Long): Boolean {
        for (spare in SPARE_MS) {
            val target = (should() + (spare * side.speed).toLong()).coerceAtLeast(0)
            side.pause()
            if (side.positionMs != target) side.seekTo(target)
            var waited = 0L
            while (!side.ready) {
                if (!player.mine || waited >= PATIENCE_MS) return false
                wait(TICK_MS)
                waited += TICK_MS
            }
            val rest = ((target - should()) / side.speed).toLong() - START_MS
            // 缓冲比留的时间还久，就再往后挪一点
            if (rest < 0) continue
            wait(rest)
            break
        }
        return player.mine
    }

    private companion object {
        const val PREPARE_MS = 2 * 60_000L
        const val STEP_MS = 10 * 60_000L

        /** 差这么一点听不出来，不值得跳一下。 */
        const val TOLERANCE_MS = 150L

        /** 点播放到真正出声要的时间。 */
        const val START_MS = 100L

        /** 晚了要往后跳时，给缓冲留的时间；不够就用下一个。 */
        val SPARE_MS = longArrayOf(700, 2_000, 6_000)
        const val SETTLE_MS = 1_200L
        const val PATIENCE_MS = 10_000L
        const val TICK_MS = 20L

        /** 零点过后画面上还要放烟花、说新年快乐。 */
        const val AFTER_MS = 20_000L
    }
}
