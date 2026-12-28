package top.nekoh2o.player.ui.screens.stats

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.net.Uri
import android.text.TextPaint
import android.text.TextUtils
import androidx.core.content.FileProvider
import java.io.File
import java.io.FileOutputStream
import top.nekoh2o.player.data.stats.StatKind
import top.nekoh2o.player.data.stats.StatsReport
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 分享用的图，一张长图，宽 1080。不下载封面，断网也做得出来。 */
internal object StatsImage {
    private const val WIDTH = 1080
    private const val EDGE = 72f
    private const val INK = 0xFFF2EFF4.toInt()
    private const val SOFT = 0xFFABA6AE.toInt()
    private const val PAPER = 0xFF141315.toInt()
    private const val CARD = 0xFF211F22.toInt()
    private const val ACCENT = 0xFFF0546E.toInt()

    fun save(context: Context, report: StatsReport, today: Int): Uri {
        val folder = File(context.cacheDir, "share").apply { mkdirs() }
        val file = File(folder, "neko-stats.png")
        val bitmap = draw(report, today)
        FileOutputStream(file).use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bitmap.recycle()
        return FileProvider.getUriForFile(context, context.packageName + ".updates", file)
    }

    fun draw(report: StatsReport, today: Int): Bitmap {
        val music = report.kind == StatKind.MUSIC
        val lines = summary(report).take(3)
        val top = report.topItems.take(5)
        val height = 1010 + lines.size * 58 + (if (top.isEmpty()) 0 else 90 + top.size * 92) + 110
        val bitmap = Bitmap.createBitmap(WIDTH, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(PAPER)
        val right = WIDTH - EDGE

        var y = 130f
        text(canvas, if (music) tr("我的听歌统计") else tr("我的看视频统计"), EDGE, y, 46f, INK, bold = true, room = 560f)
        text(canvas, rangeLabel(report.range, today), right, y, 36f, SOFT, alignRight = true, room = 380f)
        y += 160
        text(canvas, statTime(report.totals.seconds), EDGE, y, 108f, INK, bold = true)
        changeText(report)?.let { text(canvas, it, EDGE, y + 62, 34f, SOFT) }

        y += 130
        val tiles = listOf(
            (if (music) tr("歌曲") else tr("视频")) to "${report.totals.items}",
            (if (music) tr("歌手") else tr("UP 主")) to "${report.totals.artists}",
            (if (music) tr("听歌的天数") else tr("看视频的天数")) to "${report.totals.activeDays}",
            tr("最长连续天数") to "${report.streak}"
        )
        val gap = 20f
        val width = (right - EDGE - gap * 3) / 4
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        tiles.forEachIndexed { index, (name, value) ->
            val left = EDGE + index * (width + gap)
            paint.color = CARD
            canvas.drawRoundRect(RectF(left, y, left + width, y + 170), 28f, 28f, paint)
            text(canvas, value, left + 26, y + 84, 54f, INK, bold = true, room = width - 52)
            text(canvas, name, left + 26, y + 136, 28f, SOFT, room = width - 44)
        }

        y += 230
        bars(canvas, report, EDGE, y, right, y + 250)
        y += 250 + 90
        for (line in lines) {
            text(canvas, line, EDGE, y, 38f, INK)
            y += 58
        }
        if (top.isNotEmpty()) {
            y += 40
            text(canvas, if (music) tr("听得最多") else tr("看得最多"), EDGE, y, 36f, SOFT)
            y += 74
            top.forEachIndexed { index, rank ->
                text(canvas, "${index + 1}", EDGE, y, 38f, SOFT)
                text(canvas, listOf(rank.name, rank.detail).filter { it.isNotBlank() }.joinToString(" - "), EDGE + 56, y, 38f, INK, room = 640f)
                text(canvas, statTime(rank.seconds), right, y, 32f, SOFT, alignRight = true, room = 230f)
                paint.color = ACCENT
                val part = rank.seconds / top.first().seconds.coerceAtLeast(1).toFloat()
                canvas.drawRoundRect(RectF(EDGE + 56, y + 20, EDGE + 56 + (right - EDGE - 56) * part, y + 28), 4f, 4f, paint)
                y += 92
            }
        }
        text(canvas, "NekoPlayer", EDGE, height - 56f, 30f, SOFT)
        return bitmap
    }

    private fun bars(canvas: Canvas, report: StatsReport, left: Float, top: Float, right: Float, floor: Float) {
        val values = report.bars.map { it.seconds }
        val most = values.maxOrNull()?.coerceAtLeast(1) ?: return
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = 0xFF3A373C.toInt()
        canvas.drawRect(left, floor, right, floor + 2, paint)
        val slot = (right - left) / values.size
        val width = minOf(slot - 5, 48f)
        paint.color = ACCENT
        values.forEachIndexed { index, value ->
            val x = left + slot * index + (slot - width) / 2
            if (value > 0) {
                val high = ((floor - top) * value / most).coerceAtLeast(6f)
                val round = minOf(10f, width / 2, high)
                val path = Path().apply {
                    addRoundRect(RectF(x, floor - high, x + width, floor), floatArrayOf(round, round, round, round, 0f, 0f, 0f, 0f), Path.Direction.CW)
                }
                canvas.drawPath(path, paint)
            }
            val name = barTick(report, index)
            if (name.isNotEmpty()) text(canvas, name, x + width / 2, floor + 42, 26f, SOFT, center = true)
        }
    }

    private fun text(
        canvas: Canvas, value: String, x: Float, y: Float, size: Float, color: Int, bold: Boolean = false,
        room: Float = WIDTH - EDGE * 2, alignRight: Boolean = false, center: Boolean = false
    ) {
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = size
            this.color = color
            typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        }
        val shown = TextUtils.ellipsize(value, paint, room, TextUtils.TruncateAt.END).toString()
        val width = paint.measureText(shown)
        canvas.drawText(shown, if (alignRight) x - width else if (center) x - width / 2 else x, y, paint)
    }
}
