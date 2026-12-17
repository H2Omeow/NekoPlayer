package top.nekoh2o.player.playback

import android.os.SystemClock
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.net.CookieStore

/**
 * 给「听歌」任务计时：每真正播放满 2 分钟报一次，今天听够了就不再报。
 * 没登录、没绑定森空岛或连不上时安静跳过，不影响播放。
 */
class ListenReporter(
    private val scope: CoroutineScope,
    private val signedIn: () -> Boolean = { CookieStore.appTokenValue().isNotBlank() },
    private val clock: () -> Long = SystemClock::elapsedRealtime,
    /** 北京时间的日期编号，和服务器一致。 */
    private val today: () -> Long = { TimeUnit.MILLISECONDS.toDays(System.currentTimeMillis() + TimeUnit.HOURS.toMillis(8)) },
    private val stepMs: Long = STEP_MS,
    /** 报 2 分钟；返回今天是不是听够了。 */
    private val send: suspend (seconds: Int) -> Boolean = CloudApi::listen
) {
    private var job: Job? = null
    private var since = 0L
    private var pending = 0L
    private var doneDay = -1L
    private var quietUntil = 0L

    fun onPlaying(playing: Boolean) {
        if (playing == (job != null)) return
        if (!playing) {
            job?.cancel()
            job = null
            pending = (pending + clock() - since).coerceAtMost(stepMs)
            return
        }
        since = clock()
        job = scope.launch {
            while (true) {
                delay(stepMs - pending)
                since = clock()
                pending = 0
                // 另起一个任务：报到一半时暂停，不该把这次上报也取消
                scope.launch { report() }
            }
        }
    }

    private suspend fun report() {
        if (!signedIn() || doneDay == today() || clock() < quietUntil) return
        try {
            if (send((STEP_MS / 1000).toInt())) doneDay = today()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            quietUntil = clock() + RETRY_MS
        }
    }

    companion object {
        const val STEP_MS = 120_000L
        private const val RETRY_MS = 10 * 60_000L
    }
}
