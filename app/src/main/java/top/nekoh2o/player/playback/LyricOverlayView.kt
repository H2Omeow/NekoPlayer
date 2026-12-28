package top.nekoh2o.player.playback

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Build
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.view.View
import top.nekoh2o.player.data.model.LyricAlign
import top.nekoh2o.player.data.model.LyricFont
import top.nekoh2o.player.data.model.LyricStyle
import kotlin.math.ceil

/**
 * 悬浮歌词的画面：底板、逐字变色的一行、下面的第二行。悬浮窗和设置里的预览用的是同一个。
 *
 * 长句会换行，每一行各自从左唱到右。进度约 100ms 来一次，中间用动画补上，看起来是连着走的。
 */
class LyricOverlayView(context: Context) : View(context) {
    private val density = resources.displayMetrics.density
    private val paint = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val panel = Paint(Paint.ANTI_ALIAS_FLAG)
    private val panelRect = RectF()

    private var style = LyricStyle()
    private var appTypeface: Typeface? = null
    private var limit = 0
    private var main: Block? = null
    private var second: Block? = null
    private var line = ""
    private var secondLine = ""

    private var target = 0f
    private var shown = 0f
    private var animator: ValueAnimator? = null

    private val padX get() = (14 * density + edge).toInt()
    private val padY get() = (6 * density + edge).toInt()

    /** 描边和阴影会超出文字，四周多留一点免得被切掉。 */
    private val edge get() = (style.strokeWidth / 2 + style.shadow / 2) * density

