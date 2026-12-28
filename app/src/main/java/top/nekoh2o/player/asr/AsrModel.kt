package top.nekoh2o.player.asr

import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** 能选的识别模型，下载哪个由用户定。[id] 是存起来和清单里用的名字。桌面端是同样的几个。 */
enum class AsrModel(
    val id: String,
    /** 一段最长几秒。标准版再长会整段丢字，唱歌时尤其多；大模型再长就什么都认不出来。 */
    val maxSpeech: Float,
    /** 识别时最多占多少 MB 内存。 */
    val memory: Long
) {
    /** 标准版，SenseVoice。识别库和切段用的模型也在它的扩展里，另外两个还要靠它定时间。 */
    SENSE("sense", 7f, 450),

    /** 高精度版，Fun-ASR-Nano。 */
    NANO("nano", 15f, 1800),

    /** 千问版，Qwen3-ASR 0.6B。 */
    QWEN("qwen", 15f, 2900);

    companion object {
        fun of(id: String?): AsrModel? = entries.firstOrNull { it.id == id }
    }
}

/** 字幕和歌词各用哪个模型。只跟着这台设备走：别的设备不一定装了、带得动。 */
class AsrChoice(private val saved: SharedPreferences) {
    private val _chosen = MutableStateFlow(USES.mapNotNull { use -> AsrModel.of(saved.getString(use, null))?.let { use to it } }.toMap())
    val chosen: StateFlow<Map<String, AsrModel>> = _chosen.asStateFlow()

    fun choose(model: AsrModel, video: Boolean) {
        _chosen.value += use(video) to model
        saved.edit().putString(use(video), model.id).apply()
    }

    companion object {
        private val USES = listOf("video", "lyric")
        private fun use(video: Boolean) = if (video) "video" else "lyric"

        /** 这次用哪个：选过而且还在就用它。没选过时，视频说话多，标准版够准又快；歌词用已下载里最准的。 */
        fun pick(ready: Collection<AsrModel>, chosen: Map<String, AsrModel>, video: Boolean): AsrModel =
            chosen[use(video)]?.takeIf { it in ready }
                ?: (if (video) emptyList() else listOf(AsrModel.NANO, AsrModel.QWEN)).firstOrNull { it in ready }
                ?: AsrModel.SENSE
    }
}
