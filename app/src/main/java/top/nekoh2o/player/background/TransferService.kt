package top.nekoh2o.player.background

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.AppVisibility
import top.nekoh2o.player.MainActivity
import top.nekoh2o.player.R
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.model.DownloadStatus
import top.nekoh2o.player.data.repo.Downloader
import top.nekoh2o.player.data.repo.VideoDownloader
import top.nekoh2o.player.extension.ExtensionState
import top.nekoh2o.player.extension.Extensions
import top.nekoh2o.player.update.InstallState
import top.nekoh2o.player.update.UpdateInstaller

/** 正在下载或上传的一件东西。[progress] 是 0～1，还不知道总大小时是 null。 */
internal data class Transfer(val name: String, val progress: Float?)

/** 所有正在传和排着队的。没用过的下载器不会因为来问一句就建起来。 */
internal fun activeTransfers(): List<Transfer> = buildList {
    Downloader.tasks.value
        .filter { it.status == DownloadStatus.QUEUED || it.status == DownloadStatus.DOWNLOADING }
        .mapTo(this) { Transfer(it.song.nm, it.progress) }
    VideoDownloader.started?.tasks?.value.orEmpty().filter { it.active }
        .mapTo(this) { Transfer(it.request.title, if (it.total > 0) it.received.toFloat() / it.total else null) }
    CloudTransfers.started?.tasks?.value.orEmpty().filter { it.active }.mapTo(this) { Transfer(it.name, it.progress) }
    Extensions.started.forEach { extension ->
        (extension.state.value as? ExtensionState.Downloading)?.let { add(Transfer(extension.title(), it.received.toFloat() / it.total)) }
    }
    (UpdateInstaller.state.value as? InstallState.Downloading)
        ?.let { add(Transfer("NekoPlayer ${it.version}", if (it.total > 0) it.received.toFloat() / it.total else null)) }
}

/**
 * 切到后台时还有东西在传，就在通知栏显示进度，传完自己消失。
 * 没有它，切走不久系统就会把软件冻住，下载停在半路。
 */
class TransferService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    override fun onCreate() {
        super.onCreate()
        show(transfers())
        scope.launch {
            var idle = 0
            // 批量下载时两首之间会空一下，空久了才算传完
            while (idle < IDLE_SECONDS && !AppVisibility.foreground) {
                delay(1_000)
                val now = transfers()
                if (now.isEmpty()) idle++ else {
                    idle = 0
                    show(now)
                }
            }
            stopSelf()
        }
    }

    private var shown: Pair<String, Int?>? = null

    private fun show(now: List<Transfer>) {
        val title = now.singleOrNull()?.name ?: tr("正在传输 {count} 个文件", "count" to now.size)
        // 几个一起传时看总的；有一个不知道大小，就只能说还在传
        val percent = now.map { it.progress }.takeIf { it.isNotEmpty() && null !in it }
            ?.let { (it.filterNotNull().average() * 100).toInt() }
        if (shown == title to percent) return
        shown = title to percent
        runCatching {
            ServiceCompat.startForeground(
                this, ID, notification(title, percent),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
            )
        }.onFailure { Log.w(TAG, "显示传输进度失败", it) }
    }

    private fun notification(title: String, percent: Int?): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(
                NotificationChannel(CHANNEL, tr("下载和上传"), NotificationManager.IMPORTANCE_LOW).apply {
                    description = tr("切到后台后还在传的文件")
                    setShowBadge(false)
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(percent?.let { "$it%" })
            .setProgress(100, percent ?: 0, percent == null)
            .setOngoing(true).setOnlyAlertOnce(true).setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(open)
            .build()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int) = START_NOT_STICKY

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val TAG = "TransferService"
        private const val ID = 4103
        private const val CHANNEL = "transfers"
        private const val IDLE_SECONDS = 10

        /** 测试里换成假的。 */
        internal var transfers: () -> List<Transfer> = ::activeTransfers

        /** 软件刚切到后台时调用，这时系统还允许开前台服务。 */
        fun startIfNeeded(context: Context) {
            if (transfers().isEmpty()) return
            runCatching { ContextCompat.startForegroundService(context, Intent(context, TransferService::class.java)) }
                .onFailure { Log.w(TAG, "系统不让在后台继续传", it) }
        }
    }
}
