package top.nekoh2o.player.data.store

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject

/** 弹幕可自定义项。默认值按 B 站网页端手感给。 */
@Serializable
data class DanmakuSettings(
    val enabled: Boolean = true,
    val opacity: Float = 1f,
    val fontScale: Float = 1f,
    val speed: Float = 1f,
    val area: Float = 0.75f,
    val density: Int = 120,
    val bold: Boolean = false,
    val strokeWidth: Float = 0.6f,
    val shadow: Boolean = true,
    val showScroll: Boolean = true,
    val showTop: Boolean = true,
    val showBottom: Boolean = true,
    val keepColor: Boolean = true,
    val smartOcclusion: Boolean = false,
    val mergeDuplicate: Boolean = true,
    val fontFamily: String = "system",
    val blockWords: List<String> = emptyList(),
    /** 高级弹幕：别人编排好位置和动作的文字，有时会挡住画面。 */
    val showAdvanced: Boolean = true
) {
    fun normalized(): DanmakuSettings = copy(
        opacity = opacity.coerceIn(0.15f, 1f),
        fontScale = fontScale.coerceIn(0.6f, 2f),
        speed = speed.coerceIn(0.4f, 2.2f),
        area = area.coerceIn(0.25f, 1f),
        density = density.coerceIn(20, 400),
        strokeWidth = strokeWidth.coerceIn(0f, 3f),
        blockWords = blockWords.map { it.trim() }.filter { it.isNotEmpty() }.distinct().take(100)
    )
}

/** 播放器可自定义项。 */
@Serializable
data class PlayerSettings(
    val defaultQuality: Int = 80,
    val defaultSpeed: Float = 1f,
    val longPressSpeed: Float = 3f,
    val autoFullscreen: Boolean = true,
    val autoPlayNext: Boolean = true,
    val rememberProgress: Boolean = true,
    /** 从视频页返回后在底部小播放器里接着放。 */
    val keepPlaying: Boolean = false,
    /** 登录后把观看进度同步到 B 站账号的历史记录。 */
    val syncHistory: Boolean = true,
    val gestureSensitivity: Float = 1f,
    val autoHideControlsSec: Int = 3,
    val seekBarStyle: Int = 0,
    /** 有字幕就显示，在播放器的字幕菜单里开关；[subtitleLanguage] 是上次选的语言。 */
    val subtitles: Boolean = false,
    val subtitleLanguage: String = "",
    /** 离开软件时在系统小窗里接着放。 */
    val pictureInPicture: Boolean = true
) {
    fun normalized(): PlayerSettings = copy(
        defaultSpeed = defaultSpeed.coerceIn(0.5f, 2f),
        // 1 是关闭长按倍速
        longPressSpeed = if (longPressSpeed <= 1f) 1f else longPressSpeed.coerceIn(1.5f, 4f),
        gestureSensitivity = gestureSensitivity.coerceIn(0.5f, 2f),
        autoHideControlsSec = autoHideControlsSec.coerceIn(1, 10),
        seekBarStyle = seekBarStyle.coerceIn(0, 1)
    )
}

@Serializable
data class VideoSettings(
    val danmaku: DanmakuSettings = DanmakuSettings(),
    val player: PlayerSettings = PlayerSettings(),
    /** 存的时候默认值是哪一版的；3.0.0 以前存的没有这一项。 */
    val revision: Int = 1
) {
    fun normalized(): VideoSettings = VideoSettings(danmaku.normalized(), player.normalized())
}

/** 视频模块的本地偏好。单独一个文件，避免和音乐设置互相影响。 */
class VideoSettingsStore(context: Context) {

    private val prefs = context.applicationContext
        .getSharedPreferences("video_settings", Context.MODE_PRIVATE)

    private val _state = MutableStateFlow(load())
    val state: StateFlow<VideoSettings> = _state.asStateFlow()

    fun load(): VideoSettings {
        val raw = prefs.getString(KEY, null) ?: return VideoSettings()
        return runCatching {
            val saved = named(StoredJson.parseToJsonElement(raw).jsonObject)
            val read = StoredJson.decodeFromJsonElement(VideoSettings.serializer(), saved).normalized()
            // 3.0.0 起长按默认 3 倍速，以前存下的默认值 2 跟着改；以后用户自己选的 2 不动
            if (REVISION in saved || read.player.longPressSpeed != 2f) read
            else read.copy(player = read.player.copy(longPressSpeed = PlayerSettings().longPressSpeed))
        }.getOrDefault(VideoSettings())
    }

    /** 把 2.0.0 以前存的内容认回来，见 [withFieldNames]。 */
    private fun named(saved: JsonObject): JsonObject = JsonObject(
        saved.withFieldNames(listOf("danmaku", "player")).mapValues { (part, value) ->
            val fields = value as? JsonObject ?: return@mapValues value
            // 播放器设置中途加过两次字段，按个数认出是哪一版存的
            val later = setOf("keepPlaying", "syncHistory").take((OLD_PLAYER.size - fields.size).coerceIn(0, 2)).toSet()
            fields.withFieldNames(if (part == "danmaku") OLD_DANMAKU else OLD_PLAYER - later)
        }
    )

    fun save(settings: VideoSettings) {
        val normalized = settings.normalized()
        prefs.edit().putString(KEY, StoredJson.encodeToString(VideoSettings.serializer(), normalized)).apply()
        _state.value = normalized
    }

    fun update(block: (VideoSettings) -> VideoSettings) {
        save(block(_state.value))
    }

    fun resetDanmaku() {
        save(_state.value.copy(danmaku = DanmakuSettings()))
    }

    fun resetPlayer() {
        save(_state.value.copy(player = PlayerSettings()))
    }

    fun resetAll() {
        save(VideoSettings())
    }

    private companion object {
        const val KEY = "settings_json"
        const val REVISION = "revision"

        val OLD_DANMAKU = listOf(
            "enabled", "opacity", "fontScale", "speed", "area", "density", "bold", "strokeWidth", "shadow",
            "showScroll", "showTop", "showBottom", "keepColor", "smartOcclusion", "mergeDuplicate", "fontFamily", "blockWords"
        )
        val OLD_PLAYER = listOf(
            "defaultQuality", "defaultSpeed", "doubleTapSeekSec", "longPressSpeed", "autoFullscreen", "autoPlayNext",
            "rememberProgress", "keepPlaying", "syncHistory", "gestureSensitivity", "autoHideControlsSec", "seekBarStyle"
        )
    }
}
