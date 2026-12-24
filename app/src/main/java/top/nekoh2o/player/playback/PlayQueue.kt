package top.nekoh2o.player.playback

import top.nekoh2o.player.data.model.Song

/** 播放列表，和播放器里的一一对应。不跟界面走：关掉界面再打开，接着用正在放的这份。 */
internal object PlayQueue {
    val songs = mutableListOf<Song>()
}
