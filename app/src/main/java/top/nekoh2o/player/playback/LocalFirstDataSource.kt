package top.nekoh2o.player.playback

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener

/** 手机里的文件直接读，不经过音乐缓存：否则同一首换音质重新下载后，放的还是缓存里的旧文件。 */
@OptIn(UnstableApi::class)
internal class LocalFirstDataSource(private val cached: DataSource, private val direct: DataSource) : DataSource {
    private var current: DataSource? = null

    override fun addTransferListener(transferListener: TransferListener) {
        cached.addTransferListener(transferListener)
        direct.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long {
        val local = Util.isLocalFileUri(dataSpec.uri) || dataSpec.uri.scheme == "content"
        return (if (local) direct else cached).also { current = it }.open(dataSpec)
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int =
        checkNotNull(current).read(buffer, offset, length)

    override fun getUri(): Uri? = current?.uri
    override fun getResponseHeaders(): Map<String, List<String>> = current?.responseHeaders ?: emptyMap()

    override fun close() {
        current?.close()
        current = null
    }
}
