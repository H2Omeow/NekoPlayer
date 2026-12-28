package top.nekoh2o.player.recognize

import java.io.IOException
import java.io.InterruptedIOException
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.HttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import top.nekoh2o.player.data.model.Song

internal const val NOTHING = """{"matches":[],"tagid":"x"}"""

internal fun answer(
    title: String = "海边的夏天", artist: String = "椰子汽水乐队", timeskew: Double = 0.0, pitch: Double = 0.0
) = """{"matches":[{"id":"1","offset":64.5,"timeskew":$timeskew,"frequencyskew":$pitch}],
    "track":{"title":"$title","subtitle":"$artist","images":{"coverart":"https://cover.example.test/1.jpg"}}}"""

class SongRecognizerTest {
    private val print = SongFingerprint().apply { add(testSound(64000)) }
    private val asked = mutableListOf<Triple<HttpUrl, String, JsonObject>>()

    private fun recognizer(status: Int, body: String) = SongRecognizer({ 1000 }) { address, language, sent ->
        asked += Triple(address, language, Json.parseToJsonElement(sent).jsonObject)
        status to body
    }

    private fun failure(recognizer: SongRecognizer): RecognizeException =
        runCatching { runBlocking { recognizer.ask(print) } }.exceptionOrNull() as RecognizeException

    @Test
    fun `只发声纹，编号每次都换`() = runBlocking {
        val service = recognizer(200, answer())
        val found = service.ask(print)!!
        service.ask(print)
        assertEquals(RecognizedSong("海边的夏天", "椰子汽水乐队", "https://cover.example.test/1.jpg", 1000), found)
        val (address, language, body) = asked.first()
        assertEquals("amp.shazam.com", address.host)
        assertTrue(address.encodedPath, Regex("/discovery/v5/zh-CN/CN/web/-/tag/[0-9A-F-]{36}/[0-9A-F-]{36}").matches(address.encodedPath))
        assertNotEquals(address.encodedPath, asked[1].first.encodedPath)
        assertEquals("zh-CN", language)
        assertEquals(setOf("timezone", "signature", "timestamp", "context", "geolocation"), body.keys)
        val signature = body.getValue("signature").jsonObject
        assertEquals(print.uri, signature.getValue("uri").jsonPrimitive.content)
        assertEquals("4000", signature.getValue("samplems").jsonPrimitive.content)
        assertEquals(setOf("uri", "samplems"), signature.keys)
        assertTrue(body.getValue("context").jsonObject.isEmpty() && body.getValue("geolocation").jsonObject.isEmpty())
    }

    @Test
    fun `没有这首歌和出错要分清楚`() {
        assertNull(runBlocking { recognizer(200, NOTHING).ask(print) })
        assertTrue(failure(recognizer(429, "")).busy)
        assertTrue(failure(recognizer(503, "x")).message!!.contains("503"))
        assertFalse(failure(recognizer(200, "<html>")).busy)
        assertTrue(failure(recognizer(200, "[]")).message!!.contains("200"))
        assertTrue(failure(SongRecognizer { _, _, _ -> throw IOException("x") }).message!!.contains("网络"))
        assertTrue(failure(SongRecognizer { _, _, _ -> throw InterruptedIOException("x") }).message!!.contains("没有回应"))
    }

    @Test
    fun `碰巧像的不算，听得越久越严`() {
        fun parse(milliseconds: Int, timeskew: Double, pitch: Double) =
            SongRecognizer.parse(Json.parseToJsonElement(answer(timeskew = timeskew, pitch = pitch)).jsonObject, 0, milliseconds)
        // 数字是真的认错时的
        assertNull(parse(12000, -.0026, .0005))
        assertNull(parse(4000, -.0198, -.0002))
        assertNotNull("才听 4 秒时量不准，差一点也算", parse(4000, .0038, -.0006))
        assertNotNull("同一首放快了一点，节奏和音高一起变", parse(12000, .0139, .0131))
    }

    private fun song(title: String, artist: String) = Song(id = 1, nm = title, ar = artist)

    @Test
    fun `从搜到的歌里挑对的那一首`() {
        val wanted = RecognizedSong("幼稚完(剧集《雷霆扫毒》片尾曲)", "林峯")
        assertEquals("幼稚完 林峯", wanted.query)
        assertEquals("林峯", closestSong(listOf(song("幼稚完", "翻唱的人"), song("幼稚完", "林峯"), song("幼稚园", "林峯")), wanted)?.ar)
        assertNull(closestSong(listOf(song("爱不疚", "林峯"), song("别的", "别人")), wanted))
        assertNull("歌名一样、歌手不一样的不替人做主", closestSong(listOf(song("幼稚完", "翻唱的人")), wanted))
        assertNotNull("歌手写的外文名，没法比", closestSong(listOf(song("幼稚完", "Raymond Lam")), wanted))
        assertNotNull(closestSong(listOf(song("相逢何必曾相识", "蒋志光/韦绮姗")), RecognizedSong("相逢何必曾相识", "蒋志光 & 韦绮姗")))
        assertEquals("米津玄師", closestSong(
            listOf(song("Lemon Tree", "Fools Garden"), song("Lemon", "米津玄師")), RecognizedSong("Lemon", "米津玄師")
        )?.ar)
        assertEquals("韩文", 1.0, likeness("밤편지", "밤편지"), 0.0)
        assertEquals("带音标的字母", 1.0, likeness("Café del Mar", "café DEL mar"), 0.0)
        assertEquals(0.0, likeness("", "有字"), 0.0)
    }
}
