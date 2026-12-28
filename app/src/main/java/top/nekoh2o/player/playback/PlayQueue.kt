package top.nekoh2o.player.playback

import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.ui.PlayMode

/** 播放列表，和播放器里的一一对应。不跟界面走：关掉界面再打开，接着用正在放的这份。 */
internal object PlayQueue {
    val songs = mutableListOf<Song>()
}

/** 播放器停在或者正在放的歌。 */
internal data class NowPlaying(val song: Song, val playing: Boolean, val positionMs: Long, val durationMs: Long = 0)

internal fun Song.toMediaItem(): MediaItem =
    MediaItem.Builder()
        .setMediaId(id.toString())
        .setUri(SongPlaybackUri.encode(this))
        .setMediaMetadata(
            MediaMetadata.Builder()
                .setTitle(nm)
                .setArtist(ar)
                .apply { pc?.let { setArtworkUri(Uri.parse("$it?param=500y500")) } }
                .build()
        )
        .build()

internal fun Player.setMode(mode: PlayMode) {
    repeatMode = if (mode == PlayMode.SINGLE) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_ALL
    shuffleModeEnabled = mode == PlayMode.RANDOM
}
