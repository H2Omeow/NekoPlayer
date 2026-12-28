package top.nekoh2o.player.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import java.io.IOException

/** 这首歌没有能放的地址（下架、要会员等），再试也没用。 */
internal open class UnplayableSongException(message: String) : IOException(message)

internal fun Throwable.isUnplayableSong() = causes().any { it is UnplayableSongException }
internal fun Throwable.isMissingFile() = causes().any { it is LocalFileMissing }
private fun Throwable.causes() = generateSequence(this) { it.cause }

/**
 * 一首放不了就放下一首，不让整个列表停在这里。
 *
 * 确定放不了的可以一直往后找；取不到的（多半是断网）连着 [LIMIT] 首就停，
 * 退回最先出问题的那首和当时的位置，网络好了点一下播放就能接上。
 */
@OptIn(UnstableApi::class)
internal class SkipUnplayable(
    private val player: Player,
    /** 和视频换声音的途中不能换歌。 */
    private val allowed: () -> Boolean = { true },
    private val onSkipped: (index: Int, error: PlaybackException) -> Unit = { _, _ -> }
) : Player.Listener {
    private var first: Pair<Int, Long>? = null
    private var skipped = 0
    private var unreachable = 0
    private var goingBack = false

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        if (isPlaying) forget()
    }

    override fun onPlayerError(error: PlaybackException) {
        if (!player.playWhenReady || !allowed()) return
        val index = player.currentMediaItemIndex
        val (firstIndex, firstPosition) = first ?: (index to player.currentPosition).also { first = it }
        if (!error.isUnplayableSong()) unreachable++
        val next = player.nextMediaItemIndex
        if (player.repeatMode != Player.REPEAT_MODE_ONE && next != C.INDEX_UNSET && next != index &&
            ++skipped < player.mediaItemCount && unreachable < LIMIT
        ) {
            onSkipped(index, error)
            player.seekTo(next, 0)
            player.prepare()
        } else {
            forget()
            if (firstIndex != index) {
                goingBack = true
                player.seekTo(firstIndex, firstPosition)
            }
        }
    }

    /** 出错停住之后，不重新加载的话怎么拖、怎么切都没有反应。 */
    override fun onPositionDiscontinuity(old: Player.PositionInfo, new: Player.PositionInfo, reason: Int) {
        if (reason != Player.DISCONTINUITY_REASON_SEEK) return
        if (goingBack) goingBack = false
        else if (player.playbackState == Player.STATE_IDLE && player.playerError != null) player.prepare()
    }

    private fun forget() {
        first = null
        skipped = 0
        unreachable = 0
    }

    private companion object {
        const val LIMIT = 3
    }
}
