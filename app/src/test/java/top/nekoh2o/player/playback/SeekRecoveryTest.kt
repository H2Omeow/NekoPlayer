package top.nekoh2o.player.playback

import android.net.Uri
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.BaseRenderer
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.util.concurrent.ConcurrentHashMap
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.SocketPolicy
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowSystemClock
import java.time.Duration

/** 拖动进度条后地址断掉：真的 ExoPlayer 连本机的假服务器。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class SeekRecoveryTest {
    /** 60 秒的静音 WAV，能按位置跳转。 */
    private val audio = ByteArrayOutputStream().also { bytes ->
        val rate = 8000; val size = rate * 2 * 60
        DataOutputStream(bytes).run {
            fun le(value: Int, width: Int) = repeat(width) { write(value shr (8 * it)) }
            writeBytes("RIFF"); le(36 + size, 4); writeBytes("WAVEfmt "); le(16, 4); le(1, 2); le(1, 2)
            le(rate, 4); le(rate * 2, 4); le(2, 2); le(16, 2); writeBytes("data"); le(size, 4); write(ByteArray(size))
        }
    }.toByteArray()

    private val server = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val from = request.getHeader("Range")?.removePrefix("bytes=")?.substringBefore('-')?.toInt() ?: 0
                if (request.path == "/edge" && from > 0) return MockResponse().setSocketPolicy(SocketPolicy.DISCONNECT_AFTER_REQUEST)
                // 慢一点，拖动时后面还没下载好
                return MockResponse().setResponseCode(206)
                    .setHeader("Content-Range", "bytes $from-${audio.lastIndex}/${audio.size}")
                    .setBody(Buffer().write(audio, from, audio.size - from)).throttleBody(16_384, 100, java.util.concurrent.TimeUnit.MILLISECONDS)
            }
        }
        start()
    }

    /** 不出声，有数据就算能放。 */
    private class Silent : BaseRenderer(C.TRACK_TYPE_AUDIO) {
        override fun getName() = "silent"
        override fun supportsFormat(format: Format) = RendererCapabilities.create(C.FORMAT_HANDLED)
        override fun render(positionUs: Long, elapsedRealtimeUs: Long) = Unit
        override fun isReady() = isSourceReady
        override fun isEnded() = false
    }

    private fun seekOnBrokenEdge(policy: (MutableSet<String>) -> BrokenAddressPolicy): ExoPlayer {
        val broken: MutableSet<String> = ConcurrentHashMap.newKeySet()
        val addresses = listOf("/edge", "/own").map { server.url(it).toString() }
        val source = ResolvingDataSource.Factory(DefaultHttpDataSource.Factory()) { spec ->
            spec.buildUpon().setUri(Uri.parse(addresses.first { it !in broken })).build()
        }
        val player = ExoPlayer.Builder(RuntimeEnvironment.getApplication())
            .setRenderersFactory { _, _, _, _, _ -> arrayOf(Silent()) }
            .setMediaSourceFactory(DefaultMediaSourceFactory(source).setLoadErrorHandlingPolicy(policy(broken))).build()
        player.setMediaItem(MediaItem.fromUri("neko:1"))
        player.prepare()
        player.waitUntil { playbackState == Player.STATE_READY }
        player.seekTo(50_000)
        player.waitUntil { playbackState == Player.STATE_READY && bufferedPosition > 50_000 || playbackState == Player.STATE_IDLE }
        return player
    }

    private fun ExoPlayer.waitUntil(done: ExoPlayer.() -> Boolean) {
        repeat(1500) {
            if (done()) return
            ShadowSystemClock.advanceBy(Duration.ofMillis(10))
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(10)
        }
        throw AssertionError("等太久了：state=$playbackState position=$currentPosition buffered=$bufferedPosition")
    }

    @Test
    fun `an address that breaks after seeking is replaced`() {
        val player = seekOnBrokenEdge { broken -> BrokenAddressPolicy { broken += it } }
        assertEquals(Player.STATE_READY, player.playbackState)
        assertEquals(50_000, player.currentPosition)
        assertTrue(generateSequence { server.takeRequest(0, java.util.concurrent.TimeUnit.SECONDS) }.any { it.path == "/own" })
        player.release(); server.shutdown()
    }

    @Test
    fun `without moving on the player stops and only prepare brings it back`() {
        val player = seekOnBrokenEdge { BrokenAddressPolicy { } }
        assertEquals("一直用坏地址就会停住", Player.STATE_IDLE, player.playbackState)
        player.seekTo(10)
        assertEquals("只拖动救不回来", Player.STATE_IDLE, player.playbackState)
        player.seekTo(0); player.prepare()
        player.waitUntil { playbackState == Player.STATE_READY }
        player.release(); server.shutdown()
    }
}
