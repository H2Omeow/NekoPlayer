package top.nekoh2o.player.data.storage

import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import top.nekoh2o.player.diagnostics.AppLog

/** 一类东西：有哪些、怎么删。 */
interface StorageShelf {
    val kind: StorageKind
    suspend fun list(): List<StorageItem>

    /** 有删不掉的也把别的删完；删没删掉以重新数一遍为准。 */
    suspend fun remove(items: List<StorageItem>)

    /** 自己有地方记「保留」的，记下来并返回 true；[list] 里要把它带出来。 */
    fun keep(item: StorageItem, kept: Boolean): Boolean = false
}

data class StorageState(
    /** 从大到小；没有的就是还没数过。 */
    val items: Map<StorageKind, List<StorageItem>> = emptyMap(),
    /** 没数出来的。 */
    val failed: Set<StorageKind> = emptySet(),
    val rules: Map<StorageKind, StorageRule> = emptyMap(),
    val tidied: Map<StorageKind, TidyRecord> = emptyMap(),
    /** 记录读坏了，自动清理已经停下。 */
    val readable: Boolean = true
) {
    fun size(kind: StorageKind): Long = storageSize(items[kind].orEmpty())
    fun rule(kind: StorageKind): StorageRule = rules[kind] ?: StorageRule()
    val total: Long get() = items.values.sumOf(::storageSize)
}

/** 存储管理：每类占了多少、手动删、按规则自动清理。 */
class StorageKeeper(
    val book: StorageBook,
    shelves: List<StorageShelf>,
    private val scope: CoroutineScope,
    private val now: () -> Long = System::currentTimeMillis
) {
    private val shelves = shelves.associateBy { it.kind }

    /** 一件一件来：正在删的时候不能又去数，两次清理也不能删同一批。 */
    private val turn = Mutex()
    private val waiting: MutableSet<Pair<StorageKind, Boolean>> = Collections.newSetFromMap(ConcurrentHashMap())
    private val _state = MutableStateFlow(StorageState().withBook())
    val state: StateFlow<StorageState> = _state.asStateFlow()
    val kinds: List<StorageKind> = StorageKind.entries.filter { it in this.shelves }

    private fun StorageState.withBook() = copy(
        rules = StorageKind.entries.filter { it.cleanable }.associateWith(book::rule),
        tidied = StorageKind.entries.mapNotNull { kind -> book.tidied(kind)?.let { kind to it } }.toMap(),
        readable = book.readable
    )

    /** 要改动东西的活：页面中途关掉也做完，不跟着页面一起取消。 */
    private suspend fun <T> finish(work: suspend () -> T): T = scope.async { turn.withLock { work() } }.await()

    suspend fun refresh(only: Collection<StorageKind> = kinds) = turn.withLock { only.forEach { count(it) } }

    private suspend fun count(kind: StorageKind) {
        val shelf = shelves[kind] ?: return
        val found = try {
            withContext(Dispatchers.IO) { shelf.list() }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.error("storage", "没能统计 $kind", e)
            _state.update { it.copy(failed = it.failed + kind) }
            return
        }
        if (kind.cleanable) book.prune(kind, found.mapTo(HashSet()) { it.id })
        val items = found.map { item ->
            val mark = book.mark(kind, item.id)
            item.copy(kept = item.kept || mark.kept, uses = mark.uses, used = maxOf(item.used, mark.used))
        }.sortedByDescending { it.size }
        _state.update { it.copy(items = it.items + (kind to items), failed = it.failed - kind) }
    }

    /** 用户手动删；正在用的会跳过。返回没删掉的有几项。 */
    suspend fun remove(kind: StorageKind, ids: Set<String>): Int = finish {
        val chosen = _state.value.items[kind].orEmpty().filter { it.id in ids && !it.inUse }
        if (chosen.isEmpty()) return@finish 0
        val left = clear(kind, chosen)
        book.forget(kind, chosen.mapTo(HashSet()) { it.id } - left)
        left.size
    }

    /** 删完重新数一遍，返回还在的那些。 */
    private suspend fun clear(kind: StorageKind, chosen: List<StorageItem>): Set<String> {
        try {
            withContext(Dispatchers.IO) { shelves.getValue(kind).remove(chosen) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.error("storage", "$kind 有删不掉的", e)
        }
        count(kind)
        val now = _state.value.items[kind].orEmpty().mapTo(HashSet()) { it.id }
        return chosen.mapNotNullTo(HashSet()) { item -> item.id.takeIf { it in now } }
    }

    fun keep(item: StorageItem, kept: Boolean) {
        if (!book.readable) return
        if (shelves[item.kind]?.keep(item, kept) != true) book.keep(item.kind, item.id, kept)
        _state.update { state ->
            val items = state.items[item.kind].orEmpty().map { if (it.id == item.id) it.copy(kept = kept) else it }
            state.copy(items = state.items + (item.kind to items))
        }
    }

    /** 改完规则马上按新的清一次。 */
    suspend fun setRule(kind: StorageKind, rule: StorageRule) {
        book.setRule(kind, rule)
        _state.update { it.withBook() }
        tidy(listOf(kind))
    }

    /** 按规则自动清理。 */
    suspend fun tidy(only: Collection<StorageKind> = kinds): Unit = finish {
        for (kind in only) {
            if (!kind.cleanable || kind !in shelves || !book.readable || !book.rule(kind).active) continue
            count(kind)
            if (kind in _state.value.failed) continue
            val plan = cleanupPlan(_state.value.items[kind].orEmpty(), book.rule(kind), now())
            if (plan.isEmpty()) continue
            val left = clear(kind, plan)
            val removed = plan.filter { it.id !in left }
            if (removed.isEmpty()) continue
            book.recordTidy(kind, removed.size, storageSize(removed))
            _state.update { it.withBook() }
            AppLog.info("storage", "自动清理 $kind：${removed.size} 项，${storageSize(removed)} 字节")
        }
    }

    fun touch(kind: StorageKind, id: String) = book.touch(kind, id)

    /** 有页面开着才重新数。 */
    fun changed(kind: StorageKind) {
        if (_state.subscriptionCount.value > 0) later(kind, tidies = false)
    }

    /** 多了东西：看看要不要清。 */
    fun added(kind: StorageKind) {
        if (book.rule(kind).active) later(kind, tidies = true) else changed(kind)
    }

    /** 边听边存时一秒能来好几次，攒一会儿再做。 */
    private fun later(kind: StorageKind, tidies: Boolean) {
        if (!waiting.add(kind to tidies)) return
        scope.launch {
            delay(SETTLE_MS)
            waiting.remove(kind to tidies)
            if (tidies) tidy(listOf(kind)) else refresh(listOf(kind))
        }
    }

    suspend fun restart() {
        book.reset()
        _state.update { it.withBook() }
        refresh()
    }

    /** 刚启动时忙着别的，等一会儿再清；之后每隔几小时一次。 */
    fun schedule() = scope.launch {
        delay(FIRST_MS)
        while (true) {
            tidy()
            delay(EVERY_MS)
        }
    }

    companion object {
        const val SETTLE_MS = 2_000L
        const val FIRST_MS = 20_000L
        const val EVERY_MS = 6 * 3600_000L
    }
}
