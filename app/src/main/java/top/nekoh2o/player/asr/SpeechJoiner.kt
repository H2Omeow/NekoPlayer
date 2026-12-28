package top.nekoh2o.player.asr

/**
 * 把切出来的人声并成送去识别的段：前后各多留一点，离得近、并起来又不太长的并成一段，所以只在停顿处切开。
 * 认的时候前后文多一些，错字会少。一边解码一边用，只留最近的声音。
 */
internal class SpeechJoiner(
    private val rate: Int, /** 一段最长几秒。 */ maxSpeech: Float, private val ready: (start: Long, sound: FloatArray) -> Unit
) {
    private val margin = (AsrTuning.MARGIN * rate).toLong()
    private val longest = (maxSpeech * rate).toLong()
    private val near = (AsrTuning.JOIN * rate).toLong()
    private val shortest = (AsrTuning.MIN_SPEECH * rate).toLong()

    /** 环形缓冲，第 n 个点放在 n % 大小。 */
    private val recent = FloatArray(KEEP_SECONDS * rate)
    private var total = 0L

    private var start = -1L
    private var end = 0L
    /** 上一段到哪里为止，下一段不和它重叠。 */
    private var used = 0L

    fun add(sound: FloatArray) {
        for (value in sound) recent[(total++ % recent.size).toInt()] = value
        // 再来的人声已经不可能和它并在一起了
        if (start >= 0 && total - end > near + longest + 2 * rate) flush()
    }

    /** 有人声的一段，[from] 到 [to] 是第几个点。 */
    fun speech(from: Long, to: Long) {
        if (to - from < shortest) return
        val padded = maxOf(from - margin, if (start >= 0) end else used)
        val until = minOf(to + margin, total)
        if (start >= 0 && padded - end < near && until - start <= longest) {
            end = until
            return
        }
        flush()
        start = padded
        end = until
    }

    fun flush() {
        if (start >= 0) {
            val from = maxOf(start, total - recent.size)
            if (end > from) ready(from, FloatArray((end - from).toInt()) { recent[((from + it) % recent.size).toInt()] })
            used = end
        }
        start = -1
    }

    private companion object {
        /** 人声说完了才知道有这一段，要留得比最长的一段加上能并的间隔还多。 */
        const val KEEP_SECONDS = 60
    }
}
