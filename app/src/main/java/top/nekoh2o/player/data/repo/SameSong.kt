package top.nekoh2o.player.data.repo

/** 两个平台上的是不是同一首歌、同一个版本。桌面端 `domain/same_song.dart` 是一样的规则。 */
object SameSong {
    private val brackets = Regex("""[(（][^()（）]*[)）]|[\[【][^\[\]【】]*[\]】]""")
    private val versions = listOf(
        "live", "现场", "remix", "dj", "伴奏", "instrumental", "cover", "翻唱", "翻自", "demo", "旧版", "加速", "降调", "慢速", "纯音乐", "钢琴", "acoustic"
    )

    fun matches(title: String, artist: String, otherTitle: String, otherArtist: String): Boolean {
        val name = plain(title.replace(brackets, ""))
        if (name.isEmpty() || name != plain(otherTitle.replace(brackets, ""))) return false
        if (version(title) != version(otherTitle)) return false
        val left = plain(artist)
        val right = plain(otherArtist)
        return left.isNotEmpty() && right.isNotEmpty() && (left in right || right in left)
    }

    private fun plain(text: String) = text.lowercase().filter { it.isLetterOrDigit() }

    /** 括号里写的是哪个版本；时间对不上的版本不能共用歌词。 */
    private fun version(title: String): Set<String> {
        val notes = brackets.findAll(title).joinToString(" ") { it.value.lowercase() }
        return versions.filterTo(HashSet()) { it in notes }
    }
}
