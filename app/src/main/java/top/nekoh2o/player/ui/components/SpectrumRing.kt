package top.nekoh2o.player.ui.components

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Shader
import android.graphics.SweepGradient
import android.graphics.drawable.BitmapDrawable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.core.graphics.ColorUtils
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import coil.imageLoader
import coil.request.ImageRequest
import coil.size.Precision
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import top.nekoh2o.player.audio.SPECTRUM_BANDS
import top.nekoh2o.player.audio.SpectrumAnalyzer
import top.nekoh2o.player.audio.SpectrumMotion
import top.nekoh2o.player.audio.SpectrumTap
import top.nekoh2o.player.data.model.SpectrumSettings
import top.nekoh2o.player.data.model.SpectrumStyle
import top.nekoh2o.player.data.model.SpectrumTheme
import top.nekoh2o.player.data.model.coverColors
import top.nekoh2o.player.data.model.spectrumColors
import top.nekoh2o.player.ui.festival.savesPower
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** 封面占整块的多大，剩下的是频谱的地方。 */
private const val COVER = 0.72f

/** 现在要不要显示频谱：设置里开着，而且系统没有开省电、没有关掉动画。 */
@Composable
fun spectrumVisible(settings: SpectrumSettings): Boolean = settings.enabled && !spectrumBlocked()

@Composable
fun spectrumBlocked(): Boolean {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    // 去系统设置里改了再回来时重新看一次
    return produceState(remember { savesPower(context) }, owner) {
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) { value = savesPower(context) }
    }.value
}

/**
 * 封面和外面那圈频谱。[cover] 按给的位置和大小画封面，要画成圆的。
 *
 * 界面看不见（切到后台、息屏、页面关了）就完全停下，也不再抄声音；暂停后落下来也停。
 */
@Composable
fun SpectrumRing(
    settings: SpectrumSettings,
    playing: Boolean,
    coverUrl: String?,
    modifier: Modifier = Modifier,
    /** 没在放歌时也动给人看，设置里的预览用。 */
    demo: Boolean = false,
    cover: @Composable BoxScope.(Modifier) -> Unit
) {
    val look by rememberUpdatedState(settings)
    val heard by rememberUpdatedState(playing)
    val moving by rememberUpdatedState(playing || demo)
    val motion = remember { SpectrumMotion() }
    val painter = remember { SpectrumPainter(motion) }
    var frame by remember { mutableLongStateOf(0L) }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) {
            SpectrumTap.watch(true)
            try {
                val source = SpectrumSource()
                var last = 0L
                while (true) {
                    if (!moving && motion.resting) {
                        snapshotFlow { moving }.first { it }
                        last = 0L
                    }
                    withFrameNanos { now ->
                        val seconds = if (last == 0L) 1 / 60.0 else (now - last) / 1e9
                        last = now
                        val bands = if (heard) source.read(now / 1e9) else if (demo) source.soft(now / 1e9) else null
                        motion.step(bands, seconds, look.smooth.toDouble())
                        if (moving) motion.rotation = (motion.rotation + seconds * 0.15) % (2 * PI)
                        frame = now
                    }
                }
            } finally {
                SpectrumTap.watch(false)
                motion.reset()
            }
        }
    }
    val colors = spectrumColors(settings, if (settings.theme == SpectrumTheme.COVER) rememberCoverColors(coverUrl) else null)
    Box(
        modifier.drawBehind {
            frame // 只重画这一层，不重新排版
            drawIntoCanvas { painter.draw(it.nativeCanvas, size.width, size.height, settings, colors.first, colors.second) }
        },
        contentAlignment = Alignment.Center
    ) { cover(Modifier.fillMaxSize(COVER)) }
}

/** 正在出声的频谱，存东西的地方都事先备好，每帧不再申请内存。 */
private class SpectrumSource {
    private val bands = DoubleArray(SPECTRUM_BANDS)
    private var analyzer: SpectrumAnalyzer? = null
    private var samples = ShortArray(0)
    private var rate = 0

