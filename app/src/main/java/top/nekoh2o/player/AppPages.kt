package top.nekoh2o.player

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** 从桌面小组件、快捷开关和通知点进来，要去哪一页。 */
enum class AppPage {
    /** 全屏播放器。 */
    PLAYER,
    /** 音乐页的推荐。 */
    DAILY,
    FAVORITES,
    /** 音乐页，光标放进搜索框。 */
    SEARCH,
    RECOGNIZE,
    /** 打开听歌识曲，马上开始听。 */
    LISTEN,
    STATS
}

object AppPages {
    private const val EXTRA = "open_page"

    /** 清单里 MainActivity 的别名，不对外开放：别的软件不能借它让我们开麦克风。 */
    private const val ENTRY = "top.nekoh2o.player.OpenPage"

    /** 要去的页，到了以后由那一页清掉。 */
    var request by mutableStateOf<AppPage?>(null)

    fun intent(context: Context, page: AppPage): Intent = Intent().setClassName(context, ENTRY)
        .putExtra(EXTRA, page.name).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK)

    fun pending(context: Context, page: AppPage): PendingIntent = PendingIntent.getActivity(
        context, 4200 + page.ordinal, intent(context, page), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    fun handle(intent: Intent?) {
        if (intent?.component?.className != ENTRY) return
        val name = intent.getStringExtra(EXTRA) ?: return
        // 转屏之类的重建不算又点了一次
        intent.removeExtra(EXTRA)
        request = AppPage.entries.find { it.name == name }
    }
}
