package top.nekoh2o.player.playback

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import top.nekoh2o.player.ui.screens.video.VideoNow

/** 定时停止播放。不跟界面走：划掉软件后音乐还在放，到点也要停。 */
internal object SleepTimer {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var job: Job? = null
    private val _minutes = MutableStateFlow(0)

    /** 设的是几分钟，0 是没有定时。 */
    val minutes: StateFlow<Int> = _minutes

    /** 刚刚到点停下了。 */
    val fired = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    fun set(minutes: Int) {
        job?.cancel()
        _minutes.value = minutes
        if (minutes <= 0) return
        job = scope.launch {
            delay(minutes * 60_000L)
            PlaybackService.pause()
            VideoNow.session?.core?.pause()
            _minutes.value = 0
            fired.tryEmit(Unit)
        }
    }
}
