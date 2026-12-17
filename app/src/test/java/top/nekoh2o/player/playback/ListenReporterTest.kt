package top.nekoh2o.player.playback

import java.io.IOException
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ListenReporterTest {
    private val sent = CopyOnWriteArrayList<Int>()
    private var enough = false
    private var day = 1L
    private var failure: Exception? = null

    private fun CoroutineScope.reporter(step: Long = 40, signedIn: Boolean = true) =
        ListenReporter(this, { signedIn }, { System.nanoTime() / 1_000_000 }, { day }, step) { seconds ->
            sent += seconds
            failure?.let { throw it }
            enough
        }

    private fun check(block: suspend CoroutineScope.() -> Unit) = runBlocking {
        block()
        coroutineContext.cancelChildren()
    }

    @Test
    fun `only time spent playing counts and pauses keep what was heard`() = check {
        val reporter = reporter(step = 600)
        reporter.onPlaying(true)
        delay(400)
        reporter.onPlaying(false)
        delay(500)
        assertEquals("暂停的时间不算", 0, sent.size)
        reporter.onPlaying(true)
        delay(450)
        assertEquals("接着暂停前的时间算", listOf(120), sent.toList())
    }

    @Test
    fun `stops for the day once it is enough and starts again the next day`() = check {
        enough = true
        reporter().onPlaying(true)
        delay(300)
        assertEquals(1, sent.size)
        enough = false
        day = 2
        delay(300)
        assertTrue(sent.size > 1)
    }

    @Test
    fun `backs off after a failure and stays silent when signed out`() = check {
        reporter(signedIn = false).onPlaying(true)
        delay(200)
        assertEquals(0, sent.size)
        failure = IOException()
        reporter().onPlaying(true)
        delay(300)
        assertEquals(1, sent.size)
    }
}
