package top.nekoh2o.player.data.repo

import java.io.IOException
import java.lang.reflect.Proxy
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import top.nekoh2o.player.data.model.DetailSong
import top.nekoh2o.player.data.model.NcTrackId
import top.nekoh2o.player.data.model.PlaylistDetail
import top.nekoh2o.player.data.model.PlaylistDetailResp
import top.nekoh2o.player.data.model.SongDetailResp
import top.nekoh2o.player.data.net.MusicApi

class MusicRepositoryTest {
    private val asked = mutableListOf<List<Long>>()
    private var detailCode = 200

    /** 只回答用到的接口，别的一调用就报错。 */
    private fun repo(playlist: PlaylistDetailResp) = MusicRepository(
        Proxy.newProxyInstance(javaClass.classLoader, arrayOf(MusicApi::class.java)) { _, method, args ->
            when (method.name) {
                "playlistDetail" -> playlist
                "songDetail" -> {
                    val ids = (args[0] as String).split(',').map { it.toLong() }
                    asked += ids
                    SongDetailResp(detailCode, ids.map { DetailSong(it, "歌$it") })
                }
                else -> error("没想到会调用 ${method.name}")
            }
        } as MusicApi
    )

    private fun playlist(total: Int, given: Int) = PlaylistDetailResp(
        200, PlaylistDetail("歌单", (1L..given).map { DetailSong(it, "歌$it") }, (1L..total).map { NcTrackId(it) })
    )

    /** 接口一次只给前面几十首，以前歌单里就只看得到这些。 */
    @Test
    fun `every song of a long playlist is loaded in order`() = runBlocking {
        val songs = repo(playlist(total = 1230, given = 30)).playlistTracks(1)
        assertEquals((1L..1230).toList(), songs.map { it.id })
        assertEquals("一次问太多会被拒绝", listOf(500, 500, 200), asked.map { it.size })
    }

    @Test
    fun `a playlist that comes complete needs no further request`() = runBlocking {
        assertEquals(listOf(1L, 2L), repo(playlist(total = 2, given = 2)).playlistTracks(1).map { it.id })
        assertTrue(asked.isEmpty())
    }

    @Test
    fun `failing is not the same as an empty playlist`() {
        fun failure(playlist: PlaylistDetailResp) = runBlocking {
            try {
                repo(playlist).playlistTracks(1)
                fail("应该说明没有取到")
            } catch (_: IOException) {
            }
        }
        failure(PlaylistDetailResp(code = 502))
        detailCode = 502
        failure(playlist(total = 40, given = 30))
        assertTrue(runBlocking { repo(PlaylistDetailResp(200, PlaylistDetail("空的"))).playlistTracks(1) }.isEmpty())
    }
}
