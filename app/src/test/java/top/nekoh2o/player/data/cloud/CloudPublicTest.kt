package top.nekoh2o.player.data.cloud

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudPublicTest {
    private val scope = CoroutineScope(Job() + Dispatchers.Unconfined)

    @After fun tearDown() = scope.cancel()

    private fun json(text: String) = Json.parseToJsonElement(text).jsonObject
    private fun file(id: String, downloads: Int = 0) =
        PublicFile(id, "$id.zip", 1, "custom", "小明", "tool-other", "其他", "工具", downloads, 0)

    @Test fun readsWhatTheServerSends() {
        val page = PublicPage(json("""{"items":[{"id":"p_1","name":"包.zip","size":1048576,"category":"custom","owner":"小明",
            "tag":{"id":"tool-system","name":"系统优化","group":"工具"},"downloads":12,"publishedAt":5,"mine":false,"saved":true}],"next":"5.p_1"}"""))
        val item = page.items.single()
        assertEquals(listOf("p_1", "包.zip", "小明", "工具 / 系统优化"), listOf(item.id, item.name, item.owner, item.tagLabel))
        assertTrue(item.saved && !item.mine)
        assertEquals("5.p_1", page.next)
        // 大类没有小类时，只写一个名字
        assertEquals("其他", item.copy(tag = "其他", group = "").tagLabel)

        val mine = MyPublic(json("""{"items":[{"id":"p_1","fileId":"f_1","name":"包.zip","down":true,"reason":"侵权","saves":3,"tag":{"id":"other"}}],
            "banned":false,"limit":20,"left":18,"reward":{"downloads":50,"kind":"week"},"tags":[{"id":"game","name":"游戏","children":[{"id":"game-other","name":"其他"}]},{"id":"other","name":"其他","children":[]}]}"""))
        assertEquals(listOf("f_1", true, "侵权", 3), mine.items.single().let { listOf(it.fileId, it.down, it.reason, it.saves) })
        assertEquals(listOf(18, 50, "week"), listOf(mine.left, mine.rewardDownloads, mine.rewardKind))
        assertEquals(listOf(1, 0), mine.tags.map { it.children.size })
        // 没有奖励活动时 reward 是 null
        assertEquals(0, MyPublic(json("""{"items":[],"reward":null,"left":-1,"tags":[]}""")).rewardDownloads)
    }

    @Test fun cloudFilesKnowWhetherTheyArePublicOrSaved() {
        val file = CloudFile(json("""{"id":"f","name":"a.zip","size":1,"category":"custom","created_at":1,"public_id":"p_1","source_via":""}"""))
        assertEquals(listOf("p_1", ""), listOf(file.publicId, file.savedFrom))
        // 老服务器没有这两项
        val old = CloudFile(json("""{"id":"f","name":"a.zip","size":1,"category":"custom","created_at":1}"""))
        assertEquals(listOf("", ""), listOf(old.publicId, old.savedFrom))
    }

    @Test fun loadsPageAfterPageWithoutRepeating() {
        val asked = mutableListOf<String>()
        val browser = PublicBrowser(scope) { _, after ->
            asked += after
            when (after) {
                "" -> PublicPage(listOf(file("a"), file("b")), "2")
                // 翻页时 b 的下载量涨了，又排到这一页
                else -> PublicPage(listOf(file("b"), file("c")), "")
            }
        }
        browser.refresh()
        assertTrue(browser.hasMore)
        browser.more()
        assertEquals(listOf("a", "b", "c"), browser.items.map { it.id })
        browser.more()
        assertEquals(listOf("", "2"), asked)
        browser.change("b") { it.copy(saved = true) }
        browser.change("a") { null }
        assertEquals(listOf("b" to true, "c" to false), browser.items.map { it.id to it.saved })
    }

    @Test fun lateResultsOfAnOldFilterAreDropped() {
        val slow = CompletableDeferred<PublicPage>()
        val browser = PublicBrowser(scope) { query, _ ->
            if (query.tag.isEmpty()) slow.await() else PublicPage(listOf(file("tool")), "")
        }
        browser.refresh()
        assertTrue(browser.loading)
        browser.change(PublicQuery(tag = "tool"))
        slow.complete(PublicPage(listOf(file("old")), "x"))
        assertEquals(listOf("tool"), browser.items.map { it.id })
        assertFalse(browser.loading || browser.hasMore)
    }

    @Test fun aFailedFirstPageShowsWhyAndCanBeRetried() {
        var broken = true
        val browser = PublicBrowser(scope) { _, after ->
            if (broken) throw CloudApi.CloudException(500, "服务器开小差了")
            if (after.isEmpty()) PublicPage(listOf(file("a")), "1") else throw java.io.IOException()
        }
        browser.refresh()
        assertEquals("服务器开小差了", browser.error)
        assertFalse(browser.loaded)
        broken = false
        browser.refresh()
        assertNull(browser.error)
        // 翻页失败时前面的还在，能接着试
        browser.more()
        assertEquals(1, browser.items.size)
        assertTrue(browser.error != null && browser.hasMore)
    }
}
