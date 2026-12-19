package top.nekoh2o.player.data.social

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import top.nekoh2o.player.data.model.Song

class ListeningReporterTest {
    private val night = Song(id = 1, nm = "夜曲", ar = "周杰伦")
    private val sunny = Song(id = 2, nm = "晴天", ar = "周杰伦")

    @Test fun `reports on a new song and then only as a heartbeat`() {
        val reporter = ListeningReporter()
        assertEquals(ListeningReporter.Action.Report(night), reporter.update(0, night, true))
        assertNull(reporter.update(30_000, night, true))
        assertEquals(ListeningReporter.Action.Report(night), reporter.update(90_000, night, true))
        assertEquals("换歌马上报", ListeningReporter.Action.Report(sunny), reporter.update(91_000, sunny, true))
    }

    @Test fun `a short pause is not a stop`() {
        val reporter = ListeningReporter()
        reporter.update(0, night, true)
        assertNull(reporter.update(1_000, night, false))
        assertNull(reporter.update(20_000, night, false))
        assertNull("又放了就当没停过", reporter.update(25_000, night, true))
        assertNull(reporter.update(30_000, null, false))
        assertEquals(ListeningReporter.Action.Stop, reporter.update(61_000, null, false))
        assertNull("停过一次就不再重复说", reporter.update(200_000, null, false))
        assertEquals(ListeningReporter.Action.Report(night), reporter.update(201_000, night, true))
    }

    @Test fun `never playing means nothing to say`() {
        assertNull(ListeningReporter().update(100_000, night, false))
    }

    @Test fun `old servers without items still show shares`() {
        val share = SocialShare(token = "t", createdAt = 5)
        assertEquals(listOf("share"), SocialFeedResp(shares = listOf(share)).timeline().map { it.type })
        assertEquals(1_500L, SocialListening(positionMs = 1_000, durationMs = 2_000, updatedAt = 100).positionAt(600))
        assertEquals("不超过总长", 2_000L, SocialListening(positionMs = 1_000, durationMs = 2_000, updatedAt = 0).positionAt(9_000))
    }
}
