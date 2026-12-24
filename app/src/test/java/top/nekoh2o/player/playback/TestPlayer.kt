package top.nekoh2o.player.playback

import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.Player
import androidx.media3.datasource.DataSource
import androidx.media3.exoplayer.BaseRenderer
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.RendererCapabilities
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.time.Duration
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowSystemClock

/** 静音 WAV，能按位置跳转。 */
internal fun silentWav(seconds: Int): ByteArray = ByteArrayOutputStream().also { bytes ->
    val rate = 8000
    val size = rate * 2 * seconds
    DataOutputStream(bytes).run {
        fun le(value: Int, width: Int) = repeat(width) { write(value shr (8 * it)) }
        writeBytes("RIFF"); le(36 + size, 4); writeBytes("WAVEfmt "); le(16, 4); le(1, 2); le(1, 2)
        le(rate, 4); le(rate * 2, 4); le(2, 2); le(16, 2); writeBytes("data"); le(size, 4); write(ByteArray(size))
    }
}.toByteArray()

/** 不出声，有数据就算能放。 */
private class SilentRenderer : BaseRenderer(C.TRACK_TYPE_AUDIO) {
    override fun getName() = "silent"
    override fun supportsFormat(format: Format) = RendererCapabilities.create(C.FORMAT_HANDLED)
    override fun render(positionUs: Long, elapsedRealtimeUs: Long) = Unit
    override fun isReady() = isSourceReady
    override fun isEnded() = false
}

/** 真的 ExoPlayer，只是不出声。 */
internal fun silentPlayer(source: DataSource.Factory, policy: LoadErrorHandlingPolicy): ExoPlayer =
    ExoPlayer.Builder(RuntimeEnvironment.getApplication())
        .setRenderersFactory { _, _, _, _, _ -> arrayOf(SilentRenderer()) }
        .setMediaSourceFactory(DefaultMediaSourceFactory(source).setLoadErrorHandlingPolicy(policy)).build()

internal fun ExoPlayer.waitUntil(done: ExoPlayer.() -> Boolean) {
    repeat(1500) {
        if (done()) return
        ShadowSystemClock.advanceBy(Duration.ofMillis(10))
        shadowOf(Looper.getMainLooper()).idle()
        Thread.sleep(10)
    }
    throw AssertionError("等太久了：index=$currentMediaItemIndex state=$playbackState position=$currentPosition buffered=$bufferedPosition error=$playerError")
}

internal val Player.ready get() = playbackState == Player.STATE_READY
internal val Player.stopped get() = playbackState == Player.STATE_IDLE
