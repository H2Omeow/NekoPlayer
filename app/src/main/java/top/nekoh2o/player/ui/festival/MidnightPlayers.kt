package top.nekoh2o.player.ui.festival

import android.content.Context
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull
import top.nekoh2o.player.AppVisibility
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoSettingsStore
import top.nekoh2o.player.playback.MidnightPlayer
import top.nekoh2o.player.playback.PlaybackService
import top.nekoh2o.player.playback.ReadyAddress
import top.nekoh2o.player.playback.SoundSide
import top.nekoh2o.player.ui.screens.video.VideoNow
import top.nekoh2o.player.ui.screens.video.VideoRequest
import top.nekoh2o.player.ui.screens.video.VideoStart

private const val POLL_MS = 40L
private const val PATIENCE_MS = 25_000L

/** 隔一会儿看一次，直到 [look] 有结果；[look] 自己说不用等了，或者太久了，都是 null。 */
private suspend fun <T : Any> poll(look: () -> Result<T>?): T? = withTimeoutOrNull(PATIENCE_MS) {
    var found = look()
    while (found == null) {
        delay(POLL_MS)
        found = look()
    }
    found.getOrNull()
}

/** 从头看这个视频，不管上次看到哪里。 */
internal fun watchFromStart(bvid: String, startMs: Long = 0) {
    VideoNow.openRequest = VideoRequest(bvid, VideoStart(startMs, page = 1), fresh = true)
}

/** 推荐的视频：软件开着就在视频页里放，在后台就当成歌放。 */
internal class MidnightVideoPlayer(
    context: Context,
    private val video: MidnightVideo,
    private val asSong: (Song) -> MidnightSongPlayer,
    /** 收起会挡住视频页的东西。 */
    private val uncover: () -> Unit
) : MidnightPlayer {
    private val repo = VideoRepository()
    private val music = asSong(song(video.bvid, video.title, video.artist))
    private val videoSpeed = VideoSettingsStore(context).load().player.defaultSpeed
    private var side: SoundSide? = null
    private var song: MidnightSongPlayer? = null

    /** 取地址、缓冲都要时间，提前一点打开。 */
    override val early = 3_000L
    override val speed: Float get() = if (AppVisibility.foreground) videoSpeed else music.speed
    override val mine: Boolean get() = song?.mine ?: (side != null && VideoNow.session?.core?.sound === side)

    override suspend fun prepare() {
        if (!AppVisibility.foreground) music.prepare()
    }

    override suspend fun open(startMs: Long): SoundSide? {
        if (!AppVisibility.foreground) return music.also { song = it }.open(startMs)
        uncover()
        watchFromStart(video.bvid, startMs)
        return poll {
            val session = VideoNow.session?.takeIf { it.bvid == video.bvid && VideoNow.openRequest == null }
            when {
                session == null -> null
                session.error != null || session.playError != null -> Result.failure(IllegalStateException())
                session.core.isPlaying && session.core.currentPosition() > startMs -> Result.success(session.core.sound)
                else -> null
            }
        }.also { side = it }
    }

    /** 视频没了就搜一个同名的，从头放。 */
    override suspend fun rescue(): Boolean {
        val found = attempt { repo.search("${video.artist} ${video.title}") }.getOrNull()?.items?.firstOrNull {
            it.bvid != video.bvid && video.artist in it.title && video.title in it.title && it.durationSec in 120..300
        } ?: return false
        if (AppVisibility.foreground) {
            watchFromStart(found.bvid)
            return true
        }
        val side = asSong(BiliMusic.of(found)).open(0) ?: return false
        side.setGain(1f)
        side.play()
        return true
    }

    private fun song(bvid: String, title: String, artist: String) =
        BiliMusic.of(VideoItem(bvid = bvid, title = title, cover = "", upName = artist))
}

/** 自己选的歌：插到正在放的那首后面，切过去放，列表里别的歌不动。 */
internal class MidnightSongPlayer(
    private val song: Song,
    override val speed: Float,
    /** 换到这首歌，停在这个位置；播放器还没就绪是 false。 */
    private val cue: (Song, Long) -> Boolean
) : MidnightPlayer {
    /** 换歌要重新缓冲，原来那首早停一点点，新的就能准时出声。 */
    override val early = 1_500L
    override val mine: Boolean get() = PlaybackService.isOn(song)

    override suspend fun prepare() {
        ReadyAddress.fetch(song)
    }

    override suspend fun open(startMs: Long): SoundSide? {
        // 先确认放得了再换，不然原来那首就白停了
        if (!ReadyAddress.fetch(song)) return null
        PlaybackService.sound?.let { now ->
            for (step in 7 downTo 0) {
                now.setGain(step / 8f)
                delay(15)
            }
            now.pause()
        }
        val side = if (cue(song, startMs)) poll { PlaybackService.sound?.takeIf { it.ready && mine }?.let { Result.success(it) } } else null
        if (side == null) PlaybackService.sound?.setGain(1f)
        return side
    }
}
