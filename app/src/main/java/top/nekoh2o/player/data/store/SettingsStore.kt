package top.nekoh2o.player.data.store

import android.app.ActivityManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import top.nekoh2o.player.data.festival.FestivalZone
import top.nekoh2o.player.data.model.AppSettings
import top.nekoh2o.player.data.model.AudioEffectEngine
import top.nekoh2o.player.data.model.AudioEffectSettings
import top.nekoh2o.player.data.model.BgSource
import top.nekoh2o.player.data.model.FestivalTheme
import top.nekoh2o.player.data.model.LyricStyle
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.model.SpectrumSettings
import top.nekoh2o.player.i18n.NekoI18n

class SettingsStore(context: Context) {

    /** 内存小或系统太老的手机，一直重画会卡，频谱默认不开，可以自己打开。 */
    private val modest = Build.VERSION.SDK_INT < Build.VERSION_CODES.N ||
        (context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager)?.isLowRamDevice == true

    private val prefs = context.applicationContext
        .getSharedPreferences("settings", Context.MODE_PRIVATE)

    /** 放到哪了、怎么循环。改得勤，不和整个播放列表放在一个文件里。 */
    private val playback = context.applicationContext
        .getSharedPreferences("playback", Context.MODE_PRIVATE)

    private val gson = Gson()

    fun load(): AppSettings = AppSettings(
        globalBgEnabled = prefs.getBoolean(KEY_G_ENABLED, true),
        globalMaskAlpha = prefs.getFloat(KEY_G_MASK, 0.6f),
        globalBlurRadius = prefs.getInt(KEY_G_BLUR, 15),
        fpBgSource = runCatching {
            BgSource.valueOf(prefs.getString(KEY_FP_BG, BgSource.COVER.name)!!)
        }.getOrDefault(BgSource.COVER),
        fpMaskAlpha = prefs.getFloat(KEY_FP_MASK, 0.4f),
        fpBlurRadius = prefs.getInt(KEY_FP_BLUR, 20),
        cacheEnabled = prefs.getBoolean(KEY_CACHE_ENABLED, true),
        controlAlpha = prefs.getFloat(KEY_CTRL_ALPHA, 0.3f),
        playbackSpeed = prefs.getFloat(KEY_SPEED, 1.0f),
        fadePlayback = prefs.getBoolean(KEY_FADE_PLAYBACK, true),
        fadeMilliseconds = prefs.getInt(KEY_FADE_MS, 300).coerceIn(50, 2000),
        floatingLyricEnabled = prefs.getBoolean(KEY_FLOAT_LYRIC, false),
        floatingLyricDoubleRow = prefs.getBoolean(KEY_FLOAT_DOUBLE_ROW, false),
        floatingLyricShowTranslation = prefs.getBoolean(KEY_FLOAT_TRANSLATION, true),
        floatingLyricStyle = LyricStyle.fromJson(prefs.getString(KEY_FLOAT_STYLE, null)),
        spectrum = prefs.getString(KEY_SPECTRUM, null)?.let(SpectrumSettings::fromJson) ?: SpectrumSettings(enabled = !modest),
        downloadDirUri = prefs.getString(KEY_DOWNLOAD_DIR, "") ?: "",
        audioQuality = prefs.getString(KEY_AUDIO_QUALITY, "exhigh") ?: "exhigh",
        landscapeMode = prefs.getBoolean(KEY_LANDSCAPE_MODE, false),
        uiScale = prefs.getFloat(KEY_UI_SCALE, 1.0f),
        audioEffects = AudioEffectSettings(
            engine = AudioEffectEngine.entries.getOrNull(prefs.getInt(KEY_AUDIO_ENGINE, 0))
                ?: AudioEffectEngine.NONE,
            eqBands = prefs.getString(KEY_EQ_BANDS, null)?.split(",")
                ?.map { it.toFloatOrNull() ?: 0f } ?: List(10) { 0f },
            eqPresetName = prefs.getString(KEY_EQ_PRESET, "") ?: "",
            bassBoost = prefs.getInt(KEY_BASS_BOOST, 0),
            virtualizer = prefs.getInt(KEY_VIRTUALIZER, 0),
            reverbWet = prefs.getInt(KEY_REVERB_WET, 0),
            reverbRoomSize = prefs.getInt(KEY_REVERB_ROOM, 50),
            reverbDamping = prefs.getInt(KEY_REVERB_DAMP, 30),
            loudnessGain = prefs.getInt(KEY_LOUDNESS, 0),
            masteringPresetId = prefs.getInt(KEY_MASTERING_PRESET, 0),
            masteringMix = prefs.getInt(KEY_MASTERING_MIX, 100)
        ).normalized(),
        customFontPath = prefs.getString(KEY_CUSTOM_FONT, "") ?: "",
        customFontName = prefs.getString(KEY_CUSTOM_FONT_NAME, "") ?: "",
        socialPushEnabled = prefs.getBoolean(KEY_SOCIAL_PUSH, true),
        language = prefs.getString(KEY_LANGUAGE, NekoI18n.SYSTEM) ?: NekoI18n.SYSTEM,
        festivalTheme = FestivalTheme.entries.firstOrNull { it.name == prefs.getString(KEY_FESTIVAL_THEME, null) }
            ?: FestivalTheme.AUTO,
        festivalNetworkTime = prefs.getBoolean(KEY_FESTIVAL_NETWORK, true),
        festivalZone = prefs.getString(KEY_FESTIVAL_ZONE, null) ?: FestivalZone.AUTO
    )

