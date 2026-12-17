package top.nekoh2o.player.playback

import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener

/** 播放时的下载速度：最近两秒从网络读到的字节，读缓存和本地文件不算。 */
@OptIn(UnstableApi::class)
class TransferMeter(private val clock: () -> Long = SystemClock::elapsedRealtime) : TransferListener {
    /** 每一小段时间读了多少，旧的在前。 */
    private val slices = ArrayDeque<Pair<Long, Long>>()

    @Synchronized
    fun add(bytes: Long) {
        val slice = clock() / SLICE_MS
        val last = slices.lastOrNull()
        if (last?.first == slice) slices[slices.lastIndex] = slice to last.second + bytes else slices.addLast(slice to bytes)
        trim(slice)
    }

    @Synchronized
    fun bytesPerSecond(): Long {
        trim(clock() / SLICE_MS)
        return slices.sumOf { it.second } * 1000 / (SLICE_MS * SLICES)
    }

    private fun trim(now: Long) {
        while (slices.isNotEmpty() && slices.first().first <= now - SLICES) slices.removeFirst()
    }

    override fun onBytesTransferred(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean, bytesTransferred: Int) {
        if (isNetwork) add(bytesTransferred.toLong())
    }

    override fun onTransferInitializing(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
    override fun onTransferStart(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit
    override fun onTransferEnd(source: DataSource, dataSpec: DataSpec, isNetwork: Boolean) = Unit

    companion object {
        private const val SLICE_MS = 200L
        private const val SLICES = 10L

        /** 音乐播放服务用的；服务和界面在同一个进程里。 */
        val music = TransferMeter()
    }
}
