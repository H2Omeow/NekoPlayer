package top.nekoh2o.player.data.repo

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class LocalStoreTest {
    private val songs = List(4) { Song(it.toLong() + 1, "歌${it + 1}", "歌手") }
    private val store = LocalStore(RuntimeEnvironment.getApplication()).apply {
        playlists += Playlist("a", "甲", songs.toMutableList())
        playlists += Playlist("b", "乙", songs.toMutableList())
        savePlaylists()
    }

    private fun saved() = LocalStore(RuntimeEnvironment.getApplication()).playlists.associate { list -> list.id to list.songs.map { it.id } }

    /** 列表还没刷新时又点了一次，以前会把后面那首也删掉。 */
    @Test
    fun `removing twice takes only the song that was tapped`() {
        repeat(2) { store.removeFromPlaylist("a", 1, songs[1]) }
        assertEquals(mapOf("a" to listOf(1L, 3L, 4L), "b" to listOf(1L, 2L, 3L, 4L)), saved())
    }

    @Test
    fun `deleting twice takes only the playlist that was tapped`() {
        repeat(2) { store.deletePlaylist("a") }
        assertEquals(setOf("b"), saved().keys)
    }

    /** 云端同步会改变歌单的顺序，所以按编号找，不按位置。 */
    @Test
    fun `a song goes into the chosen playlist even after the order changed`() {
        val song = Song(9, "新歌", "歌手")
        store.replacePlaylists(store.playlists.reversed(), emptyList())
        assertTrue(store.addToPlaylist("a", song))
        assertFalse("已经有了就不再加", store.addToPlaylist("a", song))
        assertFalse("歌单已经不在了", store.addToPlaylist("gone", song))
        assertEquals(mapOf("a" to listOf(1L, 2L, 3L, 4L, 9L), "b" to listOf(1L, 2L, 3L, 4L)), saved())
    }

    /** 公开着的歌单靠这个通知取消公开：只有用户自己删的才算，云端同步覆盖不算。 */
    @Test
    fun `only playlists the user deleted are reported`() = runBlocking {
        val deleted = mutableListOf<String>()
        val watching = launch(Dispatchers.Unconfined) { store.deletedPlaylists.collect { deleted += it } }
        store.replacePlaylists(store.playlists.filter { it.id == "a" }, emptyList())
        store.deletePlaylist("gone")
        assertEquals(emptyList<String>(), deleted)
        repeat(2) { store.deletePlaylist("a") }
        assertEquals(listOf("a"), deleted)
        watching.cancel()
    }
}
