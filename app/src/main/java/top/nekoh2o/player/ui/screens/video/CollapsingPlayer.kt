package top.nekoh2o.player.ui.screens.video

import androidx.compose.animation.core.animate
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBackIosNew
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import kotlin.math.roundToInt
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

/** 播放器收到最小时剩下的「继续播放」条高度。 */
internal val ContinueBarHeight = 48.dp

/** 播放器下面标签行的高度。 */
internal val DetailTabsHeight = 48.dp

/** 横屏左右两栏时，右边推荐和评论那一栏的宽度。 */
private val SidePaneWidth = 360.dp

/** 横屏且够宽时左右两栏：左边播放器和简介，右边推荐和评论。 */
private fun isTwoPane(pageWidth: Dp, pageHeight: Dp): Boolean = pageWidth > pageHeight && pageWidth >= 720.dp

/** 播放器展开时的大小：宽度占满所在的一栏，按 16:9 算高度，并给下面的内容留出空间。 */
internal fun expandedPlayerSize(pageWidth: Dp, pageHeight: Dp): DpSize {
    val twoPane = isTwoPane(pageWidth, pageHeight)
    val width = if (twoPane) pageWidth - SidePaneWidth else pageWidth
    return DpSize(width, minOf(width * 9f / 16f, pageHeight * if (twoPane) 0.75f else 0.6f))
}

/**
 * 视频页顶部播放器的收起状态。
 *
 * 播放中（[enabled] 为 false）滚动下方内容时播放器一动不动；暂停后向下浏览，先把播放器逐渐收成一条
 * 「继续播放」，再滚动内容；内容回到顶部后继续往下拉，播放器重新展开。
 */
@Stable
internal class PlayerCollapseState {
    /** 从完整高度到「继续播放」条之间可以收起的距离。 */
    private var rangePx by mutableFloatStateOf(0f)

    var collapsedPx by mutableFloatStateOf(0f)
        private set

    /** 只有暂停或播放完毕时才允许收起。 */
    var enabled by mutableStateOf(false)

    /** 0 = 完整画面，1 = 只剩「继续播放」条。 */
    val fraction: Float
        get() = if (rangePx <= 0f) 0f else (collapsedPx / rangePx).coerceIn(0f, 1f)

    val expandedRangePx: Int
        get() = rangePx.roundToInt()

    /** 还没收起的距离。播放器高度、列表留白和裁剪都用这个取整后的值，三者不会差出一像素。 */
    val remainingPx: Int
        get() = expandedRangePx - collapsedPx.roundToInt()

    fun updateRange(px: Float) {
        rangePx = px.coerceAtLeast(0f)
        if (collapsedPx > rangePx) collapsedPx = rangePx
    }

    /** 恢复播放时平滑展开。 */
    suspend fun expand() {
        if (collapsedPx > 0f) animate(collapsedPx, 0f) { value, _ -> collapsedPx = value }
    }

    val connection = object : NestedScrollConnection {
        // 内容上移之前先收起播放器
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset =
            if (enabled && available.y < 0f) consume(available.y) else Offset.Zero

        // 内容已经到顶、还有剩余的下拉距离时展开播放器
        override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
            if (available.y > 0f) consume(available.y) else Offset.Zero
    }

    private fun consume(dy: Float): Offset {
        val before = collapsedPx
        collapsedPx = (before - dy).coerceIn(0f, rangePx)
        return Offset(0f, before - collapsedPx)
    }
}

/**
 * 视频页骨架：上面是播放器和标签行，下面是内容列表。
 *
 * 播放器不放进列表，否则滑出屏幕就会被回收，播放随之停止。
 *
 * 列表的位置和大小始终不变，播放器收起时只减小列表顶部的留白。不能让列表跟着播放器移动：
 * 手指位移是按列表自己的坐标算的，列表一动就会抵消掉一部分，滑起来发涩、抖动。
 *
 * 横屏够宽时改成左右两栏，播放器不收起：[details] 放在播放器下面，[tabs] 和 [list] 放到右边。
 */
