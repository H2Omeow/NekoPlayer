package top.nekoh2o.player.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import top.nekoh2o.player.data.bilibili.BiliAudio

/** 照常重试，但先说明是哪个地址坏了：重试会重新取地址，不能又取到同一个。 */
@OptIn(UnstableApi::class)
class BrokenAddressPolicy(
    private val report: (String) -> Unit = { BiliAudio.reportBroken(it); ReadyAddress.forget() }
) : DefaultLoadErrorHandlingPolicy() {
    override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
        if (loadErrorInfo.exception.isUnplayableSong()) return C.TIME_UNSET
        generateSequence<Throwable>(loadErrorInfo.exception) { it.cause }
            .filterIsInstance<HttpDataSource.HttpDataSourceException>().firstOrNull()
            ?.let { report(it.dataSpec.uri.toString()) }
        return super.getRetryDelayMsFor(loadErrorInfo)
    }
}
