package top.nekoh2o.player.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * 全屏播放等需要独占窗口的场景，置 true 时主框架隐藏侧边导航、底部导航与迷你播放器。
 */
object Immersive {
    var active by mutableStateOf(false)

    /** 视频缩在系统小窗里：只留画面，其它界面和弹窗都不显示。 */
    var pip by mutableStateOf(false)

    /** 全屏视频要的屏幕方向；null 是没有要求。只由 MainActivity 去设置，不然会把「横屏模式」冲掉。 */
    var orientation by mutableStateOf<Int?>(null)

    /** 视频播放页：收起底部导航和迷你播放器，侧边导航保留。 */
    var videoPage by mutableStateOf(false)
}
