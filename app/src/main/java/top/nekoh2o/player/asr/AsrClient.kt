package top.nekoh2o.player.asr

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.util.Log
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** 在主进程里：把一个任务交给 [AsrService]，等它做完。协程取消就让它停下。 */
internal object AsrClient {
    suspend fun run(context: Context, request: AsrRequest, progress: (Float) -> Unit): AsrResult = withContext(Dispatchers.Main) {
        // null 是识别进程没说一声就没了
        val result = CompletableDeferred<AsrResult?>()
        val began = System.currentTimeMillis()
        val incoming = Messenger(Handler(Looper.getMainLooper()) { message ->
            when (message.what) {
                AsrService.PROGRESS -> progress(message.arg1 / 100f)
                AsrService.RESULT -> result.complete(AsrResult.of(message))
            }
            true
        })
        var service: Messenger? = null
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                // 断开后系统会自动再连上，那时上一次已经算失败了
                if (service != null) return
                service = Messenger(binder)
                val start = Message.obtain(null, AsrService.START).apply { data = request.toBundle(); replyTo = incoming }
                runCatching { service?.send(start) }.onFailure { result.complete(AsrResult(AsrOutcome.FAILED, it.toString())) }
            }

            override fun onServiceDisconnected(name: ComponentName) {
                result.complete(null)
            }
        }
        val intent = Intent(context, AsrService::class.java)
        try {
            // 切到后台后系统可能不让开前台服务，那就只连着它做，软件还活着就能做完
            runCatching { ContextCompat.startForegroundService(context, intent) }
                .onFailure { Log.w("AsrClient", "系统不让在后台显示进度", it) }
            if (!context.bindService(intent, connection, Context.BIND_AUTO_CREATE)) {
                return@withContext AsrResult(AsrOutcome.FAILED, "连不上识别服务")
            }
            result.await() ?: vanished(context, began)
        } finally {
            if (!result.isCompleted) runCatching { service?.send(Message.obtain(null, AsrService.CANCEL)) }
            runCatching { context.unbindService(connection) }
            // 没连上过就没有任务会去关它
            if (service == null) context.stopService(intent)
        }
    }

    /** 识别进程是怎么没的。安卓 11 起系统记着原因，可能晚一会儿才写好。 */
    private suspend fun vanished(context: Context, began: Long): AsrResult {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) repeat(10) {
            val exit = runCatching {
                (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager)
                    .getHistoricalProcessExitReasons(context.packageName, 0, 10)
                    .firstOrNull { it.processName.endsWith(":asr") && it.timestamp >= began }
            }.getOrNull()
            if (exit != null) return AsrResult(outcomeOf(exit.reason), "识别进程中途退出：${exit.reason} ${exit.status} ${exit.description}")
            delay(100)
        }
        return AsrResult(AsrOutcome.NO_MEMORY, "识别进程中途退出")
    }

    /** 自己崩溃的，关掉别的软件也没用；其余多半是内存不够被系统关掉的。 */
    internal fun outcomeOf(reason: Int): AsrOutcome = when (reason) {
        ApplicationExitInfo.REASON_CRASH, ApplicationExitInfo.REASON_CRASH_NATIVE, ApplicationExitInfo.REASON_ANR,
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> AsrOutcome.FAILED
        else -> AsrOutcome.NO_MEMORY
    }
}
