package top.nekoh2o.player.playback

import android.os.SystemClock
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.cache.MusicCache
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.ResolvedAudio
import top.nekoh2o.player.data.repo.SongQualityRepository

/** 提前取好的播放地址：零点要放的歌先取一份，到点马上能出声。 */
internal object ReadyAddress {
    private class Entry(val key: String, val audio: ResolvedAudio, val at: Long)

    @Volatile private var entry: Entry? = null

    /** 确认这首歌放得了，并把地址留着；下载过的不用取。 */
    suspend fun fetch(song: Song): Boolean {
        if (song.isLocal) return PlayerApp.instance.localLibrary.run { ready(); fileOf(song) != null }
        if (DownloadIndex.get(song) != null || of(song) != null) return true
        val audio = attempt { SongQualityRepository().resolvePlayback(song, CookieStore.level) }
        audio.getOrNull()?.let { entry = Entry(MusicCache.cacheKeyForSong(song), it, SystemClock.elapsedRealtime()) }
        // 没连上网的，缓存里有也能放
        return audio.getOrNull() != null || audio.isFailure && MusicCache.offlineKey(song, CookieStore.level) != null
    }

    /** 几分钟内取过的直接用，再久地址可能就过期了。 */
    fun of(song: Song): ResolvedAudio? = entry?.takeIf {
        it.key == MusicCache.cacheKeyForSong(song) && SystemClock.elapsedRealtime() - it.at < 5 * 60_000
    }?.audio

    /** 地址坏了，下次重新取。 */
    fun forget() { entry = null }
}
