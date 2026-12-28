package top.nekoh2o.player.ui.screens.video

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import top.nekoh2o.player.data.repo.VideoRepository

/** 离开多久再回来算「重新打开软件」。 */
private const val AWAY_MS = 30 * 60_000L

/**
 * 视频首页的内容。不跟着页面走：在软件里切到别的标签再回来，还是原来那些视频和位置；
 * 重新打开软件，或者离开半小时以上再回来，才换一批新的。
 */
internal object VideoPages {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    val repo = VideoRepository()
    val home = HomeFeedState(repo, scope)
    private var leftAt = 0L

    fun onAppOpened() = home.expire()

    fun onAppLeft(now: Long) {
        leftAt = now
    }

    fun onAppReturned(now: Long) {
        if (leftAt > 0 && now - leftAt >= AWAY_MS) home.expire()
        leftAt = 0
    }
}