    fun save(s: AppSettings) {
        prefs.edit()
            .putBoolean(KEY_G_ENABLED, s.globalBgEnabled)
            .putFloat(KEY_G_MASK, s.globalMaskAlpha)
            .putInt(KEY_G_BLUR, s.globalBlurRadius)
            .putString(KEY_FP_BG, s.fpBgSource.name)
            .putFloat(KEY_FP_MASK, s.fpMaskAlpha)
            .putInt(KEY_FP_BLUR, s.fpBlurRadius)
            .putBoolean(KEY_CACHE_ENABLED, s.cacheEnabled)
            .putFloat(KEY_CTRL_ALPHA, s.controlAlpha)
            .putFloat(KEY_SPEED, s.playbackSpeed)
            .putBoolean(KEY_FADE_PLAYBACK, s.fadePlayback)
            .putInt(KEY_FADE_MS, s.fadeMilliseconds.coerceIn(50, 2000))
            .putBoolean(KEY_FLOAT_LYRIC, s.floatingLyricEnabled)
            .putBoolean(KEY_FLOAT_DOUBLE_ROW, s.floatingLyricDoubleRow)
            .putBoolean(KEY_FLOAT_TRANSLATION, s.floatingLyricShowTranslation)
            .putString(KEY_FLOAT_STYLE, s.floatingLyricStyle.toJson())
            .putString(KEY_SPECTRUM, s.spectrum.toJson())
            .putString(KEY_DOWNLOAD_DIR, s.downloadDirUri)
            .putString(KEY_AUDIO_QUALITY, s.audioQuality)
            .putBoolean(KEY_LANDSCAPE_MODE, s.landscapeMode)
            .putFloat(KEY_UI_SCALE, s.uiScale)
            .putInt(KEY_AUDIO_ENGINE, s.audioEffects.engine.value)
            .putString(KEY_EQ_BANDS, s.audioEffects.eqBands.joinToString(","))
            .putString(KEY_EQ_PRESET, s.audioEffects.eqPresetName)
            .putInt(KEY_BASS_BOOST, s.audioEffects.bassBoost)
            .putInt(KEY_VIRTUALIZER, s.audioEffects.virtualizer)
            .putInt(KEY_REVERB_WET, s.audioEffects.reverbWet)
            .putInt(KEY_REVERB_ROOM, s.audioEffects.reverbRoomSize)
            .putInt(KEY_REVERB_DAMP, s.audioEffects.reverbDamping)
            .putInt(KEY_LOUDNESS, s.audioEffects.loudnessGain)
            .putInt(KEY_MASTERING_PRESET, s.audioEffects.masteringPresetId)
            .putInt(KEY_MASTERING_MIX, s.audioEffects.masteringMix)
            .putString(KEY_CUSTOM_FONT, s.customFontPath)
            .putString(KEY_CUSTOM_FONT_NAME, s.customFontName)
            .putBoolean(KEY_SOCIAL_PUSH, s.socialPushEnabled)
            .putString(KEY_LANGUAGE, s.language)
            .putString(KEY_FESTIVAL_THEME, s.festivalTheme.name)
            .putBoolean(KEY_FESTIVAL_NETWORK, s.festivalNetworkTime)
            .putString(KEY_FESTIVAL_ZONE, s.festivalZone)
            .apply()
    }

