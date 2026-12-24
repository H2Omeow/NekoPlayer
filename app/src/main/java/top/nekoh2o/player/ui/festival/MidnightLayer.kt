package top.nekoh2o.player.ui.festival

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.festival.NewYear
import top.nekoh2o.player.data.festival.NewYearMoment
import top.nekoh2o.player.ui.theme.NekoSpace

/** 没人动的话，新年快乐显示这么久；盖在视频上时短一些。 */
private const val STAY_MS = 15_000L
private const val STAY_OVER_MS = 8_000L

/** 零点那一刻盖在页面上的样子。 */
enum class MidnightStyle {
    /** 盖住整个页面，点一下或者按返回就关掉。 */
    COVER,

    /** 踩点放着视频：背景透明，不拦触摸。 */
    OVER_VIDEO,

    /** 正全屏看别的视频：不盖，到点只弹一条提示。 */
    TOAST
}

/**
 * 零点那一刻：最后十秒在当前页面上数数，到点放烟花、说新年快乐。
 * 只在应用开着的时候有；切到后台就收掉，回来时还在最后十秒里会接着数。
 */
@Composable
fun MidnightLayer(
    time: FestivalTime,
    style: MidnightStyle,
    /** 下面按钮上的视频；不要按钮时是 null。 */
    video: MidnightVideo?,
    /** 亲眼数到了零点。 */
    onArrived: (year: Int) -> Unit,
    onWatch: () -> Unit,
    /** 盖住了下面的页面。 */
    onCover: (Boolean) -> Unit
) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val current by rememberUpdatedState(style)
    val arrived by rememberUpdatedState(onArrived)
    var moment by remember { mutableStateOf<NewYearMoment?>(null) }
    /** 哪一年的已经关掉了。 */
    var closed by remember { mutableIntStateOf(0) }
    LaunchedEffect(time, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            // 刚过零点又对了一次时间的话，正放着的烟花不受影响
            if (moment?.arrived == false) moment = null
            while (true) {
                delay(NewYear.untilCountdown(time.local()))
                var now = time.moment()
                while (now?.arrived == false) {
                    moment = now
                    delay(NewYear.untilTick(time.local()))
                    now = time.moment()
                }
                moment = null
                if (now == null || now.year == closed) continue
                if (current == MidnightStyle.TOAST) {
                    Toast.makeText(context, tr("{year}，新年快乐", "year" to now.year), Toast.LENGTH_LONG).show()
                } else {
                    moment = now
                    arrived(now.year)
                }
            }
        }
    }
    // 说完新年快乐，或者切到了后台，就收起来
    LaunchedEffect(moment == null, moment?.arrived, lifecycle) {
        val now = moment ?: return@LaunchedEffect
        val stay = if (current == MidnightStyle.OVER_VIDEO) STAY_OVER_MS else STAY_MS
        withTimeoutOrNull(if (now.arrived) stay else Long.MAX_VALUE) {
            lifecycle.currentStateFlow.first { !it.isAtLeast(Lifecycle.State.STARTED) }
        }
        moment = null
    }

    val shown = moment?.takeIf { it.year != closed && style != MidnightStyle.TOAST }
    val covers = shown != null && style == MidnightStyle.COVER
    DisposableEffect(covers) {
        onCover(covers)
        onDispose { onCover(false) }
    }
    if (shown == null) return
    if (covers) BackHandler { closed = shown.year }
    MidnightContent(shown, style, video, onWatch = { closed = shown.year; onWatch() }, onClose = { closed = shown.year })
}

@Composable
internal fun MidnightContent(
    moment: NewYearMoment,
    style: MidnightStyle,
    video: MidnightVideo?,
    onWatch: () -> Unit,
    onClose: () -> Unit
) {
    val context = LocalContext.current
    val still = remember { savesPower(context) }
    val covers = style == MidnightStyle.COVER
    val background = if (covers) MaterialTheme.colorScheme.background.copy(alpha = 0.94f) else Color.Transparent
    // 盖在画面上时靠阴影看清字
    val shadow = if (covers) null else Shadow(Color.Black.copy(alpha = 0.8f), Offset(0f, 2f), blurRadius = 16f)
    BoxWithConstraints(
        Modifier.fillMaxSize().background(background)
            .then(if (covers) Modifier.pointerInput(moment.year) { detectTapGestures { onClose() } } else Modifier),
        contentAlignment = Alignment.Center
    ) {
        val short = minOf(maxWidth, maxHeight)
        if (!moment.arrived) {
            val size = with(LocalDensity.current) { (short * if (covers) 0.6f else 0.36f).toSp() }
            Count(moment.secondsLeft, TextStyle(fontSize = size, fontWeight = FontWeight.Bold, shadow = shadow), still)
            return@BoxWithConstraints
        }
        if (!still) Fireworks(SkyShow, Modifier.fillMaxSize())
        Column(
            Modifier.padding(NekoSpace.xl),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(NekoSpace.xl)
        ) {
            // 日文一行放不下，在逗号后面换行，不从词中间断开
            val greeting = tr("{year}，新年快乐", "year" to moment.year).replace("、", "、\n")
            Text(
                greeting,
                style = MaterialTheme.typography.run { if ('\n' in greeting) headlineMedium else displaySmall }.copy(fontWeight = FontWeight.Bold, shadow = shadow),
                color = MaterialTheme.colorScheme.primary, textAlign = TextAlign.Center,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
            )
            if (video != null && covers) Button(onClick = onWatch) { Text(tr("看{name}", "name" to video.name)) }
        }
    }
}

/** 一个很大的数字，每跳一下轻轻落下来。 */
@Composable
private fun Count(number: Long, style: TextStyle, still: Boolean) {
    val drop = remember(number) { Animatable(if (still) 1f else 0f) }
    LaunchedEffect(drop) { drop.animateTo(1f, tween(260)) }
    Text(
        number.toString(), style = style, color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.graphicsLayer {
            alpha = drop.value
            scaleX = 1.3f - 0.3f * drop.value
            scaleY = scaleX
        }
    )
}
