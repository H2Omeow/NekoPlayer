package top.nekoh2o.player.playback

import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.delay
import kotlin.math.abs

/** 换声音时的一方：视频播放器或音乐播放器。 */
interface SoundSide {
    /** 现在放到哪；要尽量准，两边靠它对齐。 */
    val positionMs: Long
    val durationMs: Long
    val speed: Float
    /** 在放，缓冲也算；暂停和放完了不算。 */
    val playing: Boolean
    /** 缓冲够了，点播放马上就能出声。 */
    val ready: Boolean

    fun play()
    fun pause()
    fun seekTo(ms: Long)

    /** 在它自己的音量上再乘 0 到 1。 */
    fun setGain(gain: Float)
}

/** 直接操作 ExoPlayer 的一方。 */
internal open class ExoSide(protected val player: ExoPlayer) : SoundSide {
    override val positionMs: Long get() = player.currentPosition.coerceAtLeast(0)
    override val durationMs: Long get() = player.duration.coerceAtLeast(0)
    override val speed: Float get() = player.playbackParameters.speed
    override val playing: Boolean
        get() = player.playWhenReady && player.playbackState.let { it == Player.STATE_READY || it == Player.STATE_BUFFERING }
    override val ready: Boolean get() = player.playbackState == Player.STATE_READY

    override fun play() = player.play()
    override fun pause() = player.pause()
    override fun seekTo(ms: Long) = player.seekTo(ms)
    override fun setGain(gain: Float) { player.volume = gain }
}

/**
 * 两边放的是同一段声音，把声音从 [from] 换到 [to] 而听不出来：
 * [to] 先静音跑起来，和 [from] 对齐，再用一瞬间把音量换过去。这期间一直是 [from] 在响。
 *
 * 电脑端的 `sound_handoff.dart` 是同一套做法，改动时两边一起改。
 */
class SoundHandoff(
    private val from: SoundSide,
    private val to: SoundSide,
    private val wait: suspend (Long) -> Unit = { delay(it) }
) {
    /** 点播放到真正出声要一点时间，提前这么多开始；多出来的再暂停一下补回来。 */
    private var earlyMs = 120L

    /**
     * [to] 已经停在 [startMs]。换好了返回 true；[from] 停着、快放完了，
     * 或者一直对不齐时返回 false，由调用方直接切。
     */
    suspend fun run(startMs: Long): Boolean {
        var target = startMs
        var marginMs = 600L
        repeat(5) { attempt ->
            val took = awaitReady(target) ?: return false
            if (!from.playing) return false
            if (reach(target)) {
                to.setGain(0f)
                to.play()
                if (align(target)) {
                    swap()
                    return true
                }
                to.pause()
            }
            if (!from.playing) return false
            if (attempt > 0) marginMs = took * 3 / 2 + 500
            target = from.positionMs + (marginMs * from.speed).toLong() + earlyMs
            if (from.durationMs > 0 && target > from.durationMs - 1000) return false
            to.seekTo(target)
        }
        return false
    }

    /**
     * 等 [to] 在 [target] 缓冲好；返回等了多久，太久或者不用等了是 null。
     * 这时声音还是 [from] 的，多等一会儿也没人发觉。
     */
    private suspend fun awaitReady(target: Long): Long? {
        var waited = 0L
        while (waited < MAX_WAIT_MS && from.playing) {
            // 换歌的命令可能还没执行到，位置对得上才是在说要放的这首
            if (to.ready && abs(to.positionMs - target) < 1000) return waited
            wait(TICK_MS)
            waited += TICK_MS
        }
        return null
    }

    /** 等 [from] 放到 [target] 前一点点。已经放过去了，或者中途被拖到别处时返回 false。 */
    private suspend fun reach(target: Long): Boolean {
        var waited = 0L
        while (waited < 12_000 && from.playing) {
            val gap = target - from.positionMs
            if (gap < 0 || gap > 6000) return false
            if (gap <= earlyMs * from.speed) return true
            wait(TICK_MS)
            waited += TICK_MS
        }
        return false
    }

    private suspend fun align(target: Long): Boolean {
        var waited = 0L
        while (to.positionMs < target + 40) {
            if (!from.playing || waited >= 1500) return false
            wait(TICK_MS)
            waited += TICK_MS
        }
        // 两边速度不一样时差距一直在变，对了也白对
        if (from.speed != to.speed) return true
        for (pass in 1..3) {
            wait(140)
            if (!from.playing) return false
            val ahead = to.positionMs - from.positionMs
            if (abs(ahead) <= TOLERANCE_MS * pass) return true
            if (ahead < 0) {
                earlyMs -= ahead
                return false
            }
            if (ahead > 2000) return false
            to.pause()
            wait((ahead / to.speed).toLong())
            to.play()
        }
        return false
    }

    private suspend fun swap() {
        val steps = 8
        for (step in 1..steps) {
            to.setGain(step.toFloat() / steps)
            from.setGain(1 - step.toFloat() / steps)
            if (step < steps) wait(15)
        }
    }

    companion object {
        /** 一开始让 [to] 等在多远之后：太近的话还没缓冲好就放过去了。 */
        const val LEAD_MS = 1500L
        private const val TICK_MS = 20L
        private const val MAX_WAIT_MS = 60_000L

        /** 差这么一点听不出来。 */
        private const val TOLERANCE_MS = 35L
    }
}