    /** 设置改了就给新的一份，悬浮歌词这种不在界面里的地方靠它马上跟上。 */
    fun changes(): Flow<AppSettings> = callbackFlow {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, _ -> trySend(load()) }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        trySend(load())
        awaitClose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }.conflate().distinctUntilChanged()

    /** 悬浮歌词拖到了哪里；没拖过是 null。 */
    var floatingLyricPosition: Pair<Int, Int>?
        get() = if (prefs.contains(KEY_FLOAT_X)) prefs.getInt(KEY_FLOAT_X, 0) to prefs.getInt(KEY_FLOAT_Y, 0) else null
        set(value) = prefs.edit().run {
            if (value == null) remove(KEY_FLOAT_X).remove(KEY_FLOAT_Y)
            else putInt(KEY_FLOAT_X, value.first).putInt(KEY_FLOAT_Y, value.second)
        }.apply()

    companion object {
        private const val KEY_G_ENABLED = "g_bg_enabled"
        private const val KEY_G_MASK = "g_mask"
        private const val KEY_G_BLUR = "g_blur"
        private const val KEY_FP_BG = "fp_bg"
        private const val KEY_FP_MASK = "fp_mask"
        private const val KEY_FP_BLUR = "fp_blur"
        private const val KEY_CACHE_ENABLED = "cache_enabled"
        private const val KEY_CTRL_ALPHA = "ctrl_alpha"
        private const val KEY_SPEED = "playback_speed"
        private const val KEY_FADE_PLAYBACK = "fade_playback"
        private const val KEY_FADE_MS = "fade_milliseconds"
        private const val KEY_FLOAT_LYRIC = "floating_lyric"
        private const val KEY_FLOAT_DOUBLE_ROW = "floating_double_row"
        private const val KEY_FLOAT_TRANSLATION = "floating_translation"
        private const val KEY_FLOAT_STYLE = "floating_style"
        private const val KEY_FLOAT_X = "floating_x"
        private const val KEY_FLOAT_Y = "floating_y"
        private const val KEY_SPECTRUM = "spectrum"
        private const val KEY_DOWNLOAD_DIR = "download_dir_uri"
        private const val KEY_AUDIO_QUALITY = "audio_quality"
        private const val KEY_LANDSCAPE_MODE = "landscape_mode"
        private const val KEY_UI_SCALE = "ui_scale"
        private const val KEY_AUDIO_ENGINE = "audio_engine"
        private const val KEY_EQ_BANDS = "eq_bands"
        private const val KEY_EQ_PRESET = "eq_preset"
        private const val KEY_BASS_BOOST = "bass_boost"
        private const val KEY_VIRTUALIZER = "virtualizer"
        private const val KEY_REVERB_WET = "reverb_wet"
        private const val KEY_REVERB_ROOM = "reverb_room_size"
        private const val KEY_REVERB_DAMP = "reverb_damping"
        private const val KEY_LOUDNESS = "loudness_gain"
        private const val KEY_MASTERING_PRESET = "mastering_preset_id"
        private const val KEY_MASTERING_MIX = "mastering_mix"
        private const val KEY_CUSTOM_FONT = "custom_font_path"
        private const val KEY_CUSTOM_FONT_NAME = "custom_font_name"
        private const val KEY_SOCIAL_PUSH = "social_push_enabled"
        private const val KEY_LANGUAGE = "language_tag"
        private const val KEY_FESTIVAL_THEME = "festival_theme"
        private const val KEY_FESTIVAL_NETWORK = "festival_network_time"
        private const val KEY_FESTIVAL_ZONE = "festival_zone"

        // 播放状态保存
        private const val KEY_PLAY_QUEUE = "play_queue"
        private const val KEY_PLAY_INDEX = "play_index"
        private const val KEY_PLAY_POSITION = "play_position"
        private const val KEY_PLAY_MODE = "play_mode"
    }

    // ==================== 播放状态保存/恢复 ====================

    data class PlaybackState(
        val queue: List<Song>,
        val currentIndex: Int,
        val position: Long
    )

    /** 播放列表变了才存；空的就当没存过，下次打开不会又冒出来。 */
    fun savePlaybackState(queue: List<Song>, currentIndex: Int, position: Long) {
        prefs.edit().run {
            if (queue.isEmpty()) remove(KEY_PLAY_QUEUE) else putString(KEY_PLAY_QUEUE, gson.toJson(queue))
        }.apply()
        savePlaybackPosition(currentIndex, position)
    }

    /** 放到哪了，播放时隔几秒就存一次。 */
    fun savePlaybackPosition(currentIndex: Int, position: Long) =
        playback.edit().putInt(KEY_PLAY_INDEX, currentIndex).putLong(KEY_PLAY_POSITION, position).apply()

    fun loadPlaybackState(): PlaybackState? {
        val json = prefs.getString(KEY_PLAY_QUEUE, null) ?: return null
        val queue: List<Song> = runCatching {
            gson.fromJson<List<Song>>(json, object : TypeToken<List<Song>>() {}.type)
        }.getOrNull().orEmpty()
        if (queue.isEmpty()) return null
        return PlaybackState(
            queue,
            playback.getInt(KEY_PLAY_INDEX, prefs.getInt(KEY_PLAY_INDEX, 0)),
            playback.getLong(KEY_PLAY_POSITION, prefs.getLong(KEY_PLAY_POSITION, 0))
        )
    }

    fun clearPlaybackState() = savePlaybackState(emptyList(), 0, 0)

    /** 列表循环、单曲循环还是随机。 */
    var playMode: String
        get() = playback.getString(KEY_PLAY_MODE, "") ?: ""
        set(value) = playback.edit().putString(KEY_PLAY_MODE, value).apply()
}
