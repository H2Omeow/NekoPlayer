package top.nekoh2o.player.ui.components

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import android.view.TextureView
import androidx.annotation.OptIn
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredHeight
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.LifecycleEventObserver
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import java.io.File
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.ui.inSaveMode

/** 系统开着省电模式。 */
@Composable
private fun rememberPowerSave(): State<Boolean> {
    val context = LocalContext.current
    val power = remember { context.getSystemService(Context.POWER_SERVICE) as PowerManager }
    val saving = remember { mutableStateOf(power.inSaveMode) }
    DisposableEffect(power) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) { saving.value = power.inSaveMode }
        }
        ContextCompat.registerReceiver(
            context, receiver, IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED), ContextCompat.RECEIVER_NOT_EXPORTED
        )
        saving.value = power.inSaveMode
        onDispose { context.unregisterReceiver(receiver) }
    }
    return saving
}

/** 看得见的时候才是 true：切到别的应用、锁屏后停下。 */
@Composable
private fun rememberVisible(): State<Boolean> {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val visible = remember { mutableStateOf(lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) }
    DisposableEffect(lifecycle) {
        val watcher = LifecycleEventObserver { _, _ -> visible.value = lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) }
        lifecycle.addObserver(watcher)
        onDispose { lifecycle.removeObserver(watcher) }
    }
    return visible
}

/**
 * 视频壁纸，铺满父容器，不出声，一直循环。[paused] 是被别的画面盖住或正在看视频。
 *
 * 下面要垫着静止的那一帧：第一帧出来之前和放不了的时候，这里什么都不画。
 */
@OptIn(UnstableApi::class)
@Composable
fun VideoWallpaper(path: String, paused: Boolean, modifier: Modifier = Modifier) {
    val visible by rememberVisible()
    val saving by rememberPowerSave()
    // 省电模式下连解码器都不占
    if (saving) return
    val context = LocalContext.current
    var ratio by remember(path) { mutableStateOf(0f) }
    var started by remember(path) { mutableStateOf(false) }
    val player = remember(path) {
        ExoPlayer.Builder(context).build().apply {
            volume = 0f
            repeatMode = Player.REPEAT_MODE_ONE
            // 声音轨整个不要：不解码，也不和正在放的音乐抢
            trackSelectionParameters = trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true).build()
            setMediaItem(MediaItem.fromUri(android.net.Uri.fromFile(File(path))))
        }
    }
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onVideoSizeChanged(size: VideoSize) {
                if (size.width > 0 && size.height > 0) ratio = size.width * size.pixelWidthHeightRatio / size.height
            }

            override fun onRenderedFirstFrame() { started = true }

            override fun onPlayerError(error: PlaybackException) {
                started = false
                AppLog.warn("wallpaper", "视频壁纸放不了，改用静止画面", error)
            }
        }
        player.addListener(listener)
        player.prepare()
        onDispose { player.release() }
    }
    LaunchedEffect(player, paused, visible) { player.playWhenReady = !paused && visible }
    BoxWithConstraints(modifier.fillMaxSize().clipToBounds(), contentAlignment = Alignment.Center) {
        // 按画面比例放大到铺满，多出来的裁掉
        val box = maxWidth / maxHeight
        val fitted = when {
            ratio <= 0f -> Modifier.fillMaxSize()
            ratio > box -> Modifier.requiredHeight(maxHeight).requiredWidth(maxHeight * ratio)
            else -> Modifier.requiredWidth(maxWidth).requiredHeight(maxWidth / ratio)
        }
        AndroidView(
            factory = { TextureView(it).also { view -> player.setVideoTextureView(view) } },
            update = { player.setVideoTextureView(it) },
            modifier = fitted.alpha(if (started) 1f else 0f)
        )
    }
}
