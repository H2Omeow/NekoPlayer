package top.nekoh2o.player.data.store

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LyricSource
import top.nekoh2o.player.lyric.LyricFormat

/** 本机记住的歌词调整：每首歌提前或延后多少，以及还没传到本站的修正。 */
class LyricFixStore(context: Context) {
    @Serializable
    private data class Saved(
        /** 正数是延后。 */
        val offsetMs: Long = 0,
        /** 调的是哪份歌词；歌词换了一份，原来的调整就不再适用。 */
        val base: String = "",
        val lyric: String = "",
        val translation: String = "",
        /** 用户选的歌词来源；空的就是没选过。 */
        val source: String = ""
    )

    private val prefs = context.applicationContext.getSharedPreferences("lyric_fixes", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }
    private val serializer = MapSerializer(String.serializer(), Saved.serializer())
    private val entries: LinkedHashMap<String, Saved> = prefs.getString(KEY, null)
        ?.let { runCatching { LinkedHashMap(json.decodeFromString(serializer, it)) }.getOrNull() } ?: LinkedHashMap()

    @Synchronized
    fun offset(song: Song, lines: List<LyricLine>): Long =
        entries[key(song)]?.takeIf { it.base == fingerprint(lines) }?.offsetMs ?: 0

    @Synchronized
    fun setOffset(song: Song, lines: List<LyricLine>, offsetMs: Long) =
        update(song) { it.copy(offsetMs = offsetMs, base = if (offsetMs == 0L) "" else fingerprint(lines)) }

    @Synchronized
    fun correction(song: Song): List<LyricLine>? = entries[key(song)]?.takeIf { it.lyric.isNotBlank() }
        ?.let { LyricFormat.decode(LyricFormat.Text(it.lyric, it.translation)) }?.takeIf { it.isNotEmpty() }

    /** 用户给这首歌选的歌词来源。 */
    @Synchronized
    fun source(song: Song): LyricSource? =
        entries[key(song)]?.source?.let { name -> LyricSource.entries.firstOrNull { it.name == name } }

    @Synchronized
    fun setSource(song: Song, source: LyricSource) = update(song) { it.copy(source = source.name) }

    /** 传 null 就是不要本机的修正了。保存修正时，原来的提前或延后已经算在里面，选过的来源也不再算数。 */
    @Synchronized
    fun setCorrection(song: Song, text: LyricFormat.Text?) =
        update(song) { Saved(lyric = text?.lyric.orEmpty(), translation = text?.translation.orEmpty()) }

    private fun update(song: Song, change: (Saved) -> Saved) {
        val key = key(song)
        val next = change(entries.remove(key) ?: Saved())
        if (next != Saved()) entries[key] = next
        // 只丢最早的时间微调；修正过的歌词是用户一句句改的，不自动删
        while (entries.size > MAX_ENTRIES) {
            entries.remove(entries.entries.firstOrNull { it.value.lyric.isBlank() }?.key ?: break)
        }
        prefs.edit().putString(KEY, json.encodeToString(serializer, entries)).apply()
    }

    companion object {
        private const val KEY = "entries"
        private const val MAX_ENTRIES = 1000

        internal fun key(song: Song) =
            "${song.source}:${song.providerMediaId.ifBlank { song.hash }.ifBlank { song.id.toString() }}"

        private fun fingerprint(lines: List<LyricLine>) =
            "${lines.size}:${lines.firstOrNull()?.time}:${lines.lastOrNull()?.time}"
    }
}
