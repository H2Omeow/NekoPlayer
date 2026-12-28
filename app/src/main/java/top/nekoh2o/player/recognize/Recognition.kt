package top.nekoh2o.player.recognize

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.withContext
import top.nekoh2o.player.AppPage
import top.nekoh2o.player.AppPages
import top.nekoh2o.player.AppVisibility
import top.nekoh2o.player.R
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.playback.PlaybackService
import top.nekoh2o.player.ui.screens.video.VideoNow

/** 听歌识曲整个软件共用一份：切到别的软件去放歌、离开页面，都接着听。 */
internal object Recognition {
    private const val CHANNEL = "song_recognition"
    private const val RESULT_ID = 4105

    private var shared: SongListener? = null

    fun listener(context: Context): SongListener = shared ?: context.applicationContext.getSharedPreferences("recognized", 0).let { store ->
        SongListener(
            CoroutineScope(SupervisorJob() + Dispatchers.Main), hush = ::hush,
            load = { store.getString("data", null) },
            save = { store.edit().putString("data", it).apply() }
        )
    }.also { shared = it }

    /** 用麦克风听之前先让自己安静，免得认出来的是自己放的。 */
    private fun hush(): (() -> Unit)? {
        val video = VideoNow.core
        if (video != null && !video.paused) {
            VideoNow.togglePlay()
            return { if (VideoNow.core === video && video.paused) VideoNow.togglePlay() }
        }
        if (PlaybackService.current()?.playing != true) return null
        PlaybackService.pause()
        return PlaybackService::play
    }

    fun hearMicrophone(context: Context) =
        listener(context).start { withContext(Dispatchers.IO) { DeviceRecorder.microphone() } }

    /** 系统问「要不要录」的窗口。 */
    @RequiresApi(Build.VERSION_CODES.Q)
    fun consent(context: Context): Intent {
        val manager = context.getSystemService(MediaProjectionManager::class.java)
        // 14 起会让人挑录一个应用还是整个屏幕，挑了一个应用就听不到别的，这里只给整个屏幕
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            manager.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
        } else manager.createScreenCaptureIntent()
    }

    /** [consent] 是用户在系统窗口里点了允许以后给的。 */
    @RequiresApi(Build.VERSION_CODES.Q)
    fun hearPhone(context: Context, consent: Intent) {
        val app = context.applicationContext
        NotificationManagerCompat.from(app).cancel(RESULT_ID)
        listener(app).start(onDone = { if (!AppVisibility.foreground) announce(app, it) }) { CaptureService.open(app, consent) }
    }

    /** 人在别的软件里，用通知告诉结果。 */
    private fun announce(context: Context, state: ListenState) {
        val song = state.song
        val title = when (state.stage) {
            ListenStage.FOUND -> song?.title ?: return
            ListenStage.MISSED -> tr("没认出来")
            else -> state.message
        }
        val notice = notice(context, "song_recognized", NotificationManager.IMPORTANCE_HIGH, tr("识曲结果"))
            .setContentTitle(title).setContentText(song?.artist).setStyle(NotificationCompat.BigTextStyle().bigText(song?.artist))
            .setAutoCancel(true).setPriority(NotificationCompat.PRIORITY_HIGH).build()
        // 没给通知权限时系统会拒绝，回到页面还看得到结果
        runCatching { NotificationManagerCompat.from(context).notify(RESULT_ID, notice) }
    }

    /** 正在听时挂在通知栏的。 */
    fun listening(context: Context, stop: PendingIntent) =
        notice(context, CHANNEL, NotificationManager.IMPORTANCE_LOW, tr("听歌识曲"))
            .setContentTitle(tr("正在听手机放的声音")).setContentText(tr("认出来会发通知"))
            .setOngoing(true).setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(R.drawable.ic_close, tr("停止"), stop).build()

    private fun notice(context: Context, channel: String, importance: Int, name: String): NotificationCompat.Builder {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.getSystemService(NotificationManager::class.java)?.createNotificationChannel(
                NotificationChannel(channel, name, importance).apply {
                    // 正放着歌，不要再响一声
                    setSound(null, null)
                    setShowBadge(false)
                }
            )
        }
        return NotificationCompat.Builder(context, channel).setSmallIcon(R.drawable.ic_notification)
            .setContentIntent(AppPages.pending(context, AppPage.RECOGNIZE)).setSilent(importance < NotificationManager.IMPORTANCE_DEFAULT)
    }
}
