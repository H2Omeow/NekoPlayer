package top.nekoh2o.player.ui.screens.video

import android.content.Context
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.Movie
import android.graphics.drawable.AnimatedImageDrawable
import android.os.Build
import android.os.SystemClock
import android.view.View
import android.widget.ImageView
import androidx.annotation.RequiresApi
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.PictureKind
import top.nekoh2o.player.data.bilibili.await
import top.nekoh2o.player.data.bilibili.isAnimated
import top.nekoh2o.player.data.bilibili.pictureKind
import top.nekoh2o.player.data.net.withModernRoots
import java.nio.ByteBuffer

/** 太大的动图解出来占内存太多，只显示第一帧。 */
private const val ANIMATED_MAX_BYTES = 30L * 1024 * 1024

private val pictureHttp by lazy { OkHttpClient.Builder().withModernRoots().build() }

/**
 * 看大图：会动的图在 [playing] 时动起来，其余时候和放不了的时候是静止图。
 * Coil 没带动图模块，这里用系统自己的解码：安卓 9 起是 AnimatedImageDrawable，更早的只有 GIF 能动。
 */
@Composable
internal fun AnimatedPicture(url: String, playing: Boolean, modifier: Modifier = Modifier) {
    var bytes by remember(url) { mutableStateOf<ByteArray?>(null) }
    var view by remember(url) { mutableStateOf<((Context) -> View)?>(null) }
    val maybe = isGif(url) || url.substringBefore('?').endsWith(".webp", ignoreCase = true)
    LaunchedEffect(url, playing) {
        if (!maybe || !playing || view != null) return@LaunchedEffect
        val data = bytes ?: attempt { download(url) }.getOrNull() ?: return@LaunchedEffect
        bytes = data
        view = attempt { withContext(Dispatchers.Default) { if (isAnimated(data)) animatedView(data) else null } }.getOrNull()
    }
    Box(modifier) {
        val animated = view.takeIf { playing }
        if (animated == null) biliImage(url, Modifier.fillMaxSize(), ContentScale.Fit)
        else AndroidView(factory = animated, modifier = Modifier.fillMaxSize())
    }
}

private suspend fun download(url: String): ByteArray? = withContext(Dispatchers.IO) {
    val request = Request.Builder().url(url).header("User-Agent", BiliClient.USER_AGENT).header("Referer", "https://www.bilibili.com/").build()
    pictureHttp.newCall(request).await().use { response ->
        val body = response.body
        if (!response.isSuccessful || body == null || body.contentLength() > ANIMATED_MAX_BYTES) return@use null
        val source = body.source()
        // 有的服务器不说长度，边收边看
        if (source.request(ANIMATED_MAX_BYTES + 1)) null else source.readByteArray()
    }
}

private fun animatedView(bytes: ByteArray): ((Context) -> View)? {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) return decodeAnimated(bytes)
    if (pictureKind(bytes) != PictureKind.GIF) return null
    @Suppress("DEPRECATION")
    val movie = Movie.decodeByteArray(bytes, 0, bytes.size)?.takeIf { it.width() > 0 && it.height() > 0 && it.duration() > 0 } ?: return null
    return { context -> GifView(context, movie) }
}

@RequiresApi(Build.VERSION_CODES.P)
private fun decodeAnimated(bytes: ByteArray): ((Context) -> View)? {
    val drawable = ImageDecoder.decodeDrawable(ImageDecoder.createSource(ByteBuffer.wrap(bytes))) as? AnimatedImageDrawable ?: return null
    return { context -> PlayingImageView(context, drawable) }
}

/** 离开画面就停，不在看不见的地方一直解码。 */
@RequiresApi(Build.VERSION_CODES.P)
private class PlayingImageView(context: Context, private val drawable: AnimatedImageDrawable) : ImageView(context) {
    init {
        scaleType = ScaleType.FIT_CENTER
        setImageDrawable(drawable)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        drawable.start()
    }

    override fun onDetachedFromWindow() {
        drawable.stop()
        super.onDetachedFromWindow()
    }
}

/** 安卓 8 以前唯一自带的 GIF 解码。 */
@Suppress("DEPRECATION")
private class GifView(context: Context, private val movie: Movie) : View(context) {
    private var startedAt = 0L

    init {
        // Movie 不能用显卡画
        setLayerType(LAYER_TYPE_SOFTWARE, null)
    }

    override fun onDraw(canvas: Canvas) {
        val now = SystemClock.uptimeMillis()
        if (startedAt == 0L) startedAt = now
        movie.setTime(((now - startedAt) % movie.duration()).toInt())
        val scale = minOf(width / movie.width().toFloat(), height / movie.height().toFloat())
        canvas.save()
        canvas.translate((width - movie.width() * scale) / 2, (height - movie.height() * scale) / 2)
        canvas.scale(scale, scale)
        movie.draw(canvas, 0f, 0f)
        canvas.restore()
        if (isAttachedToWindow && isShown) postInvalidateDelayed(40)
    }
}
