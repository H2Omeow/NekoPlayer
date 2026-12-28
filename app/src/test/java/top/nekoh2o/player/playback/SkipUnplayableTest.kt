package top.nekoh2o.player.playback

import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.ExoPlayer
import java.io.IOException
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 列表里有放不了的歌：真的 ExoPlayer 连本机的假服务器。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class SkipUnplayableTest {
    private val audio = silentWav(20)
    private val server = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val from = request.getHeader("Range")?.removePrefix("bytes=")?.substringBefore('-')?.toInt() ?: 0
                return MockResponse().setResponseCode(206)
                    .setHeader("Content-Range", "bytes $from-${audio.lastIndex}/${audio.size}")
                    .setBody(Buffer().write(audio, from, audio.size - from))
            }
        }
        start()
    }

    /** 断网时谁都取不到；[gone] 里的是确定没有地址的。 */
    @Volatile private var offline = false
    private val gone = mutableSetOf<Int>()
    private val skipped = mutableListOf<Int>()
    private var swapping = false
    private lateinit var player: ExoPlayer

    private fun play(count: Int, start: Int = 0, position: Long = 0) {
        val source = ResolvingDataSource.Factory(DefaultHttpDataSource.Factory()) { spec ->
            if (spec.uri.schemeSpecificPart.toInt() in gone) throw UnplayableSongException("没有版权")
            if (offline) throw IOException("没有网络")
            spec.buildUpon().setUri(server.url("/song").toString()).build()
        }
        player = silentPlayer(source, BrokenAddressPolicy { })
        player.addListener(SkipUnplayable(player, { !swapping }) { index, _ -> skipped += index })
        player.setMediaItems(List(count) { MediaItem.fromUri("neko:$it") }, start, position)
        player.prepare()
        player.play()
    }

    @After fun tearDown() {
        player.release()
        server.shutdown()
    }

    @Test fun `放不了的跳过去，停在能放的那首`() {
        gone += setOf(1, 2, 3, 4, 5)
        play(8, start = 1)
        player.waitUntil { ready && currentMediaItemIndex == 6 }
        assertEquals(listOf(1, 2, 3, 4, 5), skipped)
        assertTrue(player.playWhenReady)
    }

    @Test fun `一首都放不了时停下来，不会一直绕圈`() {
        gone += 0..3
        play(4, start = 2)
        player.repeatMode = Player.REPEAT_MODE_ALL
        player.waitUntil { stopped && skipped.size == 3 && currentMediaItemIndex == 2 }
        assertEquals(listOf(2, 3, 0), skipped)
    }

    @Test fun `断网时只试几首就退回原来那首和当时的位置，网好了按播放接着放`() {
        play(14, start = 4, position = 12_000)
        player.waitUntil { ready }
        offline = true
        // 播放器会往后多取约 50 秒，每首 20 秒；跳得够远才一定没存过
        player.seekTo(10, 0)
        player.waitUntil { stopped && currentMediaItemIndex == 10 && skipped.size == 2 }
        assertNotNull(player.playerError)
        offline = false
        player.prepare()
        player.waitUntil { ready && currentMediaItemIndex == 10 }
    }

    @Test fun `单曲循环和暂停时不换歌`() {
        gone += 1
        play(3, start = 1)
        player.repeatMode = Player.REPEAT_MODE_ONE
        player.waitUntil { stopped }
        assertEquals(1, player.currentMediaItemIndex)
        player.repeatMode = Player.REPEAT_MODE_OFF
        player.pause()
        player.prepare()
        player.waitUntil { stopped }
        assertEquals(1, player.currentMediaItemIndex)
        assertTrue(skipped.isEmpty())
    }

    @Test fun `和视频换声音的途中不换歌`() {
        gone += 0
        swapping = true
        play(2)
        player.waitUntil { stopped }
        assertEquals(0, player.currentMediaItemIndex)
    }

    /** 以前停在放不了的那首之后，按上一首、下一首都没有反应。 */
    @Test fun `出错停住后，用户切歌能重新加载`() {
        gone += 2
        play(3, start = 2)
        player.waitUntil { stopped }
        assertEquals("最后一首，没有下一首可换", 2, player.currentMediaItemIndex)
        player.seekToPreviousMediaItem()
        player.waitUntil { ready && currentMediaItemIndex == 1 }
    }

    @Test fun `能放的歌正常放，不受影响`() {
        play(2)
        player.waitUntil { ready }
        assertFalse(player.nextMediaItemIndex == C.INDEX_UNSET)
        assertTrue(skipped.isEmpty())
    }
}
