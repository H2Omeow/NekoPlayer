package top.nekoh2o.player.lyric

import top.nekoh2o.player.data.model.LyricLine

private val NOTES = Regex("[♪♫♬♩\\s\\u3000]+")
private val SOUND = Regex("[\\[(（【]?(音乐|纯音乐|前奏|间奏|伴奏|掌声|笑声|music|applause|laughter)[])）】]?", RegexOption.IGNORE_CASE)

/**
 * 把字幕变成歌词：去掉音符记号和「音乐」「掌声」这类说明。
 * 双语字幕的两种语言分成原文和翻译，只是换行的接成一句。
 * 桌面端的 `subtitle_lyrics.dart` 是同一套规则，改动时两边一起改。
 */
internal fun subtitleLyrics(cues: List<SubtitleCue>): List<LyricLine> = cues.sortedBy { it.start }.mapNotNull { cue ->
    val parts = cue.text.lines().map { it.replace(NOTES, " ").trim() }.filter { it.isNotEmpty() && !SOUND.matches(it) }
    val first = parts.firstOrNull() ?: return@mapNotNull null
    val (same, other) = parts.partition { script(it) == script(first) }
    LyricLine(cue.start, same.joinToString(" "), translation = other.joinToString(" ").ifEmpty { null })
}

private fun script(text: String): Int = when {
    text.any { it in '\u3040'..'\u30ff' } -> 1
    text.any { it in '\uac00'..'\ud7a3' } -> 2
    text.any { it in '\u4e00'..'\u9fff' } -> 3
    else -> 4
}
