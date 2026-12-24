package top.nekoh2o.player.playback

import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 视频和音乐换声音：按假时钟走，每毫秒都听一下有没有断。 */
class SoundHandoffTest {
    private var now = 0L

    /** 点播放后隔 [startDelay] 才真正出声，跳转后隔 [loading] 才缓冲好。 */
    private inner class Side(
        private var at: Long,
        private val startDelay: Long = 0,
        private val loading: Long = 0,
        override val speed: Float = 1f
    ) : SoundSide {
        private var since = 0L
        private var readyAt = now + loading
        var volume = 1f
        var seeks = 0
        override var durationMs = 300_000L
        override var playing = false
        override val ready get() = now >= readyAt
        override val positionMs get() = if (playing && now > since) at + ((now - since) * speed).toLong() else at
        val heard get() = if (playing && now >= since) volume else 0f

        override fun play() {
            if (playing) return
            playing = true
            since = maxOf(readyAt, now) + startDelay
        }

        override fun pause() {
            at = positionMs
            playing = false
        }

        override fun seekTo(ms: Long) {
            seeks++
            at = ms
            since = now + startDelay
            readyAt = now + loading
        }

        override fun setGain(gain: Float) { volume = gain }
    }

    private lateinit var video: Side
    private lateinit var music: Side

    private fun prepare(startDelay: Long = 0, loading: Long = 0, videoSpeed: Float = 1f) {
        now = 0
        video = Side(40_000, speed = videoSpeed).apply { play() }
        music = Side(40_000 + (SoundHandoff.LEAD_MS * videoSpeed).toLong(), startDelay, loading)
    }

    private fun run(onTick: () -> Unit = {}): Boolean = runBlocking {
        SoundHandoff(video, music) { ms ->
            repeat(ms.toInt()) {
                now++
                onTick()
                if (video.playing) assertTrue("第 $now 毫秒没有声音", video.heard + music.heard > .9f)
            }
        }.run(music.positionMs)
    }

    private fun assertSwapped() {
        assertEquals(1f, music.volume)
        assertEquals(0f, video.volume)
        assertTrue(music.playing)
        assertTrue("差了 ${music.positionMs - video.positionMs}", abs(music.positionMs - video.positionMs) < 75)
    }

    @Test fun `出声快慢不同的手机上都对得齐，全程有声音`() {
        for (delay in listOf(0L, 60L, 200L, 450L)) {
            prepare(startDelay = delay, loading = 400)
            assertTrue("$delay", run())
            assertSwapped()
        }
    }

    @Test fun `缓冲太慢、视频已经放过去时换个更远的地方再等`() {
        prepare(startDelay = 50, loading = 2600)
        assertTrue(run())
        assertTrue(music.seeks > 0)
        assertSwapped()
    }

    @Test fun `中途拖了进度也能跟上`() {
        prepare(loading = 300)
        assertTrue(run { if (now == 500L) video.seekTo(120_000) })
        assertTrue(video.positionMs > 120_000)
        assertSwapped()
    }

    @Test fun `两边速度不一样时在对上的那一刻换`() {
        prepare(loading = 300, videoSpeed = 2f)
        assertTrue(run())
        assertEquals(1f, music.volume)
        assertTrue(abs(music.positionMs - video.positionMs) < 400)
    }

    @Test fun `视频暂停了、快放完了时不换，也不出声`() {
        prepare()
        assertFalse(run { if (now == 300L) video.pause() })
        assertFalse(music.playing)

        prepare(loading = 2000)
        video.durationMs = 43_000
        assertFalse(run())
        assertFalse(music.playing)
    }

    @Test fun `中途取消时视频照常响`() {
        prepare(loading = 2000)
        runCatching { run { if (now == 900L) throw CancellationException() } }
        assertEquals(1f, video.volume)
        assertFalse(music.playing)
    }

    @Test fun `音乐一直加载不出来时等一分钟就放弃`() {
        prepare(loading = 10_000_000)
        assertFalse(run())
        assertTrue(now in 59_000..61_000)
        assertFalse(music.playing)
    }

    @Test fun `播放器还停在上一首时不会拿它来对`() {
        prepare()
        music = Side(3_000)
        var applied = false
        val done = runBlocking {
            SoundHandoff(video, music) { ms ->
                repeat(ms.toInt()) {
                    now++
                    if (now == 200L) { music.seekTo(41_500); applied = true }
                    if (!applied) assertFalse(music.playing)
                }
            }.run(41_500)
        }
        assertTrue(done)
        assertSwapped()
    }
}
