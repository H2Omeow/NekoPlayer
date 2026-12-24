package top.nekoh2o.player.ui.festival

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.festival.FestivalClock
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.festival.NewYear
import top.nekoh2o.player.data.model.AppSettings
import top.nekoh2o.player.data.model.FestivalTheme

/** 现在要不要过节：换不换配色，主页显不显示倒计时。 */
data class Festival(
    val themed: Boolean = false,
    /** 迎接的或者刚到的是哪一年；不在节日里是 0。 */
    val year: Int = 0,
    /** 倒计时按哪个时间走；不在节日里或者关掉了是 null。 */
    val time: FestivalTime? = null,
    /** 新年已经到了。 */
    val arrived: Boolean = false,
    /** 推荐在零点看的视频；服务器说没有时是 null。 */
    val video: MidnightVideo? = null
)

/** 只在节日开始、跨年和结束时变，平时一小时看一次；应用在后台时停下。 */
@Composable
fun rememberFestival(clock: FestivalClock, settings: AppSettings): Festival {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val network by clock.network.collectAsState()
    val time = remember(network, settings.festivalNetworkTime, settings.festivalZone) {
        FestivalTime(network, settings.festivalNetworkTime, settings.festivalZone)
    }
    val wanted = settings.festivalTheme != FestivalTheme.OFF
    LaunchedEffect(clock, wanted, lifecycle) {
        if (wanted) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            if (NewYear.isNear(System.currentTimeMillis())) clock.keepFresh()
        }
    }
    fun stage() = time.moment()?.let { it.year to it.arrived }
    // null 是不在节日里
    var stage by remember(time) { mutableStateOf(stage()) }
    LaunchedEffect(time, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                stage = stage()
                delay(NewYear.untilStage(time.local()).coerceAtMost(3_600_000))
            }
        }
    }
    val now = stage.takeIf { wanted }
    return Festival(
        themed = settings.festivalTheme == FestivalTheme.ALWAYS || now != null,
        year = now?.first ?: 0,
        time = time.takeIf { now != null },
        arrived = now?.second == true,
        video = clock.video
    )
}
