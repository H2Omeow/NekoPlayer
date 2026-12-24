package top.nekoh2o.player.ui.festival

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CardGiftcard
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SmartDisplay
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.festival.MidnightPlan
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.festival.NewYearLot
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.theme.NekoSpace

/** 从倒计时卡片打开的弹层：时间和时区、选零点放的歌、红包、歌签。 */
enum class NewYearPage { TIME, SONG, ENVELOPE, LOT }

/** 倒计时卡片上的活动：跨年前是零点放什么，跨年后是视频、红包和歌签。 */
class NewYearExtras(
    val plan: MidnightPlan? = null,
    /** 选的那个当地几点几分几秒开始放。 */
    val startsAt: String? = null,
    /** 推荐的视频；服务器说没有时是 null。 */
    val video: MidnightVideo? = null,
    /** 上次抽的签，可能是昨天的。 */
    val lot: NewYearLot? = null,
    /** 红包还没拆。 */
    val envelope: Boolean = false,
    val onPlan: (MidnightPlan?) -> Unit = {},
    val onWatch: () -> Unit = {},
    val onOpen: (NewYearPage) -> Unit = {}
) {
    /** 要不要单独占几行：选好了，或者最后一天有推荐的视频可以一点就设好。 */
    internal fun hasPlan(lastDay: Boolean) = plan != null && startsAt != null || lastDay && video != null
}

/** 如「刘德华《恭喜发财》」。 */
internal val MidnightVideo.name: String get() = tr("{artist}《{title}》", "artist" to artist, "title" to title)

@Composable
internal fun PickSongButton(extras: NewYearExtras, label: String = tr("踩点跨年")) =
    CardButton(label, Icons.Filled.MusicNote) { extras.onOpen(NewYearPage.SONG) }

/** 零点放什么、几点开始，可以换、可以取消。 */
@Composable
internal fun MidnightRow(year: Int, extras: NewYearExtras) {
    val video = extras.video
    val plan = extras.plan
    val song = plan?.song
    if (song == null && video == null) return
    Column(Modifier.padding(top = NekoSpace.xs), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        HorizontalDivider(color = MaterialTheme.colorScheme.onPrimaryContainer.copy(alpha = 0.16f))
        Row(
            Modifier.fillMaxWidth().then(
                if (song != null) Modifier
                else Modifier.toggleable(plan != null, role = Role.Switch) { on -> extras.onPlan(if (on) MidnightPlan(year) else null) }
            ),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
        ) {
            Artwork(song?.pc, size = 40.dp, thumbnail = 100, placeholder = if (song == null) Icons.Filled.SmartDisplay else Icons.Filled.MusicNote)
            Column(Modifier.weight(1f)) {
                Text(
                    song?.nm ?: tr("零点看{name}", "name" to video!!.name),
                    style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis
                )
                if (plan != null && extras.startsAt != null) {
                    // 换成别的视频时服务器没说是哪一句，就不提
                    val line = if (song != null) plan.line else if (video?.bvid == MidnightVideo.Default.bvid) "恭喜" else ""
                    Text(
                        if (line.isEmpty()) tr("{time} 开始，和零点正好对上", "time" to extras.startsAt)
                        else tr("{time} 开始，零点正好唱到「{line}」", "time" to extras.startsAt, "line" to line),
                        style = MaterialTheme.typography.bodySmall
                    )
                    Text(tr("到时候让软件开着就行"), style = MaterialTheme.typography.bodySmall)
                }
            }
            if (song == null) Switch(checked = plan != null, onCheckedChange = null)
            else IconButton(onClick = { extras.onPlan(null) }) { Icon(Icons.Filled.Close, contentDescription = tr("取消")) }
        }
        PickSongButton(extras, if (song == null) tr("换成别的歌") else tr("换一首"))
    }
}

/** 新年这几天的按钮。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun NewYearActions(extras: NewYearExtras, date: String) = FlowRow(
    Modifier.padding(top = NekoSpace.xs), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)
) {
    extras.video?.let { CardButton(tr("看{name}", "name" to it.name), Icons.Filled.PlayArrow, extras.onWatch) }
    if (extras.envelope) CardButton(tr("拆红包"), Icons.Filled.CardGiftcard) { extras.onOpen(NewYearPage.ENVELOPE) }
    val lot = extras.lot?.takeIf { it.day == date }
    CardButton(
        if (lot == null) tr("抽一签") else tr("今日歌签：{level}", "level" to tr(lot.level)), Icons.Filled.AutoAwesome
    ) { extras.onOpen(NewYearPage.LOT) }
}

@Composable
private fun CardButton(label: String, icon: ImageVector, onClick: () -> Unit) = Surface(
    onClick = onClick,
    shape = RoundedCornerShape(50),
    color = MaterialTheme.colorScheme.primary.copy(alpha = 0.16f),
    contentColor = MaterialTheme.colorScheme.primary
) {
    Row(
        Modifier.padding(start = NekoSpace.sm, end = NekoSpace.md, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.xs)
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(16.dp))
        Text(label, style = MaterialTheme.typography.labelLarge)
    }
}

