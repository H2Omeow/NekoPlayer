package top.nekoh2o.player.data.cloud

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudModelsTest {
    @Test fun limitsKeepTheMeaningfulDigits() {
        assertEquals("1.625GB", formatLimit(1744830464))
        assertEquals("16.25GB", formatLimit(17448304640))
        assertEquals("32.5GB", formatLimit(34896609280))
        assertEquals("500MB", formatLimit(500L * 1024 * 1024))
        assertEquals("0B", formatBytes(0))
    }

    @Test fun findsShareLinksInPastedText() {
        assertEquals("abcd1234_-", cloudShareToken("给你：https://player.nekoh2o.top/c/abcd1234_- 快看"))
        assertEquals("abcd1234", cloudShareToken("https://player.nekoh2o.top/d/abcd1234/song.flac"))
        assertEquals("abcd1234", cloudShareToken("nekoplayer://cloud/abcd1234"))
        assertNull(cloudShareToken("https://example.com/c/abcd1234"))
    }

    @Test fun readsTheServerState() {
        val state = CloudState(Json.parseToJsonElement("""{
            "tier":{"id":"sponsor","label":"Pro","price":7.99,"storageBytes":34896609280,"fiveBytes":1744830464,"weekBytes":17448304640,"notes":{"traffic":"= 免费 × 3.25"}},
            "storage":{"used":10,"limit":100,"files":2,"fileLimit":0},"five":{"used":5,"limit":5,"resetAt":99},
            "extra":{"used":0,"limit":0},"week":{"used":1,"limit":10,"resetAt":null},"available":0,"sitePaused":false,
            "borrow":{"max":3,"bytes":5,"hours":10,"days":1},"cards":{"five":2,"week":1},
            "tasks":{"checkin":true,"transfer":false,"days":4,"need":28,"listen":{"seconds":1200,"need":1200},"week":{"points":3,"need":5,"ahead":true},
                "invite":{"code":"7KQ2MXRA","waiting":1}}}""").jsonObject)
        assertEquals("7.99", state.tier.price)
        assertEquals("= 免费 × 3.25", state.tier.trafficNote)
        assertTrue(state.five.full)
        assertEquals(0L, state.week.resetAt)
        assertEquals(3, state.borrowMax)
        assertTrue(state.tasks.checkedIn && state.tasks.listened && state.tasks.ahead)
        assertEquals(1, state.tasks.waiting)
        assertEquals("7KQ2MXRA", state.tasks.inviteCode)
    }

    @Test fun fileLimitsFollowTheServer() {
        fun tier(extra: String) = CloudTier("free", Json.parseToJsonElement("""{"label":"免费"$extra}""").jsonObject)
        assertEquals(null, tier("").fileLimits)
        assertEquals(listOf(50L shl 20, 5L shl 20, 25L shl 20, 1L shl 30),
            tier(""","maxVideo":52428800,"maxImage":5242880,"maxAudio":26214400,"maxCustom":1073741824""").fileLimits)
    }
}
