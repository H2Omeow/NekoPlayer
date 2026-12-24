package top.nekoh2o.player.ui.festival

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import top.nekoh2o.player.data.festival.GiftStatus
import top.nekoh2o.player.data.festival.NewYearGifts
import top.nekoh2o.player.data.festival.NewYearLot
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.ui.components.AvatarFrame
import top.nekoh2o.player.ui.components.SongRow
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

private val Red = Color(0xFFC4281E)
private val DeepRed = Color(0xFF9E1B14)
private val Gold = Color(0xFFFFC24B)

/** 新年红包：先是封着的，点「拆」看到里面的三份礼物。 */
@Composable
internal fun EnvelopeDialog(
    year: Int,
    opened: Boolean,
    gifts: NewYearGifts,
    onOpen: () -> Unit,
    onLogin: () -> Unit,
    /** 看头像框，去「我的主页」。 */
    onSeeFrame: () -> Unit,
    /** 看重置卡，去云存储的「额度」；还没开通的也从这里去。 */
    onSeeCards: () -> Unit,
    onDismiss: () -> Unit
) = Dialog(onDismissRequest = onDismiss) {
    AnimatedContent(opened, label = "envelope") { open ->
        if (open) GiftList(year, gifts, onLogin, onSeeFrame, onSeeCards, onDismiss) else SealedEnvelope(year, onOpen)
    }
}

@Composable
internal fun SealedEnvelope(year: Int, onOpen: () -> Unit) = Column(
    Modifier.widthIn(max = 280.dp).fillMaxWidth().height(380.dp).clip(RoundedCornerShape(NekoRadius.artwork))
        .drawBehind {
            drawRect(DeepRed)
            // 上半部分是封口，下边缘弯一点
            val flap = size.height * 0.62f
            drawRect(Red, size = Size(size.width, flap * 0.86f))
            drawOval(Red, Offset(-size.width * 0.1f, flap * 0.72f), Size(size.width * 1.2f, flap * 0.28f))
        }.padding(NekoSpace.xl),
    horizontalAlignment = Alignment.CenterHorizontally
) {
    Text(
        tr("{year} 年新年红包", "year" to year), color = Gold, textAlign = TextAlign.Center,
        style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold)
    )
    Spacer(Modifier.weight(1f))
    Box(
        Modifier.size(92.dp).clip(CircleShape).background(Brush.verticalGradient(listOf(Color(0xFFFFDB8A), Gold)))
            .clickable(role = Role.Button, onClickLabel = tr("拆开红包"), onClick = onOpen),
        contentAlignment = Alignment.Center
    ) {
        val label = tr("拆")
        // 英文是一个词，照一个字那么大放不下
        Text(label, color = DeepRed, fontSize = if (label.length > 2) 26.sp else 40.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
    Spacer(Modifier.weight(0.6f))
}

@Composable
internal fun GiftList(
    year: Int,
    gifts: NewYearGifts,
    onLogin: () -> Unit,
    onSeeFrame: () -> Unit,
    onSeeCards: () -> Unit,
    onDismiss: () -> Unit
) = Surface(shape = RoundedCornerShape(NekoRadius.sheet), color = NekoSolid.dialog) {
    Column(Modifier.verticalScroll(rememberScrollState()).padding(NekoSpace.xl), verticalArrangement = Arrangement.spacedBy(NekoSpace.lg)) {
        Text(tr("{year} 年新年红包", "year" to year), style = MaterialTheme.typography.titleLarge)
        GiftRow(
            Icons.Filled.Person, tr("元旦头像框"), tr("戴在头像外面，别人也看得到。想换想摘，都在「我的主页」。"),
            gifts.frame, onSeeFrame, frame = "newyear$year"
        )
        GiftRow(
            Icons.Outlined.Bolt, tr("5 小时重置卡"), tr("用掉以后，5 小时的下载额度马上回满。在云存储的「额度」里用。"),
            gifts.five, onSeeCards
        )
        GiftRow(
            Icons.Outlined.CalendarMonth, tr("每周重置卡"), tr("用掉以后，一周的下载额度马上回满。在云存储的「额度」里用。"),
            gifts.week, onSeeCards
        )
        Row(Modifier.fillMaxWidth(), Arrangement.End, Alignment.CenterVertically) {
            if (gifts.frame == GiftStatus.LOGIN) {
                Text(tr("登录后可以领"), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                Button(onClick = onLogin) { Text(tr("登录")) }
            } else Button(onClick = onDismiss) { Text(tr("收下了")) }
        }
    }
}

@Composable
private fun GiftRow(
    icon: ImageVector,
    name: String,
    what: String,
    status: GiftStatus,
    onSee: () -> Unit,
    /** 套在图标外面的头像框。 */
    frame: String? = null
) = Row(
    horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
) {
    val colors = MaterialTheme.colorScheme
    Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) {
        Box(Modifier.size(32.dp).background(colors.primary.copy(alpha = 0.16f), CircleShape), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = colors.primary, modifier = Modifier.size(20.dp))
        }
        AvatarFrame(frame, 32.dp)
    }
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
        Text(name, style = MaterialTheme.typography.titleSmall)
        Text(what, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        when (status) {
            GiftStatus.ASKING -> CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
            GiftStatus.ARRIVED -> See(tr("去看看"), onSee)
            GiftStatus.CLOUD -> See(tr("开通云存储后就有"), onSee)
            // 登录的说明和按钮在最下面，不用每一行都写
            GiftStatus.LOGIN -> Unit
            GiftStatus.USED -> Status(tr("已经用掉了"))
            GiftStatus.MISSING -> Status(tr("还没有送到，过一会儿再来看看"))
            GiftStatus.GONE -> Status(tr("已经用掉了，或者还没有送到"))
            GiftStatus.UNKNOWN -> Status(tr("现在看不到有没有送到，过一会儿去云存储里看看"))
        }
    }
}

@Composable
private fun Status(text: String) =
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)

@Composable
private fun See(label: String, onClick: () -> Unit) = Text(
    label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary,
    modifier = Modifier.clip(RoundedCornerShape(NekoRadius.cover)).clickable(role = Role.Button, onClick = onClick)
        .padding(vertical = NekoSpace.xs)
)

/** 今天抽到的签，一天只有一签。 */
@Composable
internal fun LotDialog(lot: NewYearLot, onPlay: (Song) -> Unit, onDismiss: () -> Unit) =
    Dialog(onDismissRequest = onDismiss) { LotCard(lot, onPlay, onDismiss) }

@Composable
internal fun LotCard(lot: NewYearLot, onPlay: (Song) -> Unit, onDismiss: () -> Unit) = Surface(
    shape = RoundedCornerShape(NekoRadius.sheet), color = NekoSolid.dialog
) {
    Column(
        Modifier.fillMaxWidth().padding(vertical = NekoSpace.xl),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
    ) {
        Text(tr("今日歌签"), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(
            tr(lot.level), color = MaterialTheme.colorScheme.primary,
            style = MaterialTheme.typography.displaySmall.copy(fontWeight = FontWeight.Bold)
        )
        Text(
            tr(lot.line), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center,
            modifier = Modifier.padding(horizontal = NekoSpace.xl)
        )
        val song = lot.song
        if (song != null) {
            SongRow(song, { onPlay(song) }, Modifier.padding(horizontal = NekoSpace.sm))
            Button(onClick = { onPlay(song) }) { Text(tr("播放")) }
        } else TextButton(onClick = onDismiss) { Text(tr("关闭")) }
    }
}
