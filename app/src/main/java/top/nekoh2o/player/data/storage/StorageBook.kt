package top.nekoh2o.player.data.storage

import android.content.SharedPreferences
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** 一项东西用过几次、上次什么时候用、要不要保留。 */
@Serializable
data class StorageMark(val kept: Boolean = false, val uses: Int = 0, val used: Long = 0)

/** 已经存到用户文件夹里的视频和云端文件。下载队列不长期记它们，这里记下来才找得到。 */
@Serializable
data class SavedFile(val uri: String, val name: String, val at: Long)

/** 上次自动清理删掉了多少。 */
@Serializable
data class TidyRecord(val at: Long, val count: Int, val bytes: Long)

@Serializable
private data class BookPage(
    val version: Int = 1,
    val rules: Map<StorageKind, StorageRule> = emptyMap(),
    val marks: Map<StorageKind, Map<String, StorageMark>> = emptyMap(),
    val saved: List<SavedFile> = emptyList(),
    val tidied: Map<StorageKind, TidyRecord> = emptyMap()
)

/** 存储管理要记住的：每类的规则、每项的标记、存到别处的文件。 */
class StorageBook(private val prefs: SharedPreferences, private val now: () -> Long = System::currentTimeMillis) {
    private val json = Json { ignoreUnknownKeys = true }
    private var page = BookPage()

    /** 记录读坏了：不覆盖原来的，也不自动删任何东西。 */
    @Volatile
    var readable = true
        private set

    init {
        try {
            prefs.getString(KEY, null)?.let { raw ->
                page = json.decodeFromString<BookPage>(raw)
                require(page.version == 1 && page.rules.values.all { it.limit >= 0 && it.idleDays >= 0 })
            }
        } catch (_: Exception) {
            page = BookPage()
            readable = false
        }
    }

    val saved: List<SavedFile> @Synchronized get() = page.saved

    @Synchronized
    fun rule(kind: StorageKind): StorageRule = page.rules[kind] ?: DefaultStorageRules[kind] ?: StorageRule()

    @Synchronized
    fun mark(kind: StorageKind, id: String): StorageMark = page.marks[kind]?.get(id) ?: StorageMark()

    @Synchronized
    fun tidied(kind: StorageKind): TidyRecord? = page.tidied[kind]

    fun setRule(kind: StorageKind, rule: StorageRule) = change { it.copy(rules = it.rules + (kind to rule)) }

    fun keep(kind: StorageKind, id: String, kept: Boolean) = mark(kind, id) { it.copy(kept = kept) }

    /** 隔半小时再用才算又一次：暂停、拖进度、重复取地址都不该多算。 */
    fun touch(kind: StorageKind, id: String) = mark(kind, id) {
        val time = now()
        it.copy(uses = if (time - it.used < SESSION_MS) it.uses else it.uses + 1, used = time)
    }

    private fun mark(kind: StorageKind, id: String, block: (StorageMark) -> StorageMark) = change { page ->
        val marks = page.marks[kind].orEmpty()
        val next = block(marks[id] ?: StorageMark())
        page.copy(marks = page.marks + (kind to if (next == StorageMark()) marks - id else marks + (id to next)))
    }

    /** 只留下还在的那些，不然记录会越积越多。标了保留的不清：文件可能只是在没插上的存储卡里。 */
    fun prune(kind: StorageKind, ids: Set<String>) = keepMarks(kind) { id, mark -> mark.kept || id in ids }

    /** 用户自己删掉的，连「保留」一起忘掉。 */
    fun forget(kind: StorageKind, ids: Set<String>) = keepMarks(kind) { id, _ -> id !in ids }

    private fun keepMarks(kind: StorageKind, stays: (String, StorageMark) -> Boolean) = change { page ->
        val marks = page.marks[kind] ?: return@change page
        page.copy(marks = page.marks + (kind to marks.filter { (id, mark) -> stays(id, mark) }))
    }

    /** 记录读坏以后由用户决定重新开始；规则和标记都回到最初。 */
    @Synchronized
    fun reset() {
        readable = true
        page = BookPage()
        prefs.edit().remove(KEY).apply()
    }

    fun recordTidy(kind: StorageKind, count: Int, bytes: Long) =
        change { it.copy(tidied = it.tidied + (kind to TidyRecord(now(), count, bytes))) }

    fun addSaved(uri: String, name: String) = change { page ->
        if (page.saved.any { it.uri == uri }) page else page.copy(saved = page.saved + SavedFile(uri, name, now()))
    }

    fun removeSaved(uris: Set<String>) = change { page -> page.copy(saved = page.saved.filter { it.uri !in uris }) }

    @Synchronized
    private fun change(block: (BookPage) -> BookPage) {
        if (!readable) return
        val next = block(page)
        if (next == page) return
        page = next
        prefs.edit().putString(KEY, json.encodeToString(next)).apply()
    }

    companion object {
        const val KEY = "book"
        private const val SESSION_MS = 30 * 60_000L
    }
}
