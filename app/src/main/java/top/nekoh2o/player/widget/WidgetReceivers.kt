package top.nekoh2o.player.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Bundle
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.playback.PlaybackService

/** 刚放上去、重启手机、改了大小时重画。内容都由 [Widgets] 管。 */
abstract class NekoWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = Widgets.refresh()

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle?) = Widgets.refresh()
}

/** 正在放的歌和控制键。 */
class PlayerWidget : NekoWidget()

/** 正在唱的歌词。 */
class LyricsWidget : NekoWidget()

/** 每日推荐、收藏、搜索、识曲。 */
class ShortcutsWidget : NekoWidget()

/** 今天听了多久。 */
class StatsWidget : NekoWidget()

/** 小组件上不用打开软件的按钮。 */
class WidgetActions : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            PAUSE -> PlaybackService.pause()
            FAVORITE -> Widgets.toggleFavorite()
        }
        // 软件被系统关掉以后，桌面上可能还写着「正在放」，点一下就改过来
        Widgets.refresh()
    }

    companion object {
        private const val PAUSE = "top.nekoh2o.player.widget.PAUSE"
        private const val FAVORITE = "top.nekoh2o.player.widget.FAVORITE"

        fun pause(context: Context) = pending(context, PAUSE)
        fun favorite(context: Context) = pending(context, FAVORITE)

        private fun pending(context: Context, action: String): PendingIntent = PendingIntent.getBroadcast(
            context, 0, Intent(context, WidgetActions::class.java).setAction(action).addFlags(Intent.FLAG_RECEIVER_FOREGROUND),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}
