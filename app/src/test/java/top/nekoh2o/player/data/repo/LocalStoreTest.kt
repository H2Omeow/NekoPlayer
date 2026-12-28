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
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import top.nekoh2o.player.data.local.LocalMedia
import top.nekoh2o.player.data.local.localSong
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.sync.LOCAL_ENTRY
import top.nekoh2o.player.data.sync.LOCAL_HASH
import top.nekoh2o.player.data.sync.SyncSection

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

    // ---------- 本地文件 ----------

    private val local = localSong(LOCAL_HASH, "夜曲", "猫", LocalMedia(name = "夜曲.flac", size = 5))

    /** 旧版本从云端收到本地歌曲时看不懂，原样存着；升级以后要出现在列表里。 */
    @Test
    fun `local songs an older version could not read show up after the update`() {
        val app = RuntimeEnvironment.getApplication()
        val other = JsonPrimitive("看不懂的")
        store.replaceFavorites(songs.take(1), listOf(LOCAL_ENTRY, other))
        store.replaceHistory(emptyList(), listOf(LOCAL_ENTRY))
        store.replacePlaylists(listOf(Playlist("a", "甲", songs.take(2).toMutableList(), listOf(other, LOCAL_ENTRY))), emptyList())
        val updated = LocalStore(app)
        assertEquals(listOf("歌1", "夜曲"), updated.favorites.map { it.nm })
        assertEquals(listOf<JsonElement>(other), updated.foreignFavorites)
        assertEquals(listOf("夜曲"), updated.history.map { it.nm })
        assertEquals(listOf("歌1", "歌2", "夜曲"), updated.playlists.single().songs.map { it.nm })
        assertEquals(listOf<JsonElement>(other), updated.playlists.single().foreignSongs)
        assertEquals(listOf(LOCAL_HASH), updated.localSongs().map { it.hash })
        assertEquals("改好以后就存下来了", updated.favorites, LocalStore(app).favorites)
    }

    @Test
    fun `an uploaded file is remembered everywhere it is used`() = runBlocking {
        store.replaceFavorites(listOf(local), emptyList())
        store.addToPlaylist("a", local)
        store.addToPlaylist("b", local)
        val touched = mutableListOf<SyncSection>()
        val watching = launch(Dispatchers.Unconfined) { store.changes.collect { touched += it } }
        repeat(2) { store.setCloudId(LOCAL_HASH, "c1") }
        store.setCloudId("0".repeat(32), "c2")
        watching.cancel()
        assertEquals("只改到的才同步，再记一遍不算改", listOf(SyncSection.FAVORITES, SyncSection.PLAYLISTS), touched)
        val saved = LocalStore(RuntimeEnvironment.getApplication())
        assertEquals("c1", saved.favorites.single().local?.cloudId)
        assertEquals(listOf("c1", "c1"), saved.playlists.map { it.songs.last().local?.cloudId })
    }
}
