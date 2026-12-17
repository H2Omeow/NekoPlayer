package top.nekoh2o.player.ui

import org.junit.Assert.assertEquals
import org.junit.Test
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.model.Song

class QueueInsertTest {
    private fun song(id: Long) = Song(id = id, nm = "歌 $id", ar = "歌手")
    private fun part(page: Int): Song {
        val id = BiliMusic.mediaId("BV1sample001", page)
        return Song(id = BiliMusic.stableId(id), nm = "P$page", ar = "UP", source = BiliMusic.SOURCE, hash = id, providerMediaId = id)
    }

    private val songs = listOf(song(1), song(2), song(3))
    private val parts = listOf(part(1), part(2))

    @Test
    fun `video goes right after the current song and the rest of the queue stays`() {
        val (queue, index) = insertIntoQueue(songs, 0, parts, 1)
        assertEquals(listOf(songs[0], parts[0], parts[1], songs[1], songs[2]), queue)
        assertEquals(2, index)
        assertEquals("BV1sample001" to 2, BiliMusic.parse(queue[index]))
    }

    @Test
    fun `opening the same video again reuses its place`() {
        val (queue, _) = insertIntoQueue(songs, 2, parts, 0)
        assertEquals(queue to 4, insertIntoQueue(queue, 0, parts, 1))
    }

    @Test
    fun `works with an empty queue and with nothing playing`() {
        assertEquals(parts to 1, insertIntoQueue(emptyList(), 0, parts, 1))
        assertEquals(parts + songs to 0, insertIntoQueue(songs, -1, parts, 0))
    }
}
