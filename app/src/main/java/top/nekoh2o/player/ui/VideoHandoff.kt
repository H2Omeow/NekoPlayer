package top.nekoh2o.player.ui

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import top.nekoh2o.player.playback.SoundHandoff
import top.nekoh2o.player.playback.SoundSide
import top.nekoh2o.player.ui.screens.video.VideoNow
import top.nekoh2o.player.ui.screens.video.VideoSession

/**
 * 视频正在转成音乐：歌已经换好、静音准备着，声音、进度、播放暂停都还是视频的，
 * 对齐之后才换过去，中间没有停顿。
 */
internal class VideoHandoff(
    val video: VideoSession,
    private val music: SoundSide,
    /** 音乐接手了。[from] 为空是已经在响，否则是没能对齐，要从这个位置直接接上。 */
    private val onDone: (from: Long?, playing: Boolean) -> Unit
) {
    private val core = video.core
    private var job: Job? = null
    private var over = false

    val playing: Boolean get() = !core.paused

    /** 音乐要等在这里：比视频现在的位置远一点。 */
    val startMs = core.currentPosition() + (SoundHandoff.LEAD_MS * core.speed).toLong()

    /** 歌换好之后调用。 */
    fun start(scope: CoroutineScope) {
        video.leaving = true
        video.onClosing = { finish(swapped = false, closing = true) }
        core.shareFocus(true)
        job = scope.launch { finish(SoundHandoff(core.sound, music).run(startMs)) }
    }

    /** 不等对齐了，马上换成音乐。 */
    fun finishNow() = finish(swapped = false)

    private fun finish(swapped: Boolean, closing: Boolean = false) {
        if (over) return
        val at = core.currentPosition()
        val playing = playing
        release(keepMusic = swapped)
        // 播放页还开着时只是暂停，否则关掉
        if (!closing) VideoNow.onMusicPlaying()
        core.ownSound()
        onDone(if (swapped) null else at, playing)
    }

    /** 不换了，接着看视频。 */
    fun abandon() {
        if (over) return
        release(keepMusic = false)
        core.ownSound()
    }

    private fun release(keepMusic: Boolean) {
        over = true
        job?.cancel()
        video.leaving = false
        video.onClosing = {}
        if (!keepMusic) music.pause()
        music.setGain(1f)
    }
}
