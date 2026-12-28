package top.nekoh2o.player.asr

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.PowerManager
import android.os.Process
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import java.io.File
import kotlin.concurrent.thread
import top.nekoh2o.player.MainActivity
import top.nekoh2o.player.R
import top.nekoh2o.player.i18n.NekoI18n.tr

/**
 * 生成字幕和歌词，在自己的进程（`:asr`）里跑：识别要占几百 MB 内存，万一不够，
 * 系统关掉的是这个进程，音乐接着放。做完进程就退出，内存全部还回去。
 *
 * 主界面通过 [Messenger] 交任务、听进度；主界面不在了也会做完，结果直接写进文件。
 */
class AsrService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private val messenger = Messenger(Handler(Looper.getMainLooper()) { receive(it); true })
    private var job: AsrJob? = null
    private var title = ""
    private var shown = -1

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL) job?.stop() ?: stopSelf()
        else show(maxOf(shown, 0))
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    private fun receive(message: Message) {
        when (message.what) {
            START -> start(AsrRequest.of(message.data), message.replyTo)
            CANCEL -> job?.stop()
        }
    }

    private fun start(request: AsrRequest, reply: Messenger?) {
        // 主界面每次只交一个；它重开过的话，先把上一个停下
        job?.stop()
        title = request.title
        shown = -1
        val current = AsrJob(this, request) { value -> main.post { report((value * 100).toInt(), reply) } }
        val before = worker
        job = current
        worker = thread(name = "asr") {
            before?.join()
            val lock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "NekoPlayer:asr").apply { setReferenceCounted(false) }
            lock.acquire(2 * 60 * 60 * 1000L)
            val result = try {
                current.run()
            } catch (e: Throwable) {
                AsrResult(AsrOutcome.FAILED, e.toString())
            } finally {
                runCatching { lock.release() }
            }
            Log.i(TAG, "识别结束：${result.outcome} ${result.detail}")
            main.post { finish(current, result, reply) }
        }
    }

    private var worker: Thread? = null

    private fun report(percent: Int, reply: Messenger?) {
        if (percent == shown || job == null) return
        shown = percent
        show(percent)
        send(reply, Message.obtain(null, PROGRESS, percent, 0))
    }

    private fun finish(finished: AsrJob, result: AsrResult, reply: Messenger?) {
        val heard = send(reply, result.into(Message.obtain(null, RESULT)))
        if (job !== finished) return
        job = null
        // 主界面还在的话由它来说，它知道用户是不是正看着
        if (!heard && result.outcome == AsrOutcome.DONE) notifyDone(this, title)
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun send(to: Messenger?, message: Message): Boolean = to != null && runCatching { to.send(message) }.isSuccess

    private fun show(percent: Int) {
        runCatching {
            ServiceCompat.startForeground(
                this, ID, notification(percent),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0
            )
        }.onFailure { Log.w(TAG, "显示识别进度失败", it) }
    }

    private fun notification(percent: Int): Notification {
        val cancel = PendingIntent.getService(
            this, 0, Intent(this, AsrService::class.java).setAction(ACTION_CANCEL), PendingIntent.FLAG_IMMUTABLE
        )
        return builder(this)
            .setContentTitle(tr("正在生成字幕和歌词"))
            .setContentText(listOf("$percent%", title).filter { it.isNotEmpty() }.joinToString(" · "))
            .setProgress(100, percent, false)
            .setOngoing(true).setOnlyAlertOnce(true)
            .addAction(0, tr("取消"), cancel)
            .build()
    }

    override fun onDestroy() {
        job?.stop()
        super.onDestroy()
        // 这个进程只做这一件事，退出才能把识别库占的内存全部还回去
        if (isHelper(this)) Process.killProcess(Process.myPid())
    }

    companion object {
        private const val TAG = "AsrService"
        private const val ID = 4106
        private const val DONE_ID = 4107
        private const val CHANNEL = "asr"
        private const val ACTION_CANCEL = "top.nekoh2o.player.asr.CANCEL"
        internal const val START = 1
        internal const val CANCEL = 2
        internal const val PROGRESS = 3
        internal const val RESULT = 4

        /** 现在是不是识别用的那个进程：那里不用准备播放、账号这些。 */
        fun isHelper(context: Context): Boolean = processName() == context.packageName + ":asr"

        private fun processName(): String =
            if (Build.VERSION.SDK_INT >= 28) android.app.Application.getProcessName()
            else runCatching { File("/proc/self/cmdline").readText().substringBefore('\u0000') }.getOrDefault("")

        private fun builder(context: Context): NotificationCompat.Builder {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.getSystemService(NotificationManager::class.java)?.createNotificationChannel(
                    NotificationChannel(CHANNEL, tr("生成字幕和歌词"), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) }
                )
            }
            val open = PendingIntent.getActivity(
                context, 0, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            return NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_notification)
                .setPriority(NotificationCompat.PRIORITY_LOW).setSilent(true).setContentIntent(open)
        }

        internal fun notifyDone(context: Context, title: String) {
            runCatching {
                NotificationManagerCompat.from(context).notify(
                    DONE_ID, builder(context).setContentTitle(tr("字幕和歌词生成好了")).setContentText(title).setAutoCancel(true).build()
                )
            }
        }
    }
}
