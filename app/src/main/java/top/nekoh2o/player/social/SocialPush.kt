package top.nekoh2o.player.social

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import top.nekoh2o.player.AppVisibility
import top.nekoh2o.player.MainActivity
import top.nekoh2o.player.R
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialMessageEvent
import top.nekoh2o.player.data.social.SocialNotice
import top.nekoh2o.player.data.social.SocialNoticeEvent
import top.nekoh2o.player.data.social.SocialRepository
import top.nekoh2o.player.data.social.SocialSseConnection
import top.nekoh2o.player.data.social.summary
import top.nekoh2o.player.data.store.SettingsStore

/**
 * 软件在后台时的私信和通知提醒。通知栏里不常驻「正在连接」，所以能不能一直连着，要看系统让不让：
 * - 正在放歌：有播放服务撑着，一直连着，来了马上提醒；
 * - 没在放歌：请系统每 15 分钟叫醒一次去看看，省电时系统会叫得更少；
 * - 安卓 8 以前：后台服务不用挂通知也能留着，一直连着。
 *
 * 软件开着时由界面自己收消息，这里不管。
 */
object SocialPush {
    private const val TAG = "SocialPush"
    private const val JOB = 4102
    private const val EVERY_MS = 15 * 60_000L
    private const val NOTICES = "notices"

