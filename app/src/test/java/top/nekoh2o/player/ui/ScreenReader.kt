package top.nekoh2o.player.ui

import android.view.Choreographer
import androidx.compose.runtime.MonotonicFrameClock
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.platform.AndroidUiDispatcher
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getAllSemanticsNodes
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.AnnotatedString
import kotlin.coroutines.ContinuationInterceptor

/** 像读屏软件那样看画面：按名字找按钮、点下去。要在界面建起来之前 [start]，用完 [stop]。 */
class ScreenReader(private val settle: () -> Unit) {
    private val roots = mutableListOf<ViewRootForTest>()

    fun start() {
        renewFrames()
        ViewRootForTest.onViewCreatedCallback = { roots += it }
    }

    /**
     * Compose 的主线程调度器全局只有一份，记着第一个用例的 Choreographer；Robolectric 每个用例换一个新的，
     * 旧的再也不来帧，后面的画面就不刷新了。这里换成现在这个。
     */
    private fun renewFrames() {
        val dispatcher = AndroidUiDispatcher.Main[ContinuationInterceptor]!!
        val clock = AndroidUiDispatcher.Main[MonotonicFrameClock]!!
        fun set(target: Any, name: String, value: Any) =
            target.javaClass.getDeclaredField(name).apply { isAccessible = true }.set(target, value)
        for (target in listOf(dispatcher, clock)) set(target, "choreographer", Choreographer.getInstance())
        set(dispatcher, "scheduledTrampolineDispatch", false)
        set(dispatcher, "scheduledFrameDispatch", false)
    }

    fun stop() {
        ViewRootForTest.onViewCreatedCallback = null
        roots.clear()
    }

    /** 从底下的页面到最上面的弹窗。 */
    @OptIn(ExperimentalComposeUiApi::class)
    private fun nodes(): List<SemanticsNode> =
        roots.filter { it.view.isAttachedToWindow }.onEach { it.measureAndLayoutForTest() }.flatMap { it.semanticsOwner.getAllSemanticsNodes(mergingEnabled = true) }

    private fun SemanticsNode.words(): List<String> = config.getOrNull(SemanticsProperties.Text).orEmpty().map(AnnotatedString::text) +
        config.getOrNull(SemanticsProperties.ContentDescription).orEmpty()

    /** 先排好版：没画出来之前，长列表里的东西还不在。 */
    fun layOut() {
        nodes()
    }

    fun sees(text: String): Boolean = nodes().any { node -> node.words().any { text in it } }

    /** 名字正好是 [text]、现在能点的。 */
    fun buttons(text: String): List<SemanticsNode> = nodes().filter {
        text in it.words() && it.config.getOrNull(SemanticsActions.OnClick) != null && it.config.getOrNull(SemanticsProperties.Disabled) == null
    }

    /** 点第 [index] 个；负数从最后一个往前数，弹窗里的按钮用 -1。 */
    fun click(text: String, index: Int = 0) {
        val found = buttons(text)
        val node = found.getOrNull(if (index < 0) found.size + index else index)
            ?: throw AssertionError("没有能点的「$text」，画面上有：${nodes().flatMap { it.words() }}")
        node.config[SemanticsActions.OnClick].action!!.invoke()
        settle()
    }

    fun type(text: String) {
        val field = nodes().last { it.config.getOrNull(SemanticsActions.SetText) != null }
        field.config[SemanticsActions.SetText].action!!.invoke(AnnotatedString(text))
        settle()
    }
}
