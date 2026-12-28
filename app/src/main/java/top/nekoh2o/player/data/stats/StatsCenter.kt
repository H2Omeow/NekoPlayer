package top.nekoh2o.player.data.stats

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import java.io.File
import java.util.concurrent.Executors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.data.repo.MusicVideo
import top.nekoh2o.player.data.store.VideoHistoryStore
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.ui.components.songKey

/** 全应用一份的听歌、看视频记录。 */
object StatsCenter {
    private lateinit var app: Context
    lateinit var store: StatsStore
        private set

    /** 写文件都排在这一个线程里，不占界面和播放的线程。 */
    private val writer = Executors.newSingleThreadExecutor { Thread(it, "stats").apply { priority = Thread.MIN_PRIORITY } }
    private val prefs by lazy { app.getSharedPreferences("play_stats", Context.MODE_PRIVATE) }
    private val _enabled = MutableStateFlow(true)
    val enabled: StateFlow<Boolean> = _enabled

    fun start(context: Context, historySongs: () -> Int) {
        app = context.applicationContext
        store = StatsStore(File(app.filesDir, "stats"))
        _enabled.value = prefs.getBoolean("enabled", true)
        if (!prefs.contains("songs_before")) writer.execute { runCatching { importOld(historySongs()) } }
    }

    fun setEnabled(on: Boolean) {
        prefs.edit().putBoolean("enabled", on).apply()
        _enabled.value = on
    }

    /** 开始记录之前播放历史里已有的歌数：没有时间和时长，只能说一声。 */
    val songsBefore: Int get() = prefs.getInt("songs_before", 0)

    /** 从看视频的历史里估出来的有几条。 */
    val videosBefore: Int get() = prefs.getInt("videos_before", 0)

    suspend fun <T> io(work: StatsStore.() -> T): T = withContext(Dispatchers.IO) { store.work() }

    suspend fun clear() {
        io { clear() }
        prefs.edit().putInt("songs_before", 0).putInt("videos_before", 0).apply()
    }

    /** 以前的看视频历史有最后观看的时间和位置，把看到的位置当作时长算进来。 */
    private fun importOld(songs: Int) {
        store.begin()
        val seen = VideoHistoryStore(app).list().filter { it.updatedAt > 0 && it.positionMs >= PlayRecorder.MIN_MS }
        // 先记下来再写：中途被关掉宁可少几条，也不要下次再加一遍
        prefs.edit().putInt("songs_before", songs).putInt("videos_before", seen.size).commit()
        seen.sortedBy { it.updatedAt }.forEach {
            val seconds = (it.positionMs / 1000).toInt()
            store.add(
                video(it.bvid, it.title, it.upName, it.cover), it.updatedAt - it.positionMs, seconds, 1, if (it.progress >= 0.9f) 1 else 0
            )
        }
    }

    private val asked = HashSet<Long>()

    /** 给听得多的网易云歌曲补上专辑名；补到了返回 true。没网、查不到都不要紧，下次打开软件再问。 */
    suspend fun findAlbums(report: StatsReport): Boolean {
        val wanted = report.topItems.mapNotNull { it.item }
            .filter { it.album.isBlank() && it.source == "netease" && it.song != null && asked.add(it.song.id) }
        if (wanted.isEmpty()) return false
        val names = runCatching {
            ApiFactory.music.songDetail(wanted.joinToString(",") { it.song!!.id.toString() }).songs.associate { it.id to it.al?.name.orEmpty() }
        }.getOrNull() ?: return false
        val found = wanted.mapNotNull { item -> names[item.song!!.id]?.takeIf { it.isNotBlank() }?.let { item.copy(album = it) } }
        if (found.isNotEmpty()) io { describe(found) }
        return found.isNotEmpty()
    }

    // ==================== 记录 ====================

    fun song(song: Song) = StatItem(
        key = StatKind.MUSIC.prefix + songKey(song), name = song.nm, artist = song.ar, album = song.local?.album.orEmpty(),
        cover = song.pc.orEmpty(), source = song.source, song = song
    )

    fun video(bvid: String, title: String, up: String, cover: String) =
        StatItem(StatKind.VIDEO.prefix + bvid, title, up, cover = cover, source = "bilibili")

    fun video(song: Song) = song(song).copy(key = StatKind.VIDEO.prefix + songKey(song))

    fun video(mv: MusicVideo) =
        StatItem(StatKind.VIDEO.prefix + "mv:${mv.source}:${mv.id}", mv.title, mv.artist, cover = mv.artwork.orEmpty(), source = "mv")

    /**
     * 跟着一个播放器记。[item] 说现在放的是什么；暂时说不清（列表正在换）时返回 null，接着算原来的。
     * 播放器释放时自己收尾。
     */
    @OptIn(UnstableApi::class)
    fun follow(player: ExoPlayer, item: () -> StatItem?) {
        val handler = Handler(Looper.getMainLooper())
        val recorder = PlayRecorder(::save, SystemClock::elapsedRealtime)
        var now: StatItem? = null
        fun refresh(playing: Boolean = player.isPlaying) {
            if (!_enabled.value) now = null
            else if (player.mediaItemCount == 0) now = null
            else item()?.let { now = it }
            recorder.update(now, playing, player.playbackParameters.speed, player.duration.takeIf { it != C.TIME_UNSET } ?: 0)
        }
        val tick = object : Runnable {
            override fun run() {
                recorder.tick()
                refresh()
                if (player.isPlaying) handler.postDelayed(this, PlayRecorder.TICK_MS)
            }
        }
        player.addListener(object : Player.Listener {
            override fun onMediaItemTransition(mediaItem: androidx.media3.common.MediaItem?, reason: Int) {
                if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO || reason == Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) recorder.ended()
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) recorder.ended()
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                handler.removeCallbacks(tick)
                if (isPlaying) handler.postDelayed(tick, PlayRecorder.TICK_MS)
            }

            override fun onEvents(player: Player, events: Player.Events) {
                if (events.containsAny(
                        Player.EVENT_TIMELINE_CHANGED, Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_IS_PLAYING_CHANGED,
                        Player.EVENT_PLAYBACK_PARAMETERS_CHANGED
                    )
                ) refresh()
            }
        })
        player.addAnalyticsListener(object : AnalyticsListener {
            override fun onPlayerReleased(eventTime: AnalyticsListener.EventTime) {
                handler.removeCallbacks(tick)
                recorder.update(null, false)
            }
        })
    }

    private fun save(item: StatItem, startMs: Long, seconds: Int, plays: Int, finished: Int) = writer.execute {
        runCatching { store.add(item, startMs, seconds, plays, finished) }.onFailure { AppLog.warn("stats", "没记下来", it) }
    }
}