@Composable
internal fun CollapsingPlayerLayout(
    state: PlayerCollapseState,
    collapsible: Boolean,
    fullscreen: Boolean,
    player: @Composable BoxScope.() -> Unit,
    tabs: @Composable (twoPane: Boolean) -> Unit,
    details: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    list: @Composable (twoPane: Boolean, padding: PaddingValues) -> Unit
) {
    val density = LocalDensity.current
    val listPadding = remember(state, density) { BelowPlayerPadding(state, density) }
    BoxWithConstraints(modifier.fillMaxSize()) {
        val pageHeight = maxHeight
        val twoPane = isTwoPane(maxWidth, pageHeight)
        val playerSize = expandedPlayerSize(maxWidth, pageHeight)
        val canCollapse = collapsible && !twoPane
        val range = with(density) { playerSize.height.roundToPx() - ContinueBarHeight.roundToPx() }
        SideEffect {
            state.updateRange(range.toFloat())
            state.enabled = canCollapse && !fullscreen
        }
        LaunchedEffect(canCollapse) { if (!canCollapse) state.expand() }

        // 播放器始终是同一个调用点，全屏和两栏只改大小，切换时不会重建、也不会断
        Column(Modifier.width(if (fullscreen) maxWidth else playerSize.width).zIndex(1f)) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .then(if (fullscreen) Modifier.height(pageHeight) else Modifier.collapsingHeight(state)),
                content = player
            )
            if (!fullscreen && !twoPane) {
                // 空的 pointerInput 用来挡住触摸，不然点标签行的空白处会点到压在下面的列表项
                Box(Modifier.fillMaxWidth().height(DetailTabsHeight).pointerInput(Unit) {}) { tabs(false) }
            }
        }
        if (!fullscreen && twoPane) {
            Box(Modifier.width(playerSize.width).fillMaxHeight().padding(top = playerSize.height)) { details() }
            Column(Modifier.align(Alignment.TopEnd).width(SidePaneWidth).fillMaxHeight()) {
                Box(Modifier.fillMaxWidth().height(DetailTabsHeight)) { tabs(true) }
                Box(Modifier.weight(1f).fillMaxWidth()) { list(true, PaddingValues(bottom = NekoSpace.xl)) }
            }
        } else if (!fullscreen) {
            Box(
                Modifier
                    .fillMaxSize()
                    .padding(top = ContinueBarHeight + DetailTabsHeight)
                    .nestedScroll(state.connection)
                    .drawWithContent {
                        // 滚到标签行以上的内容不画出来：开了壁纸时标签行是半透明的，会透出来
                        clipRect(top = state.remainingPx.toFloat()) { this@drawWithContent.drawContent() }
                    }
            ) { list(false, listPadding) }
        }
    }
}

/**
 * 播放器露出来的高度 = 「继续播放」条 + 还没收起的距离。在布局阶段读取状态，滚动时不触发重组。
 *
 * 画面本身始终按完整大小排版，收起时居中露出中间一段、其余裁掉。不能跟着每一帧改画面的尺寸：
 * 视频画在单独的 Surface 上，连续改尺寸会拉伸闪烁，弹幕也要反复重新分配轨道。
 */
private fun Modifier.collapsingHeight(state: PlayerCollapseState): Modifier = clipToBounds().layout { measurable, constraints ->
    val bar = ContinueBarHeight.roundToPx()
    val full = bar + state.expandedRangePx
    val visible = bar + state.remainingPx
    val placeable = measurable.measure(constraints.copy(minHeight = full, maxHeight = full))
    layout(placeable.width, visible) { placeable.place(0, (visible - full) / 2) }
}

/** 列表顶部的留白等于播放器还没收起的距离。LazyColumn 在测量时才读它，收起过程同样不触发重组。 */
@Stable
private class BelowPlayerPadding(
    private val state: PlayerCollapseState,
    private val density: Density
) : PaddingValues {
    override fun calculateTopPadding(): Dp = with(density) { state.remainingPx.toDp() }
    override fun calculateBottomPadding(): Dp = NekoSpace.xl
    override fun calculateLeftPadding(layoutDirection: LayoutDirection): Dp = 0.dp
    override fun calculateRightPadding(layoutDirection: LayoutDirection): Dp = 0.dp
}

/** 播放器收起后的一条：返回 + 继续播放（播放完毕时是重新播放）。 */
@Composable
internal fun ContinueBar(ended: Boolean, onBack: () -> Unit, onResume: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val label = if (ended) tr("重新播放") else tr("继续播放")
    Box(modifier.background(NekoSolid.sheet)) {
        Row(
            Modifier.fillMaxSize().clickable(role = Role.Button, onClickLabel = label, onClick = onResume),
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(Icons.Filled.PlayArrow, null, tint = colors.primary, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(6.dp))
            Text(label, style = MaterialTheme.typography.titleSmall, color = colors.onSurface)
        }
        IconButton(onClick = onBack, modifier = Modifier.align(Alignment.CenterStart)) {
            Icon(Icons.Filled.ArrowBackIosNew, tr("返回"), tint = colors.onSurface, modifier = Modifier.size(18.dp))
        }
    }
}
