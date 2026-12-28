package top.nekoh2o.player.ui.screens.cloud

import android.app.Application
import android.os.Looper
import android.view.Choreographer
import android.view.View
import android.view.WindowManager
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MonotonicFrameClock
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.node.RootForTest
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getAllSemanticsNodes
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.AnnotatedString
import java.net.URLDecoder
import java.time.Duration
import kotlin.coroutines.ContinuationInterceptor
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowChoreographer
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudFile
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.ui.social.SocialViewModelTest.BareActivity

/** 整个云存储页接上本机的假服务器，从头点到尾。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class, qualifiers = "w411dp-h2400dp-port-mdpi")
class CloudPublicScreenTest {
    init {
        // 不按帧走的话，转圈的动画会让测试一直等不到空闲
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        renewFrames()
    }

    /** Compose 的调度器全局只有一份，记着第一个用例的时钟；每个用例的时钟都是新的，不换掉画面就不再刷新。 */
    private fun renewFrames() {
        val dispatcher = AndroidUiDispatcher.Main[ContinuationInterceptor]!!
        fun set(target: Any, name: String, value: Any) =
            target.javaClass.getDeclaredField(name).apply { isAccessible = true }.set(target, value)
        for (target in listOf(dispatcher, AndroidUiDispatcher.Main[MonotonicFrameClock]!!)) set(target, "choreographer", Choreographer.getInstance())
        set(dispatcher, "scheduledTrampolineDispatch", false)
        set(dispatcher, "scheduledFrameDispatch", false)
    }

    private val controller: ActivityController<BareActivity> = Robolectric.buildActivity(BareActivity::class.java).setup()
    private val server = MockWebServer()
    private val live = CloudApi.base
    private val calls = mutableListOf<String>()
    private var published = false
    private var saved = false
    private var needSkland = false
    private var left = 5
    /** 新服务器才有。 */
    private var newTag = ""

    private fun signIn(token: String) = CookieStore::class.java.getDeclaredField("appToken").apply { isAccessible = true }.set(CookieStore, token)

    private fun item(id: String, name: String, mine: Boolean, saved: Boolean = false) =
        """{"id":"$id","fileId":"f1","name":"$name","size":2097152,"category":"custom","owner":"${if (mine) "我" else "小明"}","tag":{"id":"tool-system","name":"系统优化","group":"工具"},"downloads":7,"publishedAt":1798000000000,"mine":$mine,"saved":$saved,"saves":2,"down":false,"reason":""}"""

    private val tags = """[{"id":"game","name":"游戏","children":[{"id":"game-other","name":"其他"}]},{"id":"tool","name":"工具","children":[{"id":"tool-system","name":"系统优化"},{"id":"tool-browser","name":"网页浏览"}]},{"id":"other","name":"其他","children":[]}]"""

    private fun answer(request: RecordedRequest): String {
        val url = request.requestUrl!!
        val path = url.encodedPath
        val body = request.body.readUtf8()
        synchronized(calls) { calls += "${request.method} ${URLDecoder.decode(request.path, "UTF-8")}${if (body.isEmpty() || body == "{}") "" else " $body"}" }
        val signedIn = CookieStore.appTokenValue().isNotEmpty()
        return when {
            path == "/cloud/public/tags" -> """{"code":0,"data":{"tags":$tags}}"""
            path == "/cloud/public" && request.method == "GET" -> {
                val rows = listOfNotNull(item("p2", "清理工具.zip", false, saved), if (published) item("p1", "我的包.zip", signedIn) else null)
                val shown = if (url.queryParameter("tag").orEmpty().let { it.isEmpty() || it.startsWith("tool") }) rows else emptyList()
                """{"code":0,"data":{"items":$shown,"next":""}}"""
            }
            needSkland -> """{"code":403,"msg":"需要绑定森空岛","needSkland":true}"""
            path == "/cloud/public/mine" -> """{"code":0,"data":{"items":[${if (published) item("p1", "我的包.zip", true) else ""}],"banned":false,"left":$left,"reward":null,"tags":$tags$newTag}}"""
            path == "/cloud/public" -> """{"code":0,"data":{"id":"p1"${if ("newTag" in body) ""","newTag":{"name":"联机","state":"pending","reason":""}""" else ""}}}""".also { published = true }
            path == "/cloud/public/p1" -> """{"code":0,"data":{"removed":2}}""".also { published = false }
            path == "/cloud/public/p2/save" -> """{"code":0,"data":{"id":"f9","fresh":true}}""".also { saved = true }
            path == "/files" -> {
                val rows = listOfNotNull(
                    """{"id":"f1","name":"我的包.zip","size":5,"category":"custom","created_at":1,"public_id":"${if (published) "p1" else ""}","source_via":""}""",
                    if (saved) """{"id":"f9","name":"清理工具.zip","size":5,"category":"custom","created_at":1,"public_id":"","source_via":"public"}""" else null
                )
                """{"code":0,"data":$rows}"""
            }
            path == "/notifications" || path == "/shares" -> """{"code":0,"data":[],"unread":0}"""
            else -> """{"code":0,"data":{}}"""
        }
    }

    @Before fun setUp() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) = MockResponse().setBody(answer(request))
        }
        server.start()
        CloudApi.base = server.url("").toString().trimEnd('/')
    }

    @After fun tearDown() {
        controller.get().setContent { }
        frames(10)
        controller.pause().stop().destroy()
        frames(20)
        CloudApi.base = live
        signIn("")
        server.shutdown()
    }

    @OptIn(ExperimentalComposeUiApi::class)
    private fun frames(rounds: Int) = repeat(rounds) {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
        // 单测里不会真的绘制，大小固定的列表要等绘制才重新排版，这里替它排
        roots().forEach { it.measureAndLayoutForTest() }
        Thread.sleep(10)
    }

    /** 机器忙时网络要等久一点：页面还在转圈就接着等，最多约 20 秒。 */
    private fun settle() {
        frames(20)
        val end = System.nanoTime() + 20_000_000_000
        while (System.nanoTime() < end && nodes().any { it.config.getOrNull(SemanticsProperties.ProgressBarRangeInfo) != null }) frames(5)
        frames(5)
    }

    /** 没有转圈提示的操作，等到看见结果为止。 */
    private fun waitFor(what: () -> Boolean): Boolean {
        repeat(200) { if (what()) return true else frames(1) }
        return what()
    }

    private fun roots(): List<RootForTest> {
        val global = Class.forName("android.view.WindowManagerGlobal").getMethod("getInstance").invoke(null)
        fun <T> list(name: String): List<T> {
            @Suppress("UNCHECKED_CAST")
            return (global.javaClass.getDeclaredField(name).apply { isAccessible = true }.get(global) as List<T>).toList()
        }
        fun roots(view: View): List<RootForTest> =
            listOfNotNull(view as? RootForTest) + ((view as? android.view.ViewGroup)?.let { group -> (0 until group.childCount).flatMap { roots(group.getChildAt(it)) } }.orEmpty())
        // 最上面的窗口排前面，弹窗里的字先被找到
        return list<View>("mViews").zip(list<WindowManager.LayoutParams>("mParams")).reversed()
            .flatMap { (view, _) -> roots(view) }
    }

    private fun nodes(): List<SemanticsNode> = roots().flatMap { it.semanticsOwner.getAllSemanticsNodes(mergingEnabled = true) }

    private fun SemanticsNode.words(): List<String> =
        config.getOrNull(SemanticsProperties.Text).orEmpty().map(AnnotatedString::text) + config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()

    private fun shown(text: String) = nodes().any { node -> node.words().any { text in it } }
    private fun sees(text: String): Boolean {
        if (waitFor { shown(text) }) return true
        throw AssertionError("没看到「$text」，屏幕上是：${nodes().flatMap { it.words() }}，请求过：${synchronized(calls) { calls.toList() }}")
    }

    private fun find(text: String) = nodes().firstOrNull { text in it.words() && it.config.getOrNull(SemanticsActions.OnClick) != null }

    private fun button(text: String): SemanticsNode {
        waitFor { find(text) != null }
        return find(text) ?: throw AssertionError("没有「$text」，屏幕上是：${nodes().flatMap { it.words() }}")
    }

    private fun tap(text: String) {
        button(text).config[SemanticsActions.OnClick].action!!.invoke()
        settle()
    }

    private fun enabled(text: String) = button(text).config.getOrNull(SemanticsProperties.Disabled) == null
    private fun asked(start: String) = synchronized(calls) { calls.filter { it.startsWith(start) } }
    private fun called(start: String): List<String> {
        waitFor { asked(start).isNotEmpty() }
        return asked(start)
    }

    private fun show(token: String, content: @Composable () -> Unit) {
        signIn(token)
        controller.get().setContent { content() }
        settle()
    }

    @Test fun anyoneCanBrowseButDownloadingAsksToSignIn() {
        var login = 0
        show("") { CloudFilesScreen(onLogin = { login++ }, onBack = {}) }
        assertTrue(sees("清理工具.zip") && sees("小明 分享 · 工具 / 系统优化") && sees("ZIP · 2MB · 7 人下载过"))
        assertTrue(sees("登录后可以下载、转存"))
        tap("下载")
        assertTrue(sees("要先登录"))
        tap("登录")
        assertEquals(1, login)
        assertTrue("没登录不该去要自己的东西", asked("GET /files").isEmpty() && asked("GET /cloud/public/mine").isEmpty())
        // 别的标签页给登录入口
        tap("文件")
        assertTrue(sees("登录后使用云存储"))
    }

    @Test fun withoutSklandTheLibraryStillWorks() {
        needSkland = true
        show("t") { CloudFilesScreen(onLogin = {}, onBack = {}) }
        assertTrue(sees("云存储需要绑定森空岛账号"))
        tap("公开文件库")
        assertTrue(sees("清理工具.zip") && sees("绑定森空岛账号后可以下载"))
    }

    @Test fun filtersByTagAndSortsOnTheServer() {
        show("") { CloudFilesScreen(onLogin = {}, onBack = {}) }
        tap("工具")
        tap("系统优化")
        tap("排序")
        tap("下载最多")
        assertEquals("GET /cloud/public?tag=tool-system&q=&sort=hot&after=", called("GET /cloud/public?").last())
        assertTrue(sees("清理工具.zip"))
        tap("游戏")
        assertTrue(sees("没有符合条件的文件"))
    }

    @Test fun savingExplainsThatTheCopyGoesAwayWithTheOriginal() {
        show("t") { CloudFilesScreen(onLogin = {}, onBack = {}) }
        tap("公开文件库")
        tap("更多")
        tap("转存到我的云存储")
        assertTrue(sees("和原文件是同一份，不占你的空间。对方取消公开或删除后，你转存的也会一起消失"))
        tap("转存")
        assertEquals(1, called("POST /cloud/public/p2/save").size)
        assertTrue(sees("已转存"))
        tap("更多")
        assertFalse("存过的不用再存", shown("转存到我的云存储"))
        tap("举报")
        assertFalse(enabled("举报"))
        tap("病毒或恶意软件")
        tap("举报")
        assertEquals("""POST /cloud/public/p2/report {"reason":"malware","note":""}""", called("POST /cloud/public/p2/report").single())
        tap("文件")
        assertTrue(sees("转存的，不占空间"))
    }

    @Test fun publishingNeedsATagAndCanBeTakenBack() {
        show("t") { CloudFilesScreen(onLogin = {}, onBack = {}) }
        tap("公开文件库")
        tap("公开我的文件")
        tap("我的包.zip")
        assertTrue(sees("所有人都能看到你的名字和这个文件") && sees("今天还能公开 5 个"))
        assertFalse(enabled("公开"))
        assertFalse("先选大类才列出小类", shown("网页浏览"))
        tap("工具")
        assertFalse("只选了大类还不能公开", enabled("公开"))
        tap("网页浏览")
        assertTrue(enabled("公开"))
        // 换一个大类，刚才选的就不算了
        tap("游戏")
        assertFalse(shown("网页浏览") || enabled("公开"))
        tap("工具")
        tap("网页浏览")
        tap("公开")
        assertEquals("""POST /cloud/public {"fileId":"f1","tag":"tool-browser"}""", called("POST /cloud/public").single())
        assertTrue(sees("我的包.zip"))
        // 分享页列出我公开的，能取消
        tap("我公开的")
        assertTrue(sees("7 人下载过 · 2 人转存"))
        tap("更多")
        tap("取消公开")
        assertTrue(sees("别人转存的也会一起消失"))
        tap("取消公开")
        assertEquals(1, called("DELETE /cloud/public/p1").size)
        assertFalse(shown("7 人下载过"))
    }

    @Test fun aNewCategoryCanBeProposedWhilePublishing() {
        newTag = ""","newTag":{"limit":5,"left":3,"maxName":12}"""
        show("t") { CloudFilesScreen(onLogin = {}, onBack = {}) }
        tap("更多")
        tap("公开到文件库")
        tap("新建分类")
        assertTrue(sees("审核前先放在「其他」") && sees("今天还能新建 3 个"))
        assertFalse("还没填名字", enabled("公开"))
        val field = nodes().first { it.config.getOrNull(SemanticsActions.SetText) != null && it.words().any { word -> "新分类的名字" in word } }
        field.config[SemanticsActions.SetText].action!!.invoke(AnnotatedString("  联机一二三四五六七八九十  "))
        settle()
        tap("放在「游戏」下面")
        tap("公开")
        assertEquals("""POST /cloud/public {"fileId":"f1","tag":"","newTag":{"name":"联机一二三四五六七八","parent":"game"}}""", called("POST /cloud/public").single())
    }

    @Test fun oldServersDoNotOfferNewCategories() {
        show("t") { CloudFilesScreen(onLogin = {}, onBack = {}) }
        tap("更多")
        tap("公开到文件库")
        assertTrue(sees("工具"))
        assertFalse(shown("新建分类"))
    }

    @Test fun theDailyLimitIsShownBeforePublishing() {
        left = 0
        show("t") { CloudFilesScreen(onLogin = {}, onBack = {}) }
        tap("更多")
        tap("公开到文件库")
        tap("工具")
        tap("网页浏览")
        assertTrue(sees("今天公开的文件已经到上限了，明天再来"))
        assertFalse(enabled("公开"))
    }

    @Test fun deletingSaysWhatHappensToCopies() {
        val own = CloudFile("1", "a", 1, "custom", 1)
        assertFalse("转存" in deleteText(listOf(own)))
        assertTrue("别人转存的也会一起消失" in deleteText(listOf(own.copy(publicId = "p"))))
        assertTrue("原文件不受影响" in deleteText(listOf(own.copy(savedFrom = "public"))))
        assertTrue("别人转存的也会一起消失" in deleteText(listOf(own, own.copy(publicId = "p"))))
    }

    @Test fun kindsComeFromTheExtension() {
        assertEquals(listOf("ZIP", "7Z", "音乐", "其他"), listOf(fileKind("a.zip", "custom"), fileKind("a.7z", "custom"), fileKind("歌", "audio"), fileKind("v1.说明 文件", "custom")))
    }
}
