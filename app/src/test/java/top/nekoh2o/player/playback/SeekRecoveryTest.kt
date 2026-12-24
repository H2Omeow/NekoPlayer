package top.nekoh2o.player.playback

import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.ExoPlayer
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
import org.robolectric.annotation.Config

/** 拖动进度条后地址断掉：真的 ExoPlayer 连本机的假服务器。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class SeekRecoveryTest {
    private val audio = silentWav(60)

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

    private fun seekOnBrokenEdge(policy: (MutableSet<String>) -> BrokenAddressPolicy): ExoPlayer {
        val broken: MutableSet<String> = ConcurrentHashMap.newKeySet()
        val addresses = listOf("/edge", "/own").map { server.url(it).toString() }
        val source = ResolvingDataSource.Factory(DefaultHttpDataSource.Factory()) { spec ->
            spec.buildUpon().setUri(Uri.parse(addresses.first { it !in broken })).build()
        }
        val player = silentPlayer(source, policy(broken))
        player.setMediaItem(MediaItem.fromUri("neko:1"))
        player.prepare()
        player.waitUntil { playbackState == Player.STATE_READY }
        player.seekTo(50_000)
        player.waitUntil { playbackState == Player.STATE_READY && bufferedPosition > 50_000 || playbackState == Player.STATE_IDLE }
        return player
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
