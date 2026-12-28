package top.nekoh2o.player.data.storage

import android.app.Application
import android.content.Context
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class StorageTest {
    private val day = 24 * 3600_000L
    private val minute = 60_000L
    private var now = 1_800_000_000_000L
    private val prefs = RuntimeEnvironment.getApplication().getSharedPreferences("storage-test", Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @After fun tearDown() = scope.cancel()

    private fun item(
        id: String, size: Long, age: Long = 10, uses: Int = 0, kept: Boolean = false, inUse: Boolean = false, kind: StorageKind = StorageKind.MUSIC
    ) = StorageItem(kind, id, id, size, used = now - age * day, uses = uses, kept = kept, inUse = inUse)

    private fun plan(items: List<StorageItem>, rule: StorageRule) = cleanupPlan(items, rule, now).map { it.id }

    // ==================== 先删哪些 ====================

    @Test fun nothingGoesWhileUnderTheLimit() {
        assertEquals(emptyList<String>(), plan(listOf(item("a", 60), item("b", 40)), StorageRule(limit = 100)))
        assertEquals(emptyList<String>(), plan(listOf(item("a", 6000)), StorageRule()))
    }

    @Test fun largestFirstOrLeastUsedFirst() {
        val items = listOf(item("big", 50, uses = 9), item("rare", 30, uses = 1), item("small", 20, uses = 5))
        assertEquals(listOf("big"), plan(items, StorageRule(60, StorageOrder.LARGEST)))
        assertEquals(listOf("rare", "small"), plan(items, StorageRule(60, StorageOrder.LEAST_USED)))
    }

    @Test fun equallyUsedOnesGoOldestFirst() {
        val items = listOf(item("newer", 10, age = 3, uses = 2), item("older", 10, age = 9, uses = 2))
        assertEquals(listOf("older"), plan(items, StorageRule(10)))
    }

    @Test fun keptAndBusyOnesStayButStillCount() {
        val items = listOf(item("kept", 80, kept = true), item("busy", 50, inUse = true), item("free", 10))
        assertEquals(listOf("free"), plan(items, StorageRule(100, StorageOrder.LARGEST, 1)))
    }

    @Test fun usedTodayGoesLastWhateverTheOrder() {
        val items = listOf(item("today", 90, age = 0, uses = 1), item("old", 20, uses = 30))
        for (order in StorageOrder.entries) assertEquals(listOf("old"), plan(items, StorageRule(90, order)))
    }

    @Test fun freshDownloadsAreNeverTouched() {
        val items = listOf(item("fresh", 500, age = 0, kind = StorageKind.DOWNLOAD), item("old", 20, kind = StorageKind.DOWNLOAD))
        assertEquals(listOf("old"), plan(items, StorageRule(100, StorageOrder.LARGEST)))
    }

    @Test fun longUnusedOnesGoEvenWithoutALimit() {
        val items = listOf(item("old", 10, age = 40), item("recent", 10, age = 20), StorageItem(StorageKind.MUSIC, "unknown", "", 10))
        assertEquals(listOf("old"), plan(items, StorageRule(idleDays = 30)))
        // 先删久没用的，够了就不再按上限删
        assertEquals(listOf("old"), plan(items, StorageRule(limit = 20, idleDays = 30)))
    }

    @Test fun theOnlyCopyIsNeitherCountedNorDeleted() {
        val items = listOf(item("mine", 500, age = 400).copy(onlyCopy = true), item("a", 60), item("b", 30))
        assertEquals(emptyList<String>(), plan(items, StorageRule(limit = 90, idleDays = 30)))
        assertEquals(listOf("a"), plan(items, StorageRule(80, StorageOrder.LARGEST)))
    }

    // ==================== 记录 ====================

    private fun book() = StorageBook(prefs) { now }

    @Test fun rulesMarksAndSavedFilesSurviveARestart() {
        val rule = StorageRule(5, StorageOrder.LARGEST, 30)
        book().apply {
            assertEquals(2048 * STORAGE_MEGABYTE, rule(StorageKind.MUSIC).limit)
            assertFalse(rule(StorageKind.DOWNLOAD).active)
            setRule(StorageKind.DOWNLOAD, rule)
            keep(StorageKind.MUSIC, "a", true)
            touch(StorageKind.MUSIC, "a")
            addSaved("content://v", "v.mp4")
            addSaved("content://v", "v.mp4")
            recordTidy(StorageKind.MUSIC, 2, 99)
        }
        book().apply {
            assertEquals(rule, rule(StorageKind.DOWNLOAD))
            assertEquals(StorageMark(true, 1, now), mark(StorageKind.MUSIC, "a"))
            assertEquals(listOf(SavedFile("content://v", "v.mp4", now)), saved)
            assertEquals(TidyRecord(now, 2, 99), tidied(StorageKind.MUSIC))
        }
    }

    @Test fun usingSomethingAgainWithinHalfAnHourCountsOnce() {
        val book = book()
        book.touch(StorageKind.MUSIC, "a")
        now += 20 * minute
        book.touch(StorageKind.MUSIC, "a")
        assertEquals(StorageMark(uses = 1, used = now), book.mark(StorageKind.MUSIC, "a"))
        now += 40 * minute
        book.touch(StorageKind.MUSIC, "a")
        assertEquals(2, book.mark(StorageKind.MUSIC, "a").uses)
    }

    @Test fun marksOfMissingItemsAreDroppedUnlessKept() {
        val book = book()
        listOf("a", "b", "c").forEach { book.touch(StorageKind.DOWNLOAD, it) }
        book.keep(StorageKind.DOWNLOAD, "b", true)
        book.prune(StorageKind.DOWNLOAD, setOf("a"))
        assertEquals(listOf(1, 1, 0), listOf("a", "b", "c").map { book.mark(StorageKind.DOWNLOAD, it).uses })
        book.forget(StorageKind.DOWNLOAD, setOf("b"))
        assertFalse(book.mark(StorageKind.DOWNLOAD, "b").kept)
    }

    @Test fun aBrokenRecordStopsEverythingUntilStartedOver() = runBlocking {
        prefs.edit().putString(StorageBook.KEY, "{坏的").commit()
        val book = book()
        assertFalse(book.readable)
        val shelf = MemoryShelf(StorageKind.WALLPAPER, listOf(item("a", 900 * STORAGE_MEGABYTE, kind = StorageKind.WALLPAPER)))
        val keeper = StorageKeeper(book, listOf(shelf), scope) { now }
        keeper.tidy()
        keeper.keep(shelf.items.single(), true)
        assertEquals("{坏的", prefs.getString(StorageBook.KEY, null))
        assertEquals(emptyList<String>(), shelf.removed)
        keeper.restart()
        assertTrue(keeper.state.value.readable)
        assertNull(prefs.getString(StorageBook.KEY, null))
        keeper.tidy()
        assertEquals(listOf("a"), shelf.removed)
    }

    // ==================== 清理 ====================

    @Test fun aNewRuleCleansRightAwayAndTheRecordSaysHowMuch() = runBlocking {
        val shelf = MemoryShelf(StorageKind.MUSIC, listOf(item("a", 30), item("b", 50), item("c", 20)))
        val keeper = StorageKeeper(book(), listOf(shelf), scope) { now }
        keeper.refresh()
        keeper.keep(keeper.state.value.items.getValue(StorageKind.MUSIC).first { it.id == "b" }, true)
        keeper.setRule(StorageKind.MUSIC, StorageRule(60, StorageOrder.LARGEST))
        assertEquals(listOf("a", "c"), shelf.removed)
        assertEquals(TidyRecord(now, 2, 50), keeper.state.value.tidied[StorageKind.MUSIC])
        assertEquals(50L, keeper.state.value.total)
    }

    @Test fun aShelfThatRemembersKeptItselfIsTheOnlyRecord() = runBlocking {
        val shelf = MemoryShelf(StorageKind.WALLPAPER, listOf(item("a", 30, kind = StorageKind.WALLPAPER), item("b", 50, kind = StorageKind.WALLPAPER)))
        val marks = mutableMapOf("b" to true)
        shelf.marks = marks
        val book = book()
        val keeper = StorageKeeper(book, listOf(shelf), scope) { now }
        keeper.refresh()
        val (b, a) = keeper.state.value.items.getValue(StorageKind.WALLPAPER)
        assertTrue(b.kept)
        keeper.keep(b, false)
        keeper.keep(a, true)
        assertEquals(mapOf("b" to false, "a" to true), marks.toMap())
        assertFalse(book.mark(StorageKind.WALLPAPER, "a").kept)
        keeper.setRule(StorageKind.WALLPAPER, StorageRule(40))
        assertEquals(listOf("b"), shelf.removed)
    }

    @Test fun removingByHandSkipsBusyOnesAndReportsWhatStayed() = runBlocking {
        val shelf = MemoryShelf(StorageKind.MUSIC, listOf(item("busy", 5, inUse = true), item("stuck", 5), item("kept", 5)))
        shelf.stuck = setOf("stuck")
        val book = book().apply { keep(StorageKind.MUSIC, "kept", true) }
        val keeper = StorageKeeper(book, listOf(shelf), scope) { now }
        keeper.refresh()
        assertEquals(1, keeper.remove(StorageKind.MUSIC, setOf("busy", "stuck", "kept")))
        assertEquals(listOf("kept"), shelf.removed)
        assertFalse(book.mark(StorageKind.MUSIC, "kept").kept)
    }

    @Test fun closingThePageHalfwayStillFinishesTheDeletion() {
        val shelf = MemoryShelf(StorageKind.MUSIC, listOf(item("a", 5), item("b", 5)))
        val started = CompletableDeferred<Unit>()
        val goOn = CompletableDeferred<Unit>()
        shelf.beforeRemove = { started.complete(Unit); goOn.await() }
        val book = book().apply { keep(StorageKind.MUSIC, "a", true) }
        val keeper = StorageKeeper(book, listOf(shelf), scope) { now }
        runBlocking {
            keeper.refresh()
            val page = launch(Dispatchers.Default) { keeper.remove(StorageKind.MUSIC, setOf("a")) }
            started.await()
            page.cancelAndJoin()
            goOn.complete(Unit)
            // 排在它后面，轮到时它一定做完了
            keeper.refresh()
        }
        assertEquals(listOf("a"), shelf.removed)
        assertFalse(book.mark(StorageKind.MUSIC, "a").kept)
    }

    @Test fun oneKindFailingDoesNotStopTheOthersAndNothingOfItIsDeleted() = runBlocking {
        val broken = MemoryShelf(StorageKind.MUSIC, listOf(item("a", 5))).apply { broken = true }
        val fine = MemoryShelf(StorageKind.WALLPAPER, listOf(item("w", 7, kind = StorageKind.WALLPAPER)))
        val keeper = StorageKeeper(book().apply { setRule(StorageKind.MUSIC, StorageRule(1)) }, listOf(broken, fine), scope) { now }
        keeper.refresh()
        keeper.tidy()
        assertEquals(setOf(StorageKind.MUSIC), keeper.state.value.failed)
        assertEquals(7L, keeper.state.value.size(StorageKind.WALLPAPER))
        assertEquals(emptyList<String>(), broken.removed)
    }

    @Test fun somethingNewIsCheckedOnceAfterThingsSettle() {
        val shelf = MemoryShelf(StorageKind.MUSIC, listOf(item("a", 30), item("b", 50)))
        val keeper = StorageKeeper(book().apply { setRule(StorageKind.MUSIC, StorageRule(60)) }, listOf(shelf), scope) { now }
        repeat(20) { keeper.added(StorageKind.MUSIC) }
        val end = System.currentTimeMillis() + 10_000
        while (shelf.removed.isEmpty() && System.currentTimeMillis() < end) Thread.sleep(20)
        assertEquals(1, shelf.removed.size)
    }
}
