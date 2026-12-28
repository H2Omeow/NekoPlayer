package top.nekoh2o.player.data.bilibili

import java.util.Locale

/**
 * 把弹幕写成 ASS 字幕：和视频放在一起、名字一样，多数播放器会自动加载。
 *
 * 桌面端 `lib/video/danmaku_ass.dart` 是同一套排法，改一边要一起改。
 */
object DanmakuAss {
    private const val WIDTH = 1920
    private const val HEIGHT = 1080
    private const val LINE = 54
    private const val SCROLL_MS = 9000L
    private const val FIXED_MS = 4500L

    fun write(comments: List<DanmakuItem>, title: String = ""): String {
        // 滚动弹幕最多占上面四分之三，别挡住画面下半截
        val scroll = Array(HEIGHT * 3 / 4 / LINE) { -100_000L to 0 }
        val top = LongArray(HEIGHT / 2 / LINE) { -100_000L }
        val bottom = LongArray(HEIGHT / 2 / LINE) { -100_000L }
        val lines = StringBuilder()
        for (item in comments.sortedBy { it.progressMs }) {
            // 高级弹幕和代码弹幕不是普通文字
            if (item.mode > 6 || item.content.isBlank()) continue
            val text = item.content.replace(Regex("[\r\n]+"), " ").replace('\\', '＼').replace('{', '｛').replace('}', '｝')
            val start = item.progressMs
            val size = Math.round(item.fontSize * 1.8f).coerceIn(28, 64)
            val end: Long
            val place: String
            if (item.mode == 4 || item.mode == 5) {
                val rows = if (item.mode == 5) top else bottom
                val row = rows.indexOfFirst { it <= start }
                if (row < 0) continue
                end = start + FIXED_MS
                rows[row] = end
                place = if (item.mode == 5) "\\an8\\pos(${WIDTH / 2},${row * LINE})" else "\\an2\\pos(${WIDTH / 2},${HEIGHT - row * LINE})"
            } else {
                val length = width(text, size)
                // 前一条的尾巴已经进来，而且在它离开前追不上
                val row = scroll.indexOfFirst { (from, width) ->
                    val passed = start - from
                    passed * (WIDTH + width) >= SCROLL_MS * width && (SCROLL_MS - passed) * (WIDTH + length) <= SCROLL_MS * WIDTH
                }
                // 排不下就不显示，叠在一起谁也看不清
                if (row < 0) continue
                scroll[row] = start to length
                end = start + SCROLL_MS
                val y = row * LINE
                place = if (item.mode == 6) "\\move(${-length},$y,$WIDTH,$y)" else "\\move($WIDTH,$y,${-length},$y)"
            }
            val rgb = item.color and 0xffffff
            val bgr = (rgb and 0xff shl 16) or (rgb and 0xff00) or (rgb shr 16)
            val color = if (rgb == 0xffffff) "" else String.format(Locale.ROOT, "\\c&H%06X&", bgr)
            lines.append("Dialogue: 0,${time(start)},${time(end)},Danmaku,,0,0,0,,{$place$color\\fs$size}$text\n")
        }
        return """
            |[Script Info]
            |Title: ${title.replace(Regex("[\r\n]+"), " ")}
            |ScriptType: v4.00+
            |PlayResX: $WIDTH
            |PlayResY: $HEIGHT
            |WrapStyle: 2
            |ScaledBorderAndShadow: yes
            |
            |[V4+ Styles]
            |Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
            |Style: Danmaku,sans-serif,45,&H33FFFFFF,&H33FFFFFF,&H33000000,&H33000000,0,0,0,0,100,100,0,0,1,2,0,7,0,0,0,1
            |
            |[Events]
            |Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
            |
        """.trimMargin() + lines
    }

    /** 估算一条弹幕有多宽：汉字占一个字号，字母和数字窄一些。 */
    private fun width(text: String, size: Int): Int {
        var width = 0
        var at = 0
        while (at < text.length) {
            val code = text.codePointAt(at) // codePoints() 要安卓 7.0
            width += if (code < 0x2e80) size * 6 / 10 else size
            at += Character.charCount(code)
        }
        return width
    }

    private fun time(ms: Long): String {
        val cs = ms / 10
        return String.format(Locale.ROOT, "%d:%02d:%02d.%02d", cs / 360000, cs / 6000 % 60, cs / 100 % 60, cs % 100)
    }
}