    fun read(seconds: Double): DoubleArray? {
        val now = SpectrumTap.sampleRate
        // 这种声音读不了（比如直接交给功放解码的），用柔和的起伏代替
        if (now == 0) return soft(seconds)
        if (now < 0) return null
        if (now != rate) {
            rate = now
            analyzer = SpectrumAnalyzer(now).also { samples = ShortArray(it.size) }
        }
        if (!SpectrumTap.read(samples)) return null
        analyzer?.analyze(samples, bands)
        return bands
    }

    fun soft(seconds: Double): DoubleArray = bands.also { SpectrumMotion.soft(seconds % 3600, it) }
}

/** 封面里取出来的两个颜色；图还没到是 null。用的是封面那张已经下载过的图。 */
@Composable
private fun rememberCoverColors(url: String?): Pair<Int, Int>? {
    val context = LocalContext.current
    var colors by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    LaunchedEffect(url) {
        if (url.isNullOrBlank()) {
            colors = null
            return@LaunchedEffect
        }
        val request = ImageRequest.Builder(context).data(artworkUrl(url, 600))
            .size(40).precision(Precision.INEXACT).allowHardware(false).build()
        val bitmap = (context.imageLoader.execute(request).drawable as? BitmapDrawable)?.bitmap ?: return@LaunchedEffect
        colors = withContext(Dispatchers.Default) {
            // 内存里可能已经有大图，直接给大的，隔几个点取一个就够了
            val step = max(1, min(bitmap.width, bitmap.height) / 40)
            val pixels = ArrayList<Int>()
            for (y in 0 until bitmap.height step step) for (x in 0 until bitmap.width step step) pixels += bitmap.getPixel(x, y)
            coverColors(pixels.toIntArray())
        }
    }
    return colors
}

