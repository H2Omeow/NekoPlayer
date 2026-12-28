package top.nekoh2o.player.playback

import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import top.nekoh2o.player.data.model.LyricLine

/** 悬浮歌词现在该显示的内容。空的 [line] 表示没有歌词。 */
data class FloatingLyricFrame(
    val line: String = "",
    val translation: String = "",
    /** 双行模式下没有翻译时，第二行用下一句。 */
    val next: String = "",
    /** 当前行唱了多少，0 到 1，用于逐字变色。 */
    val progress: Float = 0f
)

/** 界面和悬浮歌词服务共用。界面在时由它送歌词过来，界面关掉后服务自己取。 */
object FloatingLyricState {
    private val _frame = MutableStateFlow(FloatingLyricFrame())
    val frame: StateFlow<FloatingLyricFrame> = _frame

    /** 悬浮窗开着没有。 */
    val enabled = MutableStateFlow(false)

    /** 让悬浮窗回到一开始的位置。 */
    val resetPosition = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    /** 界面在的时候，由它给出正在放的歌的歌词。 */
    var feeder: (() -> List<LyricLine>)? = null

    /** 在界面以外的地方（控制中心）开关了，界面上的开关跟着变。 */
    val switched = MutableSharedFlow<Boolean>(extraBufferCapacity = 1)

    fun setEnabled(v: Boolean) {
        enabled.value = v
    }

    fun show(lines: List<LyricLine>, positionMs: Long) {
        val index = lyricIndexAt(lines, positionMs)
        val line = lines.getOrNull(index)
        _frame.value = if (line == null) FloatingLyricFrame() else FloatingLyricFrame(
            line.text, line.translation.orEmpty(), lines.getOrNull(index + 1)?.text.orEmpty(), sungFraction(line, positionMs)
        )
    }
}

/** 这时唱到第几行，还没开始唱是 -1。 */
fun lyricIndexAt(lines: List<LyricLine>, positionMs: Long): Int {
    val seconds = positionMs / 1000.0
    return lines.indexOfLast { it.time <= seconds }
}

/** 这一行唱了多少。没有逐字时间的整行直接高亮，不假装逐字变色。 */
private fun sungFraction(line: LyricLine, positionMs: Long): Float {
    val words = line.words
    if (words.isNullOrEmpty()) return 1f
    val seconds = positionMs / 1000.0
    val sung = words.sumOf { it.text.length * ((seconds - it.start) / it.dur.coerceAtLeast(0.01)).coerceIn(0.0, 1.0) }
    return (sung / words.sumOf { it.text.length }.coerceAtLeast(1)).toFloat().coerceIn(0f, 1f)
}
