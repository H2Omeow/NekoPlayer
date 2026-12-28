package top.nekoh2o.player.ui.local

import android.content.pm.ActivityInfo
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.material.icons.outlined.Headphones
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import top.nekoh2o.player.audio.TempoRenderersFactory
import top.nekoh2o.player.data.stats.StatsCenter
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.screens.video.activity
import top.nekoh2o.player.ui.theme.NekoSpace

/** 看本地视频，盖在整个界面上面。离开软件就暂停，画面和声音都不在后台放。 */
@OptIn(UnstableApi::class)
@Composable
fun LocalVideoScreen(watch: LocalWatch, onListen: (positionMs: Long) -> Unit, onInfo: () -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    var error by remember(watch) { mutableStateOf<String?>(null) }
    var portrait by remember(watch) { mutableStateOf(watch.file.media.run { height > width }) }
    var fullscreen by rememberSaveable { mutableStateOf(false) }
    var controls by remember { mutableIntStateOf(android.view.View.VISIBLE) }
    var playing by remember(watch) { mutableStateOf(true) }
    val player = remember(watch) {
        ExoPlayer.Builder(context, TempoRenderersFactory(context))
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .build().apply {
                addListener(object : Player.Listener {
                    override fun onPlayerError(failure: PlaybackException) {
                        AppLog.warn("local", "本地视频放不了：${failure.errorCodeName}")
                        error = videoError(failure.errorCode)
                    }

                    override fun onEvents(player: Player, events: Player.Events) {
                        playing = player.playWhenReady && player.playbackState != Player.STATE_ENDED
                    }

                    // 手机竖着拍的视频，存的宽高是横的，要等解出来才知道
                    override fun onVideoSizeChanged(size: VideoSize) {
                        if (size.height > 0) portrait = size.height > size.width
                    }
                })
                StatsCenter.follow(this) { StatsCenter.video(watch.song) }
                setMediaItem(MediaItem.fromUri(watch.file.uri), watch.startMs)
                prepare()
                play()
            }
    }
    DisposableEffect(player) { onDispose { player.release() } }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { player.pause() }
    BackHandler { if (fullscreen) fullscreen = false else onClose() }
    FullscreenWindow(fullscreen, portrait)

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(
            factory = {
                PlayerView(it).apply {
                    setShowNextButton(false)
                    setShowPreviousButton(false)
                    setControllerVisibilityListener(PlayerView.ControllerVisibilityListener { shown -> controls = shown })
                }
            },
            update = {
                it.player = player
                // 暂停以后让屏幕照常熄灭
                it.keepScreenOn = playing && error == null
            },
            onRelease = { it.player = null },
            modifier = Modifier.fillMaxSize().then(if (fullscreen) Modifier else Modifier.systemBarsPadding())
        )
        if (controls == android.view.View.VISIBLE || error != null) Row(
            Modifier.fillMaxWidth().background(Color.Black.copy(alpha = 0.5f)).systemBarsPadding().padding(horizontal = NekoSpace.xs),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onClose) { Icon(Icons.AutoMirrored.Filled.ArrowBack, tr("返回"), tint = Color.White) }
            Column(Modifier.weight(1f).padding(horizontal = NekoSpace.sm)) {
                Text(
                    watch.song.nm, color = Color.White, style = MaterialTheme.typography.titleMedium,
                    maxLines = 1, overflow = TextOverflow.Ellipsis
                )
                Text(
                    watch.file.media.summary, color = Color.White.copy(alpha = 0.7f), style = MaterialTheme.typography.bodySmall,
                    maxLines = 1, overflow = TextOverflow.Ellipsis
                )
            }
            IconButton(onClick = { onListen(player.currentPosition.coerceAtLeast(0)) }) {
                Icon(Icons.Outlined.Headphones, tr("只听声音"), tint = Color.White)
            }
            IconButton(onClick = onInfo) { Icon(Icons.Outlined.Info, tr("文件信息"), tint = Color.White) }
            IconButton(onClick = { fullscreen = !fullscreen }) {
                Icon(
                    if (fullscreen) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen,
                    if (fullscreen) tr("退出全屏") else tr("全屏"), tint = Color.White
                )
            }
        }
        error?.let {
            InlineNotice(it, Modifier.align(Alignment.Center).padding(NekoSpace.xl), error = true, action = {
                OutlinedButton(onClick = onClose) { Text(tr("返回")) }
            })
        }
    }
}

internal fun videoError(code: Int): String = when (code) {
    PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND -> tr("文件已移动或删除，请重新扫描。")
    PlaybackException.ERROR_CODE_IO_NO_PERMISSION -> tr("没有读取这个文件的权限，请重新扫描。")
    PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED, PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED,
    PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
    PlaybackException.ERROR_CODE_DECODER_INIT_FAILED -> tr("这台手机放不了这种格式的视频。")
    else -> tr("视频没能放出来，文件可能坏了。")
}

/** 全屏时收起系统栏，横的视频转成横屏；退出时还原。 */
@Composable
private fun FullscreenWindow(fullscreen: Boolean, portrait: Boolean) {
    val window = LocalContext.current.activity()?.window
    DisposableEffect(fullscreen, portrait) {
        val bars = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        val before = Immersive.orientation
        if (fullscreen) {
            bars?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            bars?.hide(WindowInsetsCompat.Type.systemBars())
            Immersive.orientation = if (portrait) ActivityInfo.SCREEN_ORIENTATION_PORTRAIT else ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        }
        onDispose {
            if (!fullscreen) return@onDispose
            bars?.show(WindowInsetsCompat.Type.systemBars())
            Immersive.orientation = before
        }
    }
}
