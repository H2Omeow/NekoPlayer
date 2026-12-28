package top.nekoh2o.player.data.sync

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import top.nekoh2o.player.data.local.LocalMedia
import top.nekoh2o.player.data.local.localSong
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.social.PlaylistPublisher

/** 一首本地歌在云端歌单里的样子；桌面端 local_sync_test.dart 用的是同一份。 */
internal const val LOCAL_HASH = "f4565e7f8c4ef5bd3123413ded998454"
internal val LOCAL_ENTRY = Json.parseToJsonElement(
    """{"id":"local:$LOCAL_HASH","nm":"夜曲","ar":"猫","source":"local","hash":"$LOCAL_HASH",
      "local":{"name":"猫 - 夜曲.flac","size":98300000,"kind":"audio","album":"十一月","duration":225400,
      "format":"FLAC","bitrate":2800123,"sampleRate":96000,"bitDepth":24}}"""
).jsonObject

class LocalSongSyncTest {
    private val media = LocalMedia(
        name = "猫 - 夜曲.flac", size = 98_300_000, album = "十一月", duration = 225_400, format = "FLAC",
        bitrate = 2_800_123, sampleRate = 96_000, bitDepth = 24
    )
    private val song = localSong(LOCAL_HASH, "夜曲", "猫", media)

    private fun JsonObject.with(key: String, value: JsonElement) = JsonObject(this + (key to value))
    private fun decode(vararg items: JsonElement) = SyncCodec.decodeSongs(JsonArray(items.toList()))

    @Test fun `a local song is written the way both apps agreed on`() {
        assertEquals(LOCAL_ENTRY, SyncCodec.encodeSong(song))
        assertEquals(listOf(song), decode(LOCAL_ENTRY).songs)
        assertEquals("local:$LOCAL_HASH", songKey(song))
        // 旧的安卓版只原样保留编号不是数字的歌
        assertNull((LOCAL_ENTRY["id"] as JsonPrimitive).content.toLongOrNull())
    }

    @Test fun `a playlist with online and local songs survives the trip`() {
        val list = Playlist("p", "歌单", mutableListOf(Song(1, "在线", "歌手"), song))
        assertEquals(listOf(list), SyncCodec.decodePlaylists(SyncCodec.encodePlaylists(listOf(list))).playlists)
    }

    @Test fun `damaged local entries are kept as they are`() {
        val odd = listOf(
            LOCAL_ENTRY.with("hash", JsonPrimitive("nope")),
            JsonObject(LOCAL_ENTRY - "local"),
            LOCAL_ENTRY.with("local", JsonObject(mapOf("size" to JsonObject(emptyMap()))))
        )
        val decoded = decode(*odd.toTypedArray())
        assertEquals(emptyList<Song>(), decoded.songs)
        assertEquals(JsonArray(odd), SyncCodec.encodeSongs(decoded.songs, decoded.foreign))
    }

    @Test fun `unknown fields inside the local part are kept`() {
        val newer = LOCAL_ENTRY.with("local", LOCAL_ENTRY.getValue("local").jsonObject.with("lyricId", JsonPrimitive("x")))
        val decoded = decode(newer).songs.single()
        assertEquals(newer, SyncCodec.encodeSong(decoded))
        assertEquals("本机的和云端的合并时也不丢", newer, SyncCodec.encodeSong(SyncMerge.songs(listOf(song), listOf(decoded)).single()))
    }

    @Test fun `merging learns that another device already uploaded the file`() {
        val uploaded = song.copy(local = media.copy(cloudId = "c1"))
        assertEquals(listOf(uploaded), SyncMerge.songs(listOf(song), listOf(uploaded)))
        assertEquals(listOf(uploaded), SyncMerge.songs(listOf(uploaded), listOf(song)))
        assertEquals("c1", SyncCodec.encodeSong(uploaded).jsonObject.getValue("local").jsonObject.getValue("cloudId").let { (it as JsonPrimitive).content })
    }

    @Test fun `online songs are written exactly as before`() {
        val online = SyncCodec.encodeSong(Song(1, "在线", "歌手")).jsonObject
        assertTrue("local" !in online)
        assertEquals(JsonPrimitive(1), online["id"])
    }

    /** 公开的歌单别人看得到，本地文件的名字不能出现在里面。 */
    @Test fun `local songs never go into a public playlist`() {
        val online = Song(1, "在线", "歌手")
        val other = Json.parseToJsonElement("""{"id":"x","source":"other"}""")
        val (songs, foreign) = PlaylistPublisher.shareable(
            Playlist("p", "歌单", mutableListOf(online, song), listOf(other, LOCAL_ENTRY.with("hash", JsonPrimitive("nope"))))
        )
        assertEquals(listOf(online), songs)
        assertEquals(listOf(other), foreign)
    }
}
