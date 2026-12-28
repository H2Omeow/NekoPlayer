package top.nekoh2o.player.playback

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.SongLyricLoader
import top.nekoh2o.player.data.repo.delayedBy

/** 正在放的歌的歌词，给界面以外的地方用。软件被划掉后音乐还在放，没有界面送歌词过来，就自己去找。 */
internal class LyricFollower(context: Context, private val scope: CoroutineScope) {
    private val loader by lazy { SongLyricLoader(context.applicationContext) }
    private var song: Song? = null
    private var lines = emptyList<LyricLine>()
    private var loading: Job? = null

    /** 还没找到时是空的，过一会儿再来问。 */
    fun linesOf(current: Song): List<LyricLine> {
        // 界面上的歌词换过来源、挪过时间，以它为准
        FloatingLyricState.feeder?.let { feed ->
            song = null
            return feed()
        }
        if (current != song) {
            song = current
            lines = emptyList()
            loading?.cancel()
            loading = scope.launch {
                loader.load(current) { lines = it.lines.delayedBy(loader.fixes.offset(current, it.lines)) }
            }
        }
        return lines
    }
}
