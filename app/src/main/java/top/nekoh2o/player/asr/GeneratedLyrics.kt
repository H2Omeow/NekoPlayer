package top.nekoh2o.player.asr

import android.content.Context
import java.io.File
import java.security.MessageDigest
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.store.LyricFixStore
import top.nekoh2o.player.lyric.LyricParser
import top.nekoh2o.player.lyric.SubtitleCue

/** 本机生成的歌词和字幕，一首歌（或视频的一 P）一个 LRC 文件。只在这台设备上，删掉扩展也留着。 */
object GeneratedLyrics {
    internal fun file(context: Context, song: Song): File {
        val key = LyricFixStore.key(song)
        val name = MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).take(16).joinToString("") { "%02x".format(it) }
        return File(File(context.filesDir, "generated-lyrics"), "$name.lrc")
    }

    private fun text(context: Context, song: Song): String? =
        file(context, song).takeIf { it.isFile }?.let { runCatching { it.readText() }.getOrNull() }

    /** 没生成过就是空的。 */
    fun lines(context: Context, song: Song): List<LyricLine> = text(context, song)?.let { LyricParser.parse(it) }.orEmpty()

    internal fun cues(context: Context, song: Song): List<SubtitleCue> = text(context, song)?.let(AsrText::toCues).orEmpty()

    fun delete(context: Context, song: Song) { file(context, song).delete() }
}
