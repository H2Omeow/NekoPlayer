package top.nekoh2o.player.audio

import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi

/**
 * 换倍速、无缝切歌时，播放器先让处理器把手上的放完，再 flush，接着送后面的声音；拖进度时直接 flush。
 * 前一种要接着原来的状态往下走，不然接缝处会有一声响。
 */
@UnstableApi
abstract class SeamlessProcessor : BaseAudioProcessor() {
    private var drained = false
    private var carryOn = false

    /** 播放器定下新的倍速、马上要 flush 了。 */
    internal fun beforeFlush() {
        carryOn = drained
    }

    final override fun onQueueEndOfStream() {
        drained = true
        onDrain()
    }

    final override fun onFlush() {
        val continuing = carryOn
        carryOn = false
        drained = false
        onRestart(continuing)
    }

    /** 不会再送声音来了，把剩下的都放出来。 */
    protected open fun onDrain() {}

    /** [continuing]：后面送来的紧接着前面的。 */
    protected abstract fun onRestart(continuing: Boolean)
}