    private val json = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true }
    private val scope = CoroutineScope(
        SupervisorJob() + Dispatchers.IO + CoroutineExceptionHandler { _, error -> Log.e(TAG, "社区后台任务异常", error) }
    )

    /** 撑着软件不被系统冻住的东西。 */
    private val holders = mutableSetOf<String>()
    private var live: Job? = null
    @Volatile private var connection: SocialSseConnection? = null

    /** 登录、退出或改了设置之后调用。 */
    fun update(context: Context, on: Boolean) {
        SocialNotifications.dropServiceChannel(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) schedule(context, on) else {
            val service = Intent(context, SocialKeepService::class.java)
            runCatching { if (on) context.startService(service) else context.stopService(service) }
        }
        refresh(context)
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun schedule(context: Context, on: Boolean) {
        val jobs = context.getSystemService(JobScheduler::class.java) ?: return
        if (!on) return jobs.cancel(JOB)
        // 已经排着的不动，不然每次打开软件都要重新等 15 分钟
        if (jobs.getPendingJob(JOB) != null) return
        jobs.schedule(
            JobInfo.Builder(JOB, ComponentName(context, SocialCheckService::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPeriodic(EVERY_MS).build()
        )
    }

    /** [holder] 正在（或不再）撑着软件留在后台。 */
    internal fun hold(context: Context, holder: String, on: Boolean) {
        val changed = synchronized(holders) { if (on) holders.add(holder) else holders.remove(holder) }
        if (changed) refresh(context)
    }

    /** 软件切到前台或后台、上面的条件变了时，重新决定连不连。 */
    @Synchronized
    fun refresh(context: Context) {
        val wanted = !AppVisibility.foreground && synchronized(holders) { holders.isNotEmpty() } && allowed(context)
        if (wanted == (live?.isActive == true)) return
        live?.cancel()
        connection?.close()
        live = if (wanted) scope.launch { listen(context.applicationContext) } else null
    }

    private fun allowed(context: Context) = SettingsStore(context).load().socialPushEnabled

    private suspend fun listen(context: Context) {
        CookieStore.awaitReady()
        var failures = 0
        while (CookieStore.appTokenValue().isNotEmpty()) {
            try {
                SocialSseConnection.open().use { opened ->
                    connection = opened
                    // 正好在建连接时被叫停的，上面那句之后才看得到
                    kotlin.coroutines.coroutineContext.ensureActive()
                    opened.read { event, data ->
                        when (event) {
                            "ready" -> {
                                failures = 0
                                // 断线期间错过的补上
                                scope.launch { runCatching { sweep(context, SocialRepository()) } }
                            }
                            "message" -> runCatching { json.decodeFromString<SocialMessageEvent>(data) }.getOrNull()
                                ?.let { tell(context, it.message, it.peerId) }
                            "notice" -> runCatching { json.decodeFromString<SocialNoticeEvent>(data) }.getOrNull()
                                ?.notice?.let { tell(context, listOf(it), 1) }
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // 断线，等一会儿重连
            }
            kotlin.coroutines.coroutineContext.ensureActive()
            delay((1_000L shl failures++.coerceAtMost(6)).coerceAtMost(60_000L))
        }
    }

    /** 系统叫醒时看一眼有没有新私信和通知。软件开着，或者本来就连着的时候不用看。 */
    internal suspend fun check(context: Context, repo: SocialRepository = SocialRepository()) {
        if (AppVisibility.foreground || live?.isActive == true || !allowed(context)) return
        CookieStore.awaitReady()
        if (CookieStore.appTokenValue().isNotEmpty()) sweep(context, repo)
    }

    internal suspend fun sweep(context: Context, repo: SocialRepository) {
        repo.conversations().filter { it.unread > 0 }.forEach { tell(context, it.lastMessage, it.peerId, it.unread) }
        // 旧服务器没有通知，读不到就算了
        attempt { repo.notices() }.onSuccess { tell(context, it.notices, it.unread) }
    }

    /** 每个会话、还有通知（[NOTICES]）提醒到哪一条；离开软件时已经看得到的也算提醒过。 */
    private fun told(context: Context) = context.getSharedPreferences("social_push", Context.MODE_PRIVATE)

    /** 离开软件时调用：[chats] 里已有的消息、到 [notice] 为止的通知，用户在软件里看得到，不用再提醒。 */
    fun seen(context: Context, chats: List<SocialConversation>, notice: Long = 0) = told(context).edit().run {
        for (chat in chats) chat.lastMessage?.let { putLong(chat.id, it.seq) }
        if (notice > 0) putLong(NOTICES, notice)
        apply()
    }

    /** 攒了几条没提醒过的就合成一条，说最新的那条和一共 [unread] 条没看。 */
    @Synchronized
    private fun tell(context: Context, notices: List<SocialNotice>, unread: Int) {
        if (AppVisibility.foreground) return
        val told = told(context)
        val last = told.getLong(NOTICES, 0)
        val fresh = notices.filter { it.id > last && !it.read && it.known }
        val newest = fresh.maxByOrNull { it.id } ?: return
        told.edit().putLong(NOTICES, newest.id).apply()
        val single = fresh.size == 1
        SocialNotifications.showNotice(
            context, "notice" + newest.id,
            title = newest.title(),
            text = if (single) newest.text else tr("一共 {count} 条通知没看", "count" to unread),
            deepLink = when (newest.kind.takeIf { single }) {
                SocialNotice.LIKE, SocialNotice.REPLY -> "nekoplayer://item?id=" + Uri.encode(newest.target)
                SocialNotice.FOLLOW -> "nekoplayer://user?id=" + Uri.encode(newest.actor?.id.orEmpty())
                else -> "nekoplayer://notices"
            }
        )
    }

    @Synchronized
    private fun tell(context: Context, message: SocialMessage?, peerId: String, unread: Int = 1) {
        if (message == null || message.owned || message.deleted || AppVisibility.foreground) return
        val told = told(context)
        if (message.seq <= told.getLong(message.conversationId, 0)) return
        told.edit().putLong(message.conversationId, message.seq).apply()
        val sender = message.sender?.displayName ?: tr("新消息")
        SocialNotifications.showMessage(
            context, message.id,
            title = if (unread > 1) tr("{name}（{count} 条未读）", "name" to sender, "count" to unread) else sender,
            text = message.summary().ifBlank { tr("发来一条消息") },
            deepLink = "nekoplayer://chat?peer=" + Uri.encode(peerId.ifBlank { message.senderId })
        )
    }
}

/** 系统定时叫醒用的，见 [SocialPush]。 */
@RequiresApi(Build.VERSION_CODES.O)
class SocialCheckService : JobService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onStartJob(params: JobParameters): Boolean {
        scope.launch {
            // 没网或服务器不通就算了，下次再看
            runCatching { SocialPush.check(applicationContext) }
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        scope.coroutineContext.cancelChildren()
        return false
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}

/** 安卓 8 以前留在后台用的空服务，不挂通知，见 [SocialPush]。 */
class SocialKeepService : Service() {
    override fun onCreate() {
        super.onCreate()
        SocialPush.hold(this, HOLDER, true)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int) = START_STICKY

    override fun onDestroy() {
        SocialPush.hold(this, HOLDER, false)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private companion object {
        const val HOLDER = "service"
    }
}

object SocialNotifications {
    private const val CHANNEL_MESSAGES = "social_messages"
    private const val CHANNEL_NOTICES = "social_notices"

    /** 3.0.0 以前有一条常驻的「社区后台连接」，系统设置里还留着它的开关。 */
    internal fun dropServiceChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        context.getSystemService(NotificationManager::class.java)?.deleteNotificationChannel("social_service")
    }

    private fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_MESSAGES, tr("社区消息"), NotificationManager.IMPORTANCE_HIGH).apply {
                description = tr("收到的私信")
            }
        )
        // 点赞不用像私信那样从屏幕上方弹出来，单独一类，也能单独关掉
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_NOTICES, tr("社区通知"), NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = tr("点赞、回复和新的关注")
            }
        )
    }

    fun showMessage(context: Context, messageId: String, title: String, text: String, deepLink: String) =
        show(context, CHANNEL_MESSAGES, NotificationCompat.PRIORITY_HIGH, messageId, title, text, deepLink)

    fun showNotice(context: Context, noticeId: String, title: String, text: String, deepLink: String) =
        show(context, CHANNEL_NOTICES, NotificationCompat.PRIORITY_DEFAULT, noticeId, title, text, deepLink)

    private fun show(
        context: Context, channel: String, priority: Int, messageId: String, title: String, text: String, deepLink: String
    ) {
        ensureChannels(context)
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            data = Uri.parse(deepLink)
        }
        val pending = PendingIntent.getActivity(
            context,
            messageId.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(pending)
            .setPriority(priority)
            .build()
        try {
            NotificationManagerCompat.from(context)
                .notify(messageId.hashCode() and 0x7fffffff, notification)
        } catch (e: SecurityException) {
            // 用户没允许通知
        }
    }
}