/** 画一圈频谱：低音在下面，往两边对称地到最高音。 */
internal class SpectrumPainter(private val motion: SpectrumMotion) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
    private val path = Path()
    private val hole = Path()
    private var glow: Shader? = null
    private var ring: Shader? = null
    private var made = listOf<Any>()
    private var points = FloatArray(0)

    private fun length(values: DoubleArray, t: Double, look: SpectrumSettings): Float {
        val beat = if (look.beat) motion.pulse * 0.3 * (1 - 0.7 * t) else 0.0
        return ((SpectrumMotion.at(values, t) + beat) * look.height).coerceIn(0.0, 1.0).toFloat()
    }

    fun draw(canvas: Canvas, width: Float, height: Float, look: SpectrumSettings, low: Int, high: Int) {
        val side = min(width, height)
        if (side <= 0f) return
        val beat = if (look.beat) motion.pulse.toFloat() else 0f
        val still = side * (COVER / 2 + 0.016f)
        val base = still + side * 0.008f * beat
        val room = side / 2 - base
        val key = listOf(side, low, high)
        if (key != made) {
            made = key
            val edge = still / (side / 2)
            glow = RadialGradient(
                0f, 0f, side / 2, intArrayOf(low, ColorUtils.setAlphaComponent(high, 102), ColorUtils.setAlphaComponent(high, 0)),
                floatArrayOf(edge * 0.96f, edge + (1 - edge) * 0.4f, 1f), Shader.TileMode.CLAMP
            )
            ring = SweepGradient(0f, 0f, intArrayOf(low, high, low), null)
        }
        canvas.save()
        canvas.translate(width / 2, height / 2)
        if (look.glow) drawGlow(canvas, side / 2, beat)
        // 转整张画布，零度朝下
        canvas.rotate(90f + if (look.rotate) Math.toDegrees(motion.rotation).toFloat() else 0f)
        if (look.style == SpectrumStyle.WAVE) drawWave(canvas, base, room, look)
        else drawBars(canvas, base, room, look, low, high)
        canvas.restore()
    }

    private fun drawGlow(canvas: Canvas, radius: Float, beat: Float) {
        var energy = 0.0
        for (band in 0 until SPECTRUM_BANDS step 4) energy += motion.levels[band]
        val strength = (energy / 16 * 0.5 + beat * 0.25).coerceIn(0.0, 0.4)
        if (strength < 0.01) return
        paint.style = Paint.Style.FILL
        paint.shader = glow
        paint.alpha = (strength * 255).toInt()
        canvas.drawCircle(0f, 0f, radius, paint)
        paint.shader = null
    }

    private fun drawBars(canvas: Canvas, base: Float, room: Float, look: SpectrumSettings, low: Int, high: Int) {
        val count = look.bars
        val thickness = min(PI.toFloat() * base / count * 0.56f, room * 0.14f)
        val space = room - thickness
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = thickness
        for (index in 0 until count) {
            val t = index / (count - 1.0)
            val strength = length(motion.levels, t, look)
            val reach = max(thickness * 0.1f, space * strength)
            val color = ColorUtils.blendARGB(ColorUtils.blendARGB(low, high, t.toFloat()), 0xFFFFFFFF.toInt(), strength * 0.28f)
            val peak = if (look.peaks) base + space * length(motion.peaks, t, look) else 0f
            val angle = (index + 0.5) * PI / count
            val x = cos(angle).toFloat()
            val y = sin(angle).toFloat()
            for (mirror in SIDES) {
                val dy = y * mirror
                paint.color = color
                if (look.style == SpectrumStyle.DOTS) {
                    var out = 0f
                    while (out <= reach) {
                        paint.alpha = ((0.95f - 0.55f * out / room) * 255).toInt().coerceIn(0, 255)
                        canvas.drawPoint(x * (base + out), dy * (base + out), paint)
                        out += thickness * 1.7f
                    }
                } else {
                    paint.alpha = ((0.62f + 0.38f * strength) * 255).toInt()
                    canvas.drawLine(x * base, dy * base, x * (base + reach), dy * (base + reach), paint)
                }
                if (look.peaks && peak > base + reach + thickness * 1.2f) {
                    paint.alpha = 204
                    canvas.drawPoint(x * peak, dy * peak, paint)
                }
            }
        }
    }

    private fun drawWave(canvas: Canvas, base: Float, room: Float, look: SpectrumSettings) {
        loop(base, room, look, motion.levels)
        paint.shader = ring
        // 里面挖空，只填波浪和封面之间
        hole.reset()
        hole.addCircle(0f, 0f, base * 0.98f, Path.Direction.CW)
        hole.fillType = Path.FillType.EVEN_ODD
        hole.addPath(path)
        paint.style = Paint.Style.FILL
        paint.alpha = 0x59
        canvas.drawPath(hole, paint)
        paint.style = Paint.Style.STROKE
        paint.alpha = 255
        paint.strokeWidth = max(1.5f, room * 0.05f)
        canvas.drawPath(path, paint)
        if (look.peaks) {
            loop(base + room * 0.04f, room * 0.96f, look, motion.peaks)
            paint.alpha = 0x8C
            paint.strokeWidth = max(1f, room * 0.02f)
            canvas.drawPath(path, paint)
        }
        paint.shader = null
    }

    /** 一圈圆滑的线：相邻两点的中点连起来，点本身当控制点。 */
    private fun loop(base: Float, room: Float, look: SpectrumSettings, values: DoubleArray) {
        val count = look.bars
        val total = count * 2
        if (points.size != total * 2) points = FloatArray(total * 2)
        for (around in 0 until total) {
            val step = if (around < count) around else total - 1 - around
            val angle = (around + 0.5) * PI / count
            val radius = base + room * 0.97f * length(values, step / (count - 1.0), look)
            points[around * 2] = cos(angle).toFloat() * radius
            points[around * 2 + 1] = sin(angle).toFloat() * radius
        }
        path.reset()
        path.moveTo((points[0] + points[total * 2 - 2]) / 2, (points[1] + points[total * 2 - 1]) / 2)
        for (index in 0 until total) {
            val next = (index + 1) % total
            val x = points[index * 2]
            val y = points[index * 2 + 1]
            path.quadTo(x, y, (x + points[next * 2]) / 2, (y + points[next * 2 + 1]) / 2)
        }
        path.close()
    }

    private companion object {
        val SIDES = intArrayOf(1, -1)
    }
}
