package top.nekoh2o.player.widget

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.drawable.BitmapDrawable
import android.os.Build
import android.os.PowerManager
import android.util.Log
import android.widget.RemoteViews
import androidx.core.graphics.ColorUtils
import coil.imageLoader
import coil.request.ImageRequest
import coil.size.Scale
import coil.transform.RoundedCornersTransformation
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.model.coverColors
import top.nekoh2o.player.data.stats.StatDates
import top.nekoh2o.player.data.stats.StatKind
import top.nekoh2o.player.data.stats.StatRange
import top.nekoh2o.player.data.stats.StatSpan
import top.nekoh2o.player.data.stats.StatsCenter
import top.nekoh2o.player.data.stats.statsReport
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.data.sync.SyncSection
import top.nekoh2o.player.playback.FloatingLyricState
import top.nekoh2o.player.playback.LyricFollower
import top.nekoh2o.player.playback.NowPlaying
import top.nekoh2o.player.playback.PlaybackService
import top.nekoh2o.player.playback.SleepTimer
import top.nekoh2o.player.playback.lyricIndexAt
import top.nekoh2o.player.ui.components.artworkUrl

/** 封面和从封面里取的底色。 */
internal class WidgetCover(val url: String, val picture: Bitmap, val color: Int)

/** 正在唱的这一句和前后各两句，没有的是空的；[progress] 是整首放了千分之几。 */
internal data class WidgetLyric(val lines: List<String> = List(5) { "" }, val progress: Int = 0) {
    /** 没有歌词，或者还没唱到第一句时是空的。 */
    val now: String get() = lines[2]

    companion object {
        fun at(lines: List<LyricLine>, positionMs: Long, durationMs: Long): WidgetLyric {
            val index = lyricIndexAt(lines, positionMs)
            return WidgetLyric(
                // 间奏那一句没有字
                (index - 2..index + 2).map { at -> lines.getOrNull(at)?.text?.trim()?.ifEmpty { "♪" }.orEmpty() },
                // 百分之一动一次就够了，不用每次都重画
                if (durationMs > 0) (positionMs * 100 / durationMs).toInt().coerceIn(0, 100) * 10 else 0
            )
        }
    }
}

/** 桌面小组件：把正在放的歌、歌词和统计送过去。没放小组件时几乎什么都不做。 */
internal object Widgets {
    private const val TAG = "Widgets"
    private const val COVER = 240
    private lateinit var app: PlayerApp
    private val scope = CoroutineScope(
        SupervisorJob() + Dispatchers.Main + CoroutineExceptionHandler { _, error -> Log.w(TAG, "小组件没能更新", error) }
    )
    private val lyrics by lazy { LyricFollower(app, scope) }
    private var drawing: Job? = null
    private var following: Job? = null
    private var cover: WidgetCover? = null

    /** [lyric] 是哪首歌的。 */
    private var sung: Song? = null
    private var lyric = WidgetLyric()

    fun start(app: PlayerApp) {
        this.app = app
        scope.launch { app.localStore.changes.collect { if (it == SyncSection.FAVORITES) refresh() } }
        scope.launch { merge(FloatingLyricState.enabled, SleepTimer.minutes).collect { Tiles.refresh(app) } }
    }

    /** 播放情况变了就叫一下：换歌、暂停、拖动、收藏。 */
    fun refresh() {
        if (!::app.isInitialized) return
        drawing?.cancel()
        drawing = scope.launch {
            // 换歌时几件事连着来，等它们都过去再画
            delay(80)
            Tiles.refresh(app)
            if (placed(PlayerWidget::class.java).isNotEmpty() || placed(LyricsWidget::class.java).isNotEmpty()) {
                drawSong()
                follow()
            }
            if (placed(StatsWidget::class.java).isNotEmpty()) drawStats()
            for (id in placed(ShortcutsWidget::class.java)) put(id, WidgetViews.shortcuts(app))
        }
    }

    /** 小组件上的收藏键。 */
    fun toggleFavorite() {
        scope.launch { now()?.let { app.localStore.toggleFav(it.song) } }
    }

    /** 播放器没开着时，显示上次停在哪首。 */
    private suspend fun now(): NowPlaying? = PlaybackService.current() ?: withContext(Dispatchers.IO) {
        SettingsStore(app).loadPlaybackState()?.run { NowPlaying(queue[currentIndex.coerceIn(queue.indices)], false, position) }
    }

    private suspend fun drawSong() {
        val now = now()
        val url = now?.song?.pc.orEmpty()
        if (cover?.url != url) cover = null
        draw(now)
        if (cover != null || url.isEmpty()) return
        cover = loadCover(url) ?: return
        draw(now())
    }

