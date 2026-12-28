package top.nekoh2o.player.playback

import android.app.Notification
import android.app.PendingIntent
import android.content.Context
import android.os.Bundle
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaNotification
import androidx.media3.session.MediaSession
import com.google.common.collect.ImmutableList
import top.nekoh2o.player.R
import top.nekoh2o.player.i18n.NekoI18n.tr

/**
 * 通知栏里的播放控件。media3 自带的那份暂停后就能划掉，有的系统放着歌也会被「全部清除」带走，一清掉还会停止播放。
 * 这里改成清不掉，不想要了点上面的「关闭」。个别系统硬要清掉时会发来 [gone]。
 */
@UnstableApi
internal class PlaybackNotification(private val context: Context, private val gone: PendingIntent) : MediaNotification.Provider {
    private val standard = DefaultMediaNotificationProvider(context)
    private var last: Notification? = null

    /** 现在就能挂出去的一份：有过正式的用最近那份，还没有就先占个位置。 */
    fun latest(): Notification = last ?: run {
        val channel = DefaultMediaNotificationProvider.DEFAULT_CHANNEL_ID
        NotificationManagerCompat.from(context).createNotificationChannel(
            NotificationChannelCompat.Builder(channel, NotificationManagerCompat.IMPORTANCE_LOW)
                .setName(context.getString(DefaultMediaNotificationProvider.DEFAULT_CHANNEL_NAME_RESOURCE_ID)).setShowBadge(false).build()
        )
        NotificationCompat.Builder(context, channel).setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("NekoPlayer").setContentText(tr("正在准备播放")).setSilent(true).build()
    }

    override fun createNotification(
        mediaSession: MediaSession,
        customLayout: ImmutableList<CommandButton>,
        actionFactory: MediaNotification.ActionFactory,
        onNotificationChangedCallback: MediaNotification.Provider.Callback
    ): MediaNotification = keep(
        // 封面晚一点才到，到了会再给一份
        standard.createNotification(mediaSession, customLayout, actionFactory) { onNotificationChangedCallback.onNotificationChanged(keep(it)) }
    )

    override fun handleCustomCommand(session: MediaSession, action: String, extras: Bundle) =
        standard.handleCustomCommand(session, action, extras)

    private fun keep(notice: MediaNotification) = notice.apply {
        notification.flags = notification.flags or Notification.FLAG_ONGOING_EVENT or Notification.FLAG_NO_CLEAR
        notification.deleteIntent = gone
        last = notification
    }
}
