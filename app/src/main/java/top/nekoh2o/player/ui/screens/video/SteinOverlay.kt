package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlin.math.roundToInt
import top.nekoh2o.player.data.bilibili.SteinChoice
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 互动视频叠在画面上的内容：选项、倒计时、数值和结局后的按钮。 */
@Composable
internal fun BoxScope.SteinOverlay(play: SteinPlay, controlsVisible: Boolean) {
    val vars = play.shownVars
    if (vars.isNotEmpty()) {
        Column(
            Modifier.align(Alignment.TopEnd).padding(top = if (controlsVisible) 52.dp else 10.dp, end = 12.dp),
            horizontalAlignment = Alignment.End
        ) {
            for ((name, value) in vars) Text(
                "$name ${if (value == Math.rint(value)) value.toLong().toString() else "%.1f".format(value)}",
                color = Color.White,
                style = MaterialTheme.typography.labelSmall,
                modifier = Modifier
                    .padding(bottom = 4.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(Color.Black.copy(alpha = 0.5f))
                    .padding(horizontal = 6.dp, vertical = 2.dp)
            )
        }
    }

    val error = play.error
    when {
        error != null -> Panel {
            Text(error, color = Color.White, style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center)
            Spacer(Modifier.height(10.dp))
            PillButton(tr("重试"), primary = true, onClick = play::retry)
        }
        play.finished -> Panel {
            Text(tr("这条线走到结局了"), color = Color.White, style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(12.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (play.canGoBack) PillButton(tr("回到上一个选择"), primary = true, onClick = play::back)
                PillButton(tr("从头开始"), primary = !play.canGoBack, onClick = play::restart)
            }
        }
        play.choices.isNotEmpty() -> Choices(play)
        controlsVisible && play.canGoBack -> Box(
            Modifier.align(Alignment.CenterEnd).padding(end = 12.dp)
        ) { PillButton(tr("回到上一个选择"), primary = false, onClick = play::back) }
    }
}

@Composable
private fun BoxScope.Panel(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.6f)).padding(16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
        content = content
    )
}

@Composable
private fun PillButton(text: String, primary: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Text(
        text,
        color = if (primary) colors.onPrimary else Color.White,
        style = MaterialTheme.typography.labelLarge,
        maxLines = 1,
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(if (primary) colors.primary else Color.Black.copy(alpha = 0.6f))
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 10.dp)
    )
}

@Composable
private fun BoxScope.Choices(play: SteinPlay) {
    val node = play.node
    val placed = node != null && node.width > 0 && node.height > 0 && play.choices.all { it.x != null && it.y != null }
    if (placed) {
        // 坐标是按原始画面给的，要换算到画面实际占的那块区域（上下或左右可能有黑边）
        BoxWithConstraints(Modifier.matchParentSize()) {
            val box = this
            val scale = minOf(box.constraints.maxWidth / node!!.width.toFloat(), box.constraints.maxHeight / node.height.toFloat())
            val left = (box.constraints.maxWidth - node.width * scale) / 2
            val top = (box.constraints.maxHeight - node.height * scale) / 2
            for (choice in play.choices) ChoiceButton(
                choice,
                Modifier.layout { measurable, constraints ->
                    val item = measurable.measure(constraints.copy(minWidth = 0, minHeight = 0, maxWidth = constraints.maxWidth * 6 / 10))
                    layout(constraints.maxWidth, constraints.maxHeight) {
                        val x = (left + choice.x!! * scale - item.width / 2f).roundToInt()
                        val y = (top + choice.y!! * scale - item.height / 2f).roundToInt()
                        // 小屏上按钮比原画面大，别挤出边界
                        item.place(
                            x.coerceIn(0, (constraints.maxWidth - item.width).coerceAtLeast(0)),
                            y.coerceIn(0, (constraints.maxHeight - item.height).coerceAtLeast(0))
                        )
                    }
                }
            ) { play.choose(choice) }
        }
    }
    Column(
        Modifier
            .align(Alignment.BottomCenter)
            .fillMaxWidth()
            .background(if (placed) Color.Transparent else Color.Black.copy(alpha = 0.55f))
            .padding(horizontal = 12.dp, vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        val question = node?.question
        if (!placed) {
            if (!question?.title.isNullOrBlank()) {
                Text(question!!.title, color = Color.White, style = MaterialTheme.typography.titleSmall, maxLines = 2)
                Spacer(Modifier.height(8.dp))
            }
            for (line in play.choices.chunked(2)) {
                Row(Modifier.fillMaxWidth().padding(bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (choice in line) ChoiceButton(choice, Modifier.weight(1f)) { play.choose(choice) }
                }
            }
        }
        if (question != null && question.durationMs > 0) {
            LinearProgressIndicator(
                progress = { play.countdownMs.toFloat() / question.durationMs },
                trackColor = Color.White.copy(alpha = 0.25f),
                modifier = Modifier.fillMaxWidth(0.6f).height(3.dp)
            )
        }
    }
}

@Composable
private fun ChoiceButton(choice: SteinChoice, modifier: Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(8.dp)
    Text(
        choice.text,
        color = Color.White,
        style = MaterialTheme.typography.bodyMedium,
        textAlign = TextAlign.Center,
        maxLines = 2,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .clip(shape)
            .background(Color.Black.copy(alpha = 0.65f))
            .border(1.dp, Color.White.copy(alpha = 0.5f), shape)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 9.dp)
    )
}