    private fun draw(now: NowPlaying?) {
        if (now != null && PlaybackService.current() != null) advance(now)
        else if (now?.song != sung) {
            sung = now?.song
            lyric = WidgetLyric()
        }
        val favorite = now != null && app.localStore.isFav(now.song)
        for (id in placed(PlayerWidget::class.java)) put(id, sized(id) { WidgetViews.player(app, it, now, favorite, cover, lyric) })
        for (id in placed(LyricsWidget::class.java)) put(id, sized(id) { WidgetViews.lyrics(app, it, now?.song, cover, lyric) })
    }

    /** 歌词和进度跟上，和刚才一样就返回 false。 */
    private fun advance(now: NowPlaying): Boolean {
        val next = WidgetLyric.at(lyrics.linesOf(now.song), now.positionMs, now.durationMs)
        if (now.song == sung && next == lyric) return false
        sung = now.song
        lyric = next
        return true
    }

    /** 放着歌的时候跟着歌词走。屏幕关着就歇着，没人看。 */
    private fun follow() {
        if (following?.isActive == true) return
        following = scope.launch {
            while (true) {
                val now = PlaybackService.current()?.takeIf { it.playing } ?: break
                val seen = screenOn()
                if (seen && advance(now) && !drawLyric(now.song)) break
                delay(if (seen) 250 else 1000)
            }
        }
    }

    /** 只换歌词和进度，别的不动。没有小组件要显示它们时返回 false。 */
    private fun drawLyric(song: Song): Boolean {
        val manager = manager ?: return false
        val players = placed(PlayerWidget::class.java)
        val lyrics = placed(LyricsWidget::class.java)
        for (id in players) manager.partiallyUpdateAppWidget(id, sized(id) { WidgetViews.playerLyric(app, it, lyric) })
        for (id in lyrics) manager.partiallyUpdateAppWidget(id, sized(id) { WidgetViews.lyricLines(app, it, song, lyric) })
        return players.isNotEmpty() || lyrics.isNotEmpty()
    }

    private suspend fun drawStats() {
        val today = StatDates.of(System.currentTimeMillis())
        val from = StatDates.plus(today, -6)
        val week = StatsCenter.io { statsReport(read(from, today), StatKind.MUSIC, StatRange(StatSpan.WEEK, from, today), today) }
        for (id in placed(StatsWidget::class.java)) put(id, sized(id) { WidgetViews.stats(app, it, week, today) })
    }

    private suspend fun loadCover(url: String): WidgetCover? {
        val request = ImageRequest.Builder(app).data(artworkUrl(url, 300)).size(COVER).scale(Scale.FILL).allowHardware(false)
            .transformations(RoundedCornersTransformation(COVER * 0.13f)).build()
        val picture = (app.imageLoader.execute(request).drawable as? BitmapDrawable)?.bitmap ?: return null
        return withContext(Dispatchers.Default) { WidgetCover(url, picture, cardColor(picture)) }
    }

    /** 封面的主色压暗，上面的白字才看得清。 */
    internal fun cardColor(picture: Bitmap): Int {
        val step = max(1, min(picture.width, picture.height) / 40)
        val pixels = ArrayList<Int>()
        for (y in 0 until picture.height step step) for (x in 0 until picture.width step step) pixels += picture.getPixel(x, y)
        var color = ColorUtils.blendARGB(coverColors(pixels.toIntArray()).first, Color.BLACK, 0.45f)
        while (ColorUtils.calculateContrast(Color.WHITE, color) < 6) color = ColorUtils.blendARGB(color, Color.BLACK, 0.12f)
        return color
    }

    private fun screenOn(): Boolean {
        val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
        @Suppress("DEPRECATION")
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) power.isInteractive else power.isScreenOn
    }

    /** 有的设备（比如电视）不支持小组件。 */
    private val manager: AppWidgetManager? get() = AppWidgetManager.getInstance(app)

    private fun put(id: Int, views: RemoteViews) = manager?.updateAppWidget(id, views)

    private fun placed(kind: Class<out AppWidgetProvider>): List<Int> =
        manager?.getAppWidgetIds(ComponentName(app, kind))?.toList().orEmpty()

    /** 桌面竖着和横着时小组件不一样大，两种都画好，由桌面挑。 */
    private fun sized(id: Int, draw: (WidgetSize) -> RemoteViews): RemoteViews {
        val options = manager?.getAppWidgetOptions(id)
        fun size(width: String, height: String) = WidgetSize(options?.getInt(width) ?: 0, options?.getInt(height) ?: 0)
        val upright = size(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
        val sideways = size(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
        return if (upright == sideways) draw(upright) else RemoteViews(draw(sideways), draw(upright))
    }
}
