package top.nekoh2o.player.data.store

import android.content.Context
import com.google.gson.Gson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.model.Song

/** 本机存的设置和进度：以前的版本存的要读得出来。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class SavedDataTest {
    private val app = RuntimeEnvironment.getApplication()

    private fun prefs(name: String) = app.getSharedPreferences(name, Context.MODE_PRIVATE)

    private fun videoSettings(json: String): VideoSettings {
        prefs("video_settings").edit().putString("settings_json", json).commit()
        return VideoSettingsStore(app).state.value
    }

    private val danmaku = """{"a":false,"b":0.5,"c":1.5,"d":0.8,"e":0.5,"f":60,"g":true,"h":1.0,"i":false,"j":true,
        "k":false,"l":true,"m":false,"n":true,"o":false,"p":"serif","q":["剧透"]}"""

    /** 正式版 1.8.3 存出来的就是这样：字段名被混淆成按声明顺序的字母。 */
    @Test
    fun `video settings from the last release survive the update`() {
        val saved = videoSettings("""{"a":$danmaku,"b":{"a":64,"b":1.5,"c":15,"d":3.0,"e":false,"f":false,"g":false,"h":true,"i":false,"j":1.5,"k":5,"l":1}}""")
        assertEquals(DanmakuSettings(false, 0.5f, 1.5f, 0.8f, 0.5f, 60, true, 1f, false, true, false, true, false, true, false, "serif", listOf("剧透")), saved.danmaku)
        assertEquals(
            PlayerSettings(64, 1.5f, 3f, autoFullscreen = false, autoPlayNext = false, rememberProgress = false,
                keepPlaying = true, syncHistory = false, gestureSensitivity = 1.5f, autoHideControlsSec = 5, seekBarStyle = 1),
            saved.player
        )
    }

    /** 1.3 到 1.6 没有「返回后接着放」和「同步观看历史」，1.7 到 1.8.0 只有后一个。 */
    @Test
    fun `player settings with fewer fields are matched by how many there are`() {
        val oldest = videoSettings("""{"a":$danmaku,"b":{"a":64,"b":1.5,"c":15,"d":3.0,"e":false,"f":false,"g":false,"h":1.5,"i":5,"j":1}}""").player
        assertEquals(listOf(false, true, 1.5f, 5, 1), oldest.run { listOf(keepPlaying, syncHistory, gestureSensitivity, autoHideControlsSec, seekBarStyle) })
        val later = videoSettings("""{"a":$danmaku,"b":{"a":64,"b":1.5,"c":15,"d":3.0,"e":false,"f":false,"g":false,"h":false,"i":1.5,"j":5,"k":1}}""").player
        assertEquals(listOf(false, false, 1.5f, 5, 1), later.run { listOf(keepPlaying, syncHistory, gestureSensitivity, autoHideControlsSec, seekBarStyle) })
    }

    @Test
    fun `plain names, missing and unknown fields are all fine`() {
        val saved = videoSettings("""{"danmaku":{"opacity":0.5,"以后加的":1},"player":{"longPressSpeed":1.0}}""")
        assertEquals(DanmakuSettings(opacity = 0.5f), saved.danmaku)
        assertEquals("关掉的长按倍速不能又变回来", 1f, saved.player.longPressSpeed)
        assertTrue(saved.player.pictureInPicture)
        assertEquals(VideoSettings(), videoSettings("坏的"))
    }

    /** 长按倍速的默认值从 2 改成了 3：没动过的跟着变，自己选的不变。 */
    @Test
    fun `the old default long press speed becomes 3 once`() {
        assertEquals(3f, videoSettings("""{"player":{"longPressSpeed":2.0,"doubleTapSeekSec":15}}""").player.longPressSpeed)
        assertEquals(1.5f, videoSettings("""{"player":{"longPressSpeed":1.5}}""").player.longPressSpeed)
        val store = VideoSettingsStore(app)
        store.save(VideoSettings(player = PlayerSettings(longPressSpeed = 2f)))
        assertEquals(2f, VideoSettingsStore(app).state.value.player.longPressSpeed)
    }

    @Test
    fun `video settings are read back as they were saved`() {
        val store = VideoSettingsStore(app)
        val mine = VideoSettings(DanmakuSettings(blockWords = listOf("剧透")), PlayerSettings(subtitles = true, subtitleLanguage = "zh", pictureInPicture = false))
        store.save(mine)
        assertEquals(mine, VideoSettingsStore(app).state.value)
    }

    @Test
    fun `watch history from the last release survives the update`() {
        prefs("video_history").edit().putString("entries", """[
            {"a":"BV1","b":1,"c":2,"d":"旧","e":"c","f":"UP","g":100,"h":50000,"i":10},
            {"a":"BV2","b":3,"c":4,"d":"新","e":"c","f":"UP","g":100,"h":20000,"i":20}]""").commit()
        val store = VideoHistoryStore(app)
        assertEquals(listOf("新", "旧"), store.list().map { it.title })
        assertEquals(WatchEntry("BV1", 1, 2, "旧", "c", "UP", 100, 50_000, 10), store.entry("BV1"))
        store.upsert(WatchEntry("BV3", title = "刚看的"))
        assertEquals(listOf("刚看的", "新", "旧"), VideoHistoryStore(app).list().map { it.title })
    }

    // ==================== 播放列表和进度 ====================

    private val songs = List(3) { Song(it.toLong() + 1, "歌$it", "歌手") }

    @Test
    fun `the playing position is saved on its own`() {
        val store = SettingsStore(app)
        store.savePlaybackState(songs, 0, 0)
        store.savePlaybackPosition(2, 83_000)
        assertEquals(SettingsStore.PlaybackState(songs, 2, 83_000), SettingsStore(app).loadPlaybackState())
    }

    @Test
    fun `a position saved by older versions is still used`() {
        prefs("settings").edit().putString("play_queue", Gson().toJson(songs)).putInt("play_index", 1).putLong("play_position", 5_000).commit()
        assertEquals(SettingsStore.PlaybackState(songs, 1, 5_000), SettingsStore(app).loadPlaybackState())
    }

    /** 以前清空播放列表后，下次打开又会冒出来。 */
    @Test
    fun `an emptied queue does not come back`() {
        val store = SettingsStore(app)
        store.savePlaybackState(songs, 1, 0)
        store.savePlaybackState(emptyList(), 0, 0)
        assertNull(SettingsStore(app).loadPlaybackState())
    }
}
