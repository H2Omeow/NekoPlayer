package top.nekoh2o.player.data.store

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject

@Serializable
data class WatchEntry(
    val bvid: String,
    val aid: Long = 0,
    val cid: Long = 0,
    val title: String = "",
    val cover: String = "",
    val upName: String = "",
    val durationSec: Int = 0,
    val positionMs: Long = 0,
    val updatedAt: Long = 0
) {
    val progress: Float
        get() = if (durationSec <= 0) 0f else (positionMs / 1000f / durationSec).coerceIn(0f, 1f)
}

/** 继续观看 / 观看历史。本地保存，退出 App 不丢。 */
class VideoHistoryStore(context: Context) {

    private val prefs = context.applicationContext
        .getSharedPreferences("video_history", Context.MODE_PRIVATE)
    private val entries = ListSerializer(WatchEntry.serializer())

    fun list(): List<WatchEntry> {
        val raw = prefs.getString(KEY, null) ?: return emptyList()
        return runCatching {
            val saved = StoredJson.parseToJsonElement(raw).jsonArray.map { it.jsonObject.withFieldNames(OLD_FIELDS) }
            StoredJson.decodeFromJsonElement(entries, JsonArray(saved))
        }.getOrDefault(emptyList()).sortedByDescending { it.updatedAt }
    }

    fun resumeCandidates(limit: Int = 10): List<WatchEntry> =
        list().filter { it.progress > 0.02f && it.progress < 0.95f }.take(limit)

    fun entry(bvid: String): WatchEntry? = list().firstOrNull { it.bvid == bvid }

    fun upsert(entry: WatchEntry) {
        // 最新的放最前：记录满了以后砍掉的才是最旧的，而不是刚写进去的这条
        val updated = listOf(entry.copy(updatedAt = System.currentTimeMillis())) + list().filter { it.bvid != entry.bvid }
        save(updated.take(MAX))
    }

    fun remove(bvid: String) {
        save(list().filter { it.bvid != bvid })
    }

    private fun save(updated: List<WatchEntry>) {
        prefs.edit().putString(KEY, StoredJson.encodeToString(entries, updated)).apply()
    }

    fun clear() {
        prefs.edit().remove(KEY).apply()
    }

    private companion object {
        const val KEY = "entries"
        const val MAX = 100
        val OLD_FIELDS = listOf("bvid", "aid", "cid", "title", "cover", "upName", "durationSec", "positionMs", "updatedAt")
    }
}
