package top.nekoh2o.player.data.stats

/**
 * 算一首歌（一个视频）真正放了多久：暂停、缓冲、拖动都不算，倍速按真实过去的时间算。
 *
 * 不到 [MIN_MS] 的当作划过去了，不记。放着的时候每 [PART_MS] 记一段，软件突然被关掉也只丢最后几分钟。
 */
class PlayRecorder(
    private val save: (item: StatItem, startMs: Long, seconds: Int, plays: Int, finished: Int) -> Unit,
    /** 只往前走的时钟。 */
    private val clock: () -> Long,
    private val wall: () -> Long = System::currentTimeMillis
) {
    private var item: StatItem? = null
    private var playing = false
    private var speed = 1f
    private var durationMs = 0L

    private var last = 0L
    private var partStart = 0L
    private var partMs = 0L

    /** 这一遍一共放了多久，和走过了多少内容。 */
    private var heardMs = 0L
    private var contentMs = 0.0
    private var counted = false
    /** 放到了头；[finished] 是已经记下来了。 */
    private var done = false
    private var finished = false

    /** 现在放的是什么、在不在出声。每次有变化时叫一下。 */
    fun update(next: StatItem?, isPlaying: Boolean, rate: Float = 1f, length: Long = 0) {
        settle()
        if (next?.key != item?.key) {
            flush()
            fresh()
            durationMs = 0
        }
        // 名字可能后来才知道
        item = next
        if (length > 0) durationMs = length
        speed = rate
        val on = isPlaying && next != null
        if (playing && !on) flush()
        if (on && !playing) partStart = wall() - partMs
        playing = on
        last = clock()
    }

    /** 自己放到了头，接下来不管是不是同一首都算新的一遍。 */
    fun ended() {
        settle()
        // 拖到最后放完的不算听完
        done = if (durationMs > 0) contentMs >= durationMs * 0.5 else heardMs >= MIN_MS
        flush()
        fresh()
    }

    /** 放着的时候隔一会儿叫一次。 */
    fun tick() {
        settle()
        val hour = 3_600_000L
        if (partMs >= PART_MS || partMs > 0 && wall() / hour != partStart / hour) flush()
    }

    private fun settle() {
        val now = clock()
        if (playing) {
            // 睡眠再醒来，中间那段不算
            val passed = (now - last).coerceIn(0, MAX_STEP_MS)
            if (partMs == 0L) partStart = wall() - passed
            partMs += passed
            heardMs += passed
            contentMs += passed * speed.toDouble()
        }
        last = now
    }

    private fun flush() {
        val now = item ?: return
        val finishing = !finished && (done || durationMs > 0 && contentMs >= durationMs * 0.9)
        if (heardMs < MIN_MS && !finishing) return
        val seconds = (partMs / 1000).toInt()
        if (seconds <= 0 && counted && !finishing) return
        save(now, partStart, seconds, if (counted) 0 else 1, if (finishing) 1 else 0)
        partMs -= seconds * 1000L
        partStart = wall() - partMs
        counted = true
        if (finishing) finished = true
    }

    private fun fresh() {
        partMs = 0
        heardMs = 0
        contentMs = 0.0
        counted = false
        done = false
        finished = false
    }

    companion object {
        const val MIN_MS = 10_000L
        const val PART_MS = 5 * 60_000L
        const val TICK_MS = 60_000L
        private const val MAX_STEP_MS = 150_000L
    }
}
