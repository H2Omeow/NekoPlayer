package top.nekoh2o.player.widget

import android.app.AlertDialog
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import android.view.ContextThemeWrapper
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import top.nekoh2o.player.AppPage
import top.nekoh2o.player.AppPages
import top.nekoh2o.player.R
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.playback.FloatingLyricService
import top.nekoh2o.player.playback.FloatingLyricState
import top.nekoh2o.player.playback.PlaybackService
import top.nekoh2o.player.playback.SleepTimer
import top.nekoh2o.player.ui.SystemPermissions

/** 控制中心（下拉通知栏）里的开关，安卓 7.0 起才有。 */
internal object Tiles {
    /** 状态变了，请系统来重新问一遍。没放到控制中心里的会被忽略。 */
    fun refresh(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        for (tile in listOf(PlayTile::class.java, LyricsTile::class.java, SleepTile::class.java, RecognizeTile::class.java)) {
            runCatching { TileService.requestListeningState(context, ComponentName(context, tile)) }
        }
    }
}

@RequiresApi(Build.VERSION_CODES.N)
abstract class NekoTile : TileService() {
    override fun onStartListening() = show()

    protected abstract fun show()

    protected fun show(on: Boolean, label: String, detail: String, icon: Int? = null) {
        val tile = qsTile ?: return
        tile.state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = label
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) tile.subtitle = detail
        if (icon != null) tile.icon = Icon.createWithResource(this, icon)
        tile.updateTile()
    }

    /** 收起通知栏，打开一个页面；锁着屏先解锁。 */
    protected fun open(intent: Intent) = if (isLocked) unlockAndRun { go(intent) } else go(intent)

    private fun go(intent: Intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(
                PendingIntent.getActivity(this, 4400, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            )
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }
}

/** 播放 / 暂停。 */
@RequiresApi(Build.VERSION_CODES.N)
class PlayTile : NekoTile() {
    override fun show() {
        val now = PlaybackService.current()
        val playing = now?.playing == true
        show(
            playing, now?.song?.nm ?: tr("播放 / 暂停"), if (playing) tr("正在播放") else tr("已暂停"),
            if (playing) R.drawable.ic_pause else R.drawable.ic_play
        )
    }

    override fun onClick() {
        val now = PlaybackService.current()
        when {
            now?.playing == true -> PlaybackService.pause()
            now == null && SettingsStore(this).loadPlaybackState() == null -> open(AppPages.intent(this, AppPage.DAILY))
            // 有的系统不许在后台叫起播放，那就打开软件
            else -> runCatching { ContextCompat.startForegroundService(this, PlaybackService.playIntent(this, 0)) }
                .onFailure { open(AppPages.intent(this, AppPage.PLAYER)) }
        }
    }
}

/** 悬浮歌词。 */
@RequiresApi(Build.VERSION_CODES.N)
class LyricsTile : NekoTile() {
    override fun show() = FloatingLyricState.enabled.value.let { on -> show(on, tr("悬浮歌词"), if (on) tr("已开启") else tr("已关闭")) }

    override fun onClick() {
        val on = !FloatingLyricState.enabled.value
        if (on && !SystemPermissions.canDrawOverlays(this)) {
            return open(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.fromParts("package", packageName, null)))
        }
        runCatching { FloatingLyricService.switch(this, on) }.onFailure { Log.w("LyricsTile", "没能开关悬浮歌词", it) }
    }
}

/** 定时关闭。 */
@RequiresApi(Build.VERSION_CODES.N)
class SleepTile : NekoTile() {
    override fun show() = SleepTimer.minutes.value.let { minutes ->
        show(minutes > 0, tr("定时关闭"), if (minutes > 0) tr("{minutes} 分钟", "minutes" to minutes) else tr("未开启"))
    }

    override fun onClick() = if (isLocked) unlockAndRun(::choose) else choose()

    private fun choose() {
        val minutes = listOf(0, 15, 30, 45, 60)
        val labels = minutes.map { if (it == 0) tr("不开启") else tr("{minutes} 分钟", "minutes" to it) }.toTypedArray()
        val dark = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val theme = if (dark) android.R.style.Theme_DeviceDefault_Dialog_Alert else android.R.style.Theme_DeviceDefault_Light_Dialog_Alert
        showDialog(
            AlertDialog.Builder(ContextThemeWrapper(this, theme)).setTitle(tr("定时关闭"))
                .setSingleChoiceItems(labels, minutes.indexOf(SleepTimer.minutes.value)) { dialog, which ->
                    SleepTimer.set(minutes[which])
                    dialog.dismiss()
                }.setNegativeButton(tr("取消"), null).create()
        )
    }
}

/** 听歌识曲：打开软件马上开始听。 */
@RequiresApi(Build.VERSION_CODES.N)
class RecognizeTile : NekoTile() {
    override fun show() = show(false, tr("听歌识曲"), tr("点一下开始听"))

    override fun onClick() = open(AppPages.intent(this, AppPage.LISTEN))
}