    init {
        // 服务的窗口用系统默认的浅色主题，不关掉就会被系统的强制深色反色
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) isForceDarkAllowed = false
    }

    /** [maxWidth] 是整个悬浮窗最多多宽。 */
    fun setLook(next: LyricStyle, typeface: Typeface?, maxWidth: Int) {
        if (next == style && typeface === appTypeface && maxWidth == limit) return
        style = next
        appTypeface = typeface
        limit = maxWidth
        rebuild()
    }

    fun setLine(text: String, below: String, progress: Float) {
        val wanted = progress.coerceIn(0f, 1f)
        if (text != line || below != secondLine) {
            val sameLine = text == line
            line = text
            secondLine = below
            rebuild()
            if (!sameLine) {
                // 换了一句就直接对齐，不从上一句的进度倒着扫回来
                jumpTo(wanted)
                return
            }
        }
        when {
            wanted == target -> return
            wanted < shown - 0.02f || !isAttachedToWindow -> jumpTo(wanted)
            else -> {
                target = wanted
                animator?.cancel()
                animator = ValueAnimator.ofFloat(shown, wanted).apply {
                    duration = 120L
                    addUpdateListener {
                        shown = it.animatedValue as Float
                        invalidate()
                    }
                    start()
                }
            }
        }
    }

    private fun jumpTo(progress: Float) {
        animator?.cancel()
        shown = progress
        target = progress
        invalidate()
    }

    override fun onDetachedFromWindow() {
        animator?.cancel()
        shown = target
        super.onDetachedFromWindow()
    }

    private fun typeface(): Typeface {
        val family = when (style.font) {
            LyricFont.APP -> appTypeface ?: Typeface.DEFAULT
            LyricFont.SANS -> Typeface.SANS_SERIF
            LyricFont.SERIF -> Typeface.SERIF
        }
        // 细分的粗细要 9.0，之前只有粗和不粗
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) Typeface.create(family, style.weight, false)
        else Typeface.create(family, if (style.weight >= 600) Typeface.BOLD else Typeface.NORMAL)
    }

    private fun rebuild() {
        val room = (limit - padX * 2).coerceAtLeast(1)
        val typeface = typeface()
        val size = style.size * resources.displayMetrics.scaledDensity
        main = Block(line, size, typeface, room)
        second = secondLine.takeIf { it.isNotBlank() }?.let { Block(it, size * SECOND_SCALE, typeface, room) }
        requestLayout()
        invalidate()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val main = main
        if (main == null) {
            setMeasuredDimension(1, 1)
            return
        }
        val inner = maxOf(main.width, second?.width ?: 0)
        val height = main.layout.height + (second?.let { it.layout.height + gap } ?: 0)
        setMeasuredDimension(inner + padX * 2, height + padY * 2)
    }

    private val gap get() = (2 * density).toInt()

    override fun onDraw(canvas: Canvas) {
        val main = main ?: return
        if (style.backgroundAlpha > 0f) {
            panel.color = style.background
            panel.alpha = (style.backgroundAlpha * 255).toInt()
            panelRect.set(0f, 0f, width.toFloat(), height.toFloat())
            val radius = (style.radius * density).coerceAtMost(height / 2f)
            canvas.drawRoundRect(panelRect, radius, radius, panel)
        }
        canvas.save()
        canvas.translate(main.offset(), padY.toFloat())
        main.draw(canvas, shown)
        canvas.restore()
        second?.let {
            canvas.save()
            canvas.translate(it.offset(), (padY + main.layout.height + gap).toFloat())
            it.draw(canvas, 0f)
            canvas.restore()
        }
    }

    /** 排好版的一段文字。 */
    private inner class Block(private val text: String, private val size: Float, private val typeface: Typeface, room: Int) {
        val width: Int
        val layout: StaticLayout
        private val sung: Array<Shader?>
        private val idle: Array<Shader?>

        init {
            use()
            width = ceil(paint.measureText(text)).toInt().coerceIn(1, room)
            val alignment = when (style.align) {
                LyricAlign.LEFT -> Layout.Alignment.ALIGN_NORMAL
                LyricAlign.CENTER -> Layout.Alignment.ALIGN_CENTER
                LyricAlign.RIGHT -> Layout.Alignment.ALIGN_OPPOSITE
            }
            @Suppress("DEPRECATION") // 新写法要 6.0，这个写法哪个版本都有
            layout = StaticLayout(text, paint, width, alignment, 1f, 0f, true)
            // 渐变按每一行自己的宽度铺，颜色不跨行
            sung = Array(layout.lineCount) { gradient(it, style.sung, style.sungEnd) }
            idle = Array(layout.lineCount) { gradient(it, style.idle, style.idleEnd) }
        }

        private fun gradient(line: Int, from: Int, to: Int?): Shader? {
            if (to == null) return null
            val left = layout.getLineLeft(line)
            return LinearGradient(left, 0f, layout.getLineRight(line).coerceAtLeast(left + 1), 0f, from, to, Shader.TileMode.CLAMP)
        }

        private fun use() {
            paint.textSize = size
            paint.typeface = typeface
        }

        fun offset(): Float = when (style.align) {
            LyricAlign.LEFT -> padX.toFloat()
            LyricAlign.CENTER -> (this@LyricOverlayView.width - width) / 2f
            LyricAlign.RIGHT -> (this@LyricOverlayView.width - padX - width).toFloat()
        }

        fun draw(canvas: Canvas, progress: Float) {
            use()
            // 最底下是阴影和描边，上面再盖没唱的颜色和唱到的颜色
            paint.shader = null
            if (style.shadow > 0f) paint.setShadowLayer(style.shadow * density, 0f, density, style.shadowColor)
            if (style.strokeWidth > 0f) {
                paint.style = Paint.Style.STROKE
                paint.strokeJoin = Paint.Join.ROUND
                paint.strokeWidth = style.strokeWidth * density
                paint.color = style.stroke
                layout.draw(canvas)
                paint.style = Paint.Style.FILL
                paint.clearShadowLayer()
            }
            if (style.idleEnd == null) {
                paint.color = style.idle
                layout.draw(canvas)
                paint.clearShadowLayer()
            } else {
                for (line in 0 until layout.lineCount) part(canvas, line, layout.width.toFloat(), style.idle, idle[line])
                paint.clearShadowLayer()
            }
            if (progress > 0f) {
                val done = progress * text.length
                for (line in 0 until layout.lineCount) {
                    val until = reached(line, done) ?: break
                    part(canvas, line, until, style.sung, sung[line])
                }
            }
            paint.shader = null
        }

        /** 只画这一行 [until] 左边的部分。 */
        private fun part(canvas: Canvas, line: Int, until: Float, color: Int, shader: Shader?) {
            paint.color = color
            paint.shader = shader
            canvas.save()
            // 左右放宽一点，斜出格子的笔画和阴影才不会被切掉
            canvas.clipRect(-edge - density, layout.getLineTop(line).toFloat(), if (until >= layout.width) until + edge + density else until, layout.getLineBottom(line).toFloat())
            layout.draw(canvas)
            canvas.restore()
        }

        /** 唱到这一行的什么位置；这一行还没开始是 null。 */
        private fun reached(line: Int, done: Float): Float? {
            val start = layout.getLineStart(line)
            val end = layout.getLineEnd(line)
            if (done <= start) return null
            if (done >= end) return layout.width.toFloat()
            val whole = done.toInt()
            val from = layout.getPrimaryHorizontal(whole)
            // 行尾那个字的下一个位置已经算到下一行开头了，用这一行的右边缘
            val to = if (whole + 1 < end) layout.getPrimaryHorizontal(whole + 1) else layout.getLineRight(line)
            return from + (to - from) * (done - whole)
        }
    }

    private companion object {
        const val SECOND_SCALE = 0.75f
    }
}
