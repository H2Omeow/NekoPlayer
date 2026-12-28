package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.delay
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.lyric.SubtitleCue

/**
 * 视频的一份字幕；内容等到要用时才下载。
 *
 * 电脑端的 `bili_subtitles.dart` 是同一套规则，改动时两边一起改。
 */
data class BiliSubtitle(
    /** 语言代码，自动生成的带 `ai-` 前缀，如 `zh-Hans`、`ai-zh`。 */
    val language: String,
    /** B 站给的名字，如「中文（自动生成）」。 */
    val name: String,
    val url: String,
    /** 从另一种语言机器翻译来的。 */
    val translated: Boolean = false,
    /** 不是 B 站的，内容已经在手上，不用下载。 */
    val cues: List<SubtitleCue>? = null
) {
    /** 语言本身，不管是谁写的；繁体和简体分开。 */
    val family: String
        get() {
            val code = language.lowercase().removePrefix("ai-")
            return if (Regex("zh-(hant|tw|hk)") in code) "zh-hant" else code.substringBefore('-')
        }

    /** 越小越好：人工的在前，其次是自动生成的，机器翻译的最后；一样时中文在前。 */
    internal val rank: Int
        get() = (if (translated) 4 else 0) + (if (language.startsWith("ai-")) 2 else 0) + (if ("zh" in language) 0 else 1)
}

/** 这个视频有哪些字幕，好的在前。没有字幕时是空的，取不到时抛出原因。 */
suspend fun BiliClient.subtitles(bvid: String, aid: Long, cid: Long): List<BiliSubtitle> {
    suspend fun ask(url: String): List<BiliSubtitle> = data(url).list("subtitle", "subtitles").mapNotNull { row ->
        BiliSubtitle(
            language = row.text("lan"),
            name = row.text("lan_doc").ifEmpty { row.text("lan") },
            url = subtitleUrl(row.text("subtitle_url")) ?: return@mapNotNull null,
            translated = row.text("ai_type") == "1"
        )
    }.sortedBy { it.rank }

    suspend fun player(): List<BiliSubtitle> = ask(
        "https://api.bilibili.com/x/player/wbi/v2?" +
            signed(linkedMapOf("aid" to aid.toString(), "bvid" to bvid, "cid" to cid.toString()))
    )

    val login = BiliSession.isLogin()
    // 弹幕接口不登录也给字幕
    val found = attempt { twice { ask("https://api.bilibili.com/x/v2/dm/view?type=1&oid=$cid&pid=$aid") } }
    if (!login) return found.getOrThrow()
    if (found.isFailure) return player()
    return found.getOrThrow().ifEmpty { attempt { player() }.getOrDefault(emptyList()) }
}

/** 下载一份字幕，按时间排好。 */
suspend fun BiliClient.subtitleCues(subtitle: BiliSubtitle): List<SubtitleCue> = subtitle.cues ?: twice {
    json.parseToJsonElement(getJson(subtitle.url, withLogin = false)).list("body").mapNotNull { cue ->
        val start = cue.text("from").toDoubleOrNull() ?: return@mapNotNull null
        val end = cue.text("to").toDoubleOrNull() ?: return@mapNotNull null
        SubtitleCue(start, maxOf(start, end), cue.text("content"))
    }.sortedBy { it.start }
}

/** 想看 [family] 这种语言时放哪一份；没有这种语言就用最好的那份。 */
fun pickSubtitle(tracks: List<BiliSubtitle>, family: String): BiliSubtitle? =
    tracks.firstOrNull { it.family == family } ?: tracks.firstOrNull()

/** [seconds] 时该显示的字；没有就是空的。[cues] 要按时间排好。 */
fun subtitleAt(cues: List<SubtitleCue>, seconds: Double): String {
    var low = 0
    var high = cues.size
    while (low < high) {
        val middle = (low + high) / 2
        if (cues[middle].start <= seconds) low = middle + 1 else high = middle
    }
    return cues.getOrNull(low - 1)?.takeIf { seconds < it.end }?.text?.trim().orEmpty()
}

/** 字幕文件只认 B 站自己的服务器，统一走 https。 */
internal fun subtitleUrl(raw: String): String? {
    val url = raw.let { if (it.startsWith("//")) "https:$it" else it }.toHttpUrlOrNull() ?: return null
    if (!url.host.endsWith(".hdslb.com") && !url.host.endsWith(".bilibili.com")) return null
    return url.newBuilder().scheme("https").build().toString()
}

/** 偶尔失败一次很常见，再试一次。 */
private suspend fun <T> twice(action: suspend () -> T): T = attempt(action).getOrElse {
    delay(500)
    action()
}
