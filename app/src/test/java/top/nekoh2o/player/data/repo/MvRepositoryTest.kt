package top.nekoh2o.player.data.repo

import java.io.IOException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.*
import org.junit.Test

class MvRepositoryTest {
    private fun parse(text: String) = Json.parseToJsonElement(text).jsonObject

    @Test fun neteaseResults() {
        val body = parse("""{"code":200,"result":{"mvCount":31,"mvs":[
            {"id":5436712,"name":"晴天","artistName":"周杰伦","cover":"https://p.test/a.jpg","duration":269000},{"id":1,"name":""}]}}""")
        val first = MvRepository.neteasePage(body, 1)
        assertEquals(listOf(MusicVideo("5436712", "晴天", "周杰伦", "https://p.test/a.jpg")), first.videos)
        assertTrue(first.hasMore)
        assertFalse(MvRepository.neteasePage(body, 2).hasMore)
        assertTrue(MvRepository.neteasePage(parse("""{"code":200,"result":{}}"""), 1).videos.isEmpty())
        assertThrows(IOException::class.java) { MvRepository.neteasePage(parse("""{"code":-460}"""), 1) }
    }

    @Test fun kugouResults() {
        val page = MvRepository.kugouPage(parse("""{"total":30,"lists":[
            {"MvHash":"ABCDEF0123456789ABCDEF0123456789","MvName":"<em>晴天</em> (Live)","SingerName":"<em>周杰伦</em>","Pic":"20190716101112345678.jpg"},
            {"MvHash":"11","MvName":"怪封面","Pic":"../x.jpg"}]}"""), 1)
        assertEquals(MusicVideo("abcdef0123456789abcdef0123456789", "晴天 (Live)", "周杰伦",
            "https://imge.kugou.com/mvhdpic/480/20190716/20190716101112345678.jpg", "kugou"), page.videos[0])
        assertNull(page.videos[1].artwork)
        assertFalse(page.hasMore)
    }

    @Test fun kugouAddressSitsUnderTheHash() {
        assertEquals("https://mv.test/a.mp4", MvRepository.kugouUrl(parse("""{"abcdef":{"downurl":"https://mv.test/a.mp4","hash":"abcdef"}}""")))
        assertNull(MvRepository.kugouUrl(parse("""{"abcdef":{"downurl":""}}""")))
        assertNull(MvRepository.kugouUrl(parse("{}")))
    }
}
