package top.nekoh2o.player.recognize

import android.app.Activity
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** 录手机放的声音时，系统要求先开着一个在通知栏看得到的服务（安卓 10 起）。听完就关掉。 */
class CaptureService : Service() {
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            Recognition.listener(this).stop()
            stopSelf()
            return START_NOT_STICKY
        }
        val answer = waiting
        waiting = null
        val consent = consent
        CaptureService.consent = null
        val projection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && answer != null && consent != null) begin(consent) else null
        if (projection == null) stopSelf()
        if (answer?.complete(projection) != true) projection?.stop()
        return START_NOT_STICKY
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun begin(consent: Intent): MediaProjection? = runCatching {
        val stop = PendingIntent.getService(
            this, 0, Intent(this, CaptureService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE
        )
        ServiceCompat.startForeground(this, ID, Recognition.listening(this, stop), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        getSystemService(MediaProjectionManager::class.java).getMediaProjection(Activity.RESULT_OK, consent)
    }.onFailure { Log.w(TAG, "系统不让录手机放的声音", it) }.getOrNull()

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val TAG = "CaptureService"
        private const val ID = 4104
        private const val ACTION_STOP = "top.nekoh2o.player.recognize.STOP"
        private var consent: Intent? = null
        private var waiting: CompletableDeferred<MediaProjection?>? = null

        /** 打开服务，拿到手机放的声音；不行时返回 null。 */
        @RequiresApi(Build.VERSION_CODES.Q)
        internal suspend fun open(context: Context, consent: Intent): SoundRecorder? {
            val service = Intent(context, CaptureService::class.java)
            val answer = CompletableDeferred<MediaProjection?>()
            val projection = withContext(Dispatchers.Main) {
                this@Companion.consent = consent
                waiting = answer
                runCatching { ContextCompat.startForegroundService(context, service) }.getOrNull() ?: return@withContext null
                withTimeoutOrNull(5_000) { answer.await() }.also { answer.cancel() }
            } ?: return null
            return withContext(Dispatchers.IO) {
                DeviceRecorder.phone(projection) {
                    projection.stop()
                    context.stopService(service)
                }
            }
        }
    }
}
