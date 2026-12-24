package top.nekoh2o.player.data.repo

import top.nekoh2o.player.i18n.NekoI18n.tr

/** 内置音源的平台名和歌名比对。 */
object AnimemusicRepository {
    val platforms = listOf(
        "kg" to tr("酷狗"), "kw" to tr("酷我"), "wy" to tr("网易"), "tx" to "QQ", "mg" to tr("咪咕"), "bilibili" to tr("B站"), "qishui" to tr("汽水")
    )
    internal fun titleScore(title: String, candidate: String): Double {
        fun normalize(value: String) = value.lowercase().replace(Regex("""[\s\-_·、，,。.！!？?（）()\[\]【】"'’“”：:;；~—]+"""), "")
        val original = normalize(title); val other = normalize(candidate)
        if (original.isBlank() || other.isBlank()) return 0.0
        if (original == other) return 1.0
        if (original.contains(other) || other.contains(original)) return 0.85
        return original.count { it in other }.toDouble() / original.length * 0.7
    }
    fun label(platform: String): String = platforms.firstOrNull { it.first == platform }?.second ?: platform
}
