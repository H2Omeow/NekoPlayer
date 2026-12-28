package top.nekoh2o.player.ui.screens.video

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.os.Build
import android.os.PowerManager
import android.util.Rational
import androidx.activity.ComponentActivity
import androidx.annotation.RequiresApi
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import androidx.core.app.PictureInPictureModeChangedInfo
import androidx.core.content.ContextCompat
import androidx.core.util.Consumer
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.Immersive

/**
 * 离开软件时把正在放的视频缩成系统小窗（Android 8 起）。
 *
 * 画面还是视频页里的那一个播放器，不换也不重建；小窗期间页面只显示画面，见 [Immersive.pip]。
 * [bounds] 是播放器在窗口里的位置，缩小和放大的动画从那里开始。
 */
@Composable
internal fun PictureInPictureEffect(session: VideoSession, enabled: Boolean, bounds: State<Rect?>) =
    PictureInPictureEffect(session.core, enabled && session.source != null, bounds)

@Composable
internal fun PictureInPictureEffect(core: VideoCore, enabled: Boolean, bounds: State<Rect?>) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    val context = LocalContext.current
    val activity = remember(context) { context.activity() } ?: return
    if (remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) }) {
        VideoWindow(activity, core, enabled, bounds.value)
    }
}

@RequiresApi(Build.VERSION_CODES.O)
@Composable
private fun VideoWindow(activity: ComponentActivity, core: VideoCore, enabled: Boolean, bounds: Rect?) {
    // 暂停着离开就是不看了，不用小窗
    val ready by rememberUpdatedState(enabled && !core.paused)
    val params by rememberUpdatedState(
        remember(ready, core.paused, core.aspect, bounds) { windowParams(activity, ready, core.paused, core.aspect, bounds) }
    )
    LaunchedEffect(params) {
        // 播放器展开的动画里位置每一帧都在变，停下来再告诉系统
        delay(100)
        // 有的系统声明支持，实际会拒绝；那就当没有小窗
        runCatching { activity.setPictureInPictureParams(params) }
    }

    DisposableEffect(activity) {
        val power = activity.getSystemService(PowerManager::class.java)
        val onLeave = Runnable {
            // Android 12 起由系统自己缩成小窗，动画更连贯
            if (ready && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) runCatching { activity.enterPictureInPictureMode(params) }
        }
        val onMode = Consumer<PictureInPictureModeChangedInfo> { Immersive.pip = it.isInPictureInPictureMode }
        val lifecycle = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> Immersive.pip = activity.isInPictureInPictureMode
                // 小窗被关掉了；只是熄屏的话接着放
                Lifecycle.Event.ON_STOP -> if (Immersive.pip && power?.isInteractive != false) VideoNow.core?.pause()
                else -> Unit
            }
        }
        val onToggle = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                VideoNow.togglePlay()
            }
        }
        activity.addOnUserLeaveHintListener(onLeave)
        activity.addOnPictureInPictureModeChangedListener(onMode)
        activity.lifecycle.addObserver(lifecycle)
        ContextCompat.registerReceiver(activity, onToggle, IntentFilter(ACTION_TOGGLE), ContextCompat.RECEIVER_NOT_EXPORTED)
        onDispose {
            activity.removeOnUserLeaveHintListener(onLeave)
            activity.removeOnPictureInPictureModeChangedListener(onMode)
            activity.lifecycle.removeObserver(lifecycle)
            activity.unregisterReceiver(onToggle)
            Immersive.pip = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) runCatching {
                activity.setPictureInPictureParams(PictureInPictureParams.Builder().setAutoEnterEnabled(false).build())
            }
        }
    }
}

@RequiresApi(Build.VERSION_CODES.O)
private fun windowParams(context: Context, ready: Boolean, paused: Boolean, aspect: Float?, bounds: Rect?): PictureInPictureParams {
    val toggle = PendingIntent.getBroadcast(
        context, 0, Intent(ACTION_TOGGLE).setPackage(context.packageName), PendingIntent.FLAG_IMMUTABLE
    )
    val label = if (paused) tr("播放") else tr("暂停")
    val icon = Icon.createWithResource(context, if (paused) android.R.drawable.ic_media_play else android.R.drawable.ic_media_pause)
    val shape = windowAspect(aspect)
    return PictureInPictureParams.Builder()
        .setAspectRatio(Rational((shape * 1000).roundToInt(), 1000))
        .setActions(listOf(RemoteAction(icon, label, label, toggle)))
        .setSourceRectHint(bounds?.let { pictureRect(it, shape) })
        .apply { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setAutoEnterEnabled(ready) }
        .build()
}

/** 系统只接受 1:2.39 到 2.39:1 之间的比例，超出时按边界算；还没出画面时当 16:9。 */
internal fun windowAspect(aspect: Float?): Float = (aspect ?: (16f / 9f)).coerceIn(0.42f, 2.38f)

/** 画面在播放器 [box] 里实际占的位置：居中，四周的黑边不算。 */
internal fun pictureRect(box: Rect, aspect: Float): Rect {
    val width = minOf(box.width().toFloat(), box.height() * aspect).roundToInt()
    val height = minOf(box.height().toFloat(), box.width() / aspect).roundToInt()
    val left = box.left + (box.width() - width) / 2
    val top = box.top + (box.height() - height) / 2
    return Rect(left, top, left + width, top + height)
}

private const val ACTION_TOGGLE = "top.nekoh2o.player.video.TOGGLE"
