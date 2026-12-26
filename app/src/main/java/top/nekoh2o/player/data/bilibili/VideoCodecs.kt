package top.nekoh2o.player.data.bilibili

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import android.util.Log

/**
 * 本机能解的 B 站视频编码（DASH 的 codecid）。
 *
 * AVC 视为一定能解；HEVC 有任何解码器就算；AV1 只认硬件解码器，
 * 软解 1080P 的 AV1 在多数手机上会掉帧发烫，不如退回低一档清晰度。
 */
object VideoCodecs {
    const val AVC = 7
    const val HEVC = 12
    const val AV1 = 13

    /** 同一清晰度有多种编码时的优先顺序：兼容性和解码功耗优先。 */
    val PREFERENCE = listOf(AVC, HEVC, AV1)

    val supported: Set<Int> by lazy {
        runCatching { detect() }
            .onFailure { Log.w("VideoCodecs", "读取解码器列表失败，只用 AVC", it) }
            .getOrDefault(setOf(AVC))
    }

    private fun codecs(): List<MediaCodecInfo> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.asList()
        } else {
            @Suppress("DEPRECATION")
            List(MediaCodecList.getCodecCount()) { MediaCodecList.getCodecInfoAt(it) }
        }

    private fun detect(): Set<Int> {
        val decoders = codecs().filter { !it.isEncoder }
        fun has(mime: String, hardwareOnly: Boolean = false) = decoders.any { info ->
            info.supportedTypes.any { it.equals(mime, ignoreCase = true) } &&
                (!hardwareOnly || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || info.isHardwareAccelerated)
        }
        return buildSet {
            add(AVC)
            if (has("video/hevc")) add(HEVC)
            // Android 10 以下无法判断软硬解，AV1 一律不用
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && has("video/av01", hardwareOnly = true)) add(AV1)
        }
    }
}
