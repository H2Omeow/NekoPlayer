package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import java.math.BigDecimal
import top.nekoh2o.player.data.cloud.CloudOrder
import top.nekoh2o.player.data.cloud.CloudPricing
import top.nekoh2o.player.data.cloud.CloudTier
import top.nekoh2o.player.data.cloud.cloudDate
import top.nekoh2o.player.data.cloud.cloudTime
import top.nekoh2o.player.data.cloud.formatLimit
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.components.StatusBadge
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

/** 单价乘月数，去掉多余的零。 */
internal fun orderTotal(price: String, months: Int): String =
    (price.toBigDecimalOrNull() ?: BigDecimal.ZERO).multiply(BigDecimal(months)).stripTrailingZeros().toPlainString()

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CloudSponsorContent(
    pricing: CloudPricing,
    orders: List<CloudOrder>,
    current: String?,
    onOrder: (CloudTier, Int) -> Unit,
    onPay: (CloudOrder) -> Unit,
    onMeme: (String) -> Unit
) {
    var months by rememberSaveable { mutableIntStateOf(1) }
    val colors = MaterialTheme.colorScheme
    val tiers = pricing.tiers
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
        Text(tr("赞赏 NekoPlayer"), style = MaterialTheme.typography.titleLarge)
        Text(
            tr("赞赏后存储空间和下载额度更多，文件永不清理，每周还会送 1 张 5 小时重置卡。付款后上传截图，人工核对后开通。"),
            style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant
        )
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            listOf(1, 3, 6, 12).forEach { NekoChip(tr("{count} 个月", "count" to it), months == it, { months = it }) }
        }
        pricing.discount?.let { discount ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                StatusBadge(tr(discount.name) + " " + discount.label, colors.primary)
                if (discount.until > 0) Text(
                    tr("{time} 截止", "time" to cloudTime(discount.until)),
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
                )
            }
        }
        tiers.forEach { tier ->
            CloudCard {
                Column(Modifier.padding(NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                if (tier.id == current) tier.label + " · " + tr("当前") else tier.label,
                                style = MaterialTheme.typography.titleMedium
                            )
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                                MemeText(
                                    tr("¥{price} / 月", "price" to tier.price), onMeme, Modifier.alignByBaseline(),
                                    style = MaterialTheme.typography.headlineSmall
                                )
                                if (tier.originalPrice.isNotEmpty()) {
                                    val before = tr("原价 ¥{price}", "price" to tier.originalPrice)
                                    Text(
                                        "¥" + tier.originalPrice,
                                        Modifier.alignByBaseline().semantics { contentDescription = before },
                                        style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant,
                                        textDecoration = TextDecoration.LineThrough
                                    )
                                }
                            }
                        }
                        Button(onClick = { onOrder(tier, months) }) {
                            Text(if (months == 1) tr("去赞赏") else tr("去赞赏 ¥{total}", "total" to orderTotal(tier.price, months)))
                        }
                    }
                    TierLine(tr("存储空间"), tier.storageBytes, tier.storageNote, onMeme)
                    TierLine(tr("每 5 小时下载"), tier.fiveBytes, tier.trafficNote, onMeme)
                    TierLine(tr("每周下载"), tier.weekBytes, tier.trafficNote, onMeme)
                    if (tier.weekCardDays > 0) {
                        Text(
                            tr("每 {days} 天送 1 张每周重置卡", "days" to tier.weekCardDays),
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
                        )
                    }
                }
            }
        }
        SectionHeader(tr("我的订单"), Modifier.padding(top = NekoSpace.sm))
        if (orders.isEmpty()) Text(tr("还没有订单"), color = colors.onSurfaceVariant)
        orders.forEach { order ->
            CloudCard {
                Row(Modifier.padding(NekoSpace.lg), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(tr("{tier} × {count} 个月", "tier" to (tiers.firstOrNull { it.id == order.tier }?.label ?: order.tier), "count" to order.months))
                        Text(order.id + " · " + cloudDate(order.createdAt), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                        if (order.status == "rejected") {
                            Text(
                                order.rejectReason.ifBlank { tr("未填写原因，可联系管理员") },
                                style = MaterialTheme.typography.bodySmall, color = colors.error
                            )
                        }
                    }
                    if (order.status == "pending" && !order.hasReceipt) FilledTonalButton(onClick = { onPay(order) }) { Text(tr("去付款")) }
                    else Text(orderStatusLabel(order.status), fontWeight = FontWeight.Medium)
                }
            }
        }
    }
}

@Composable
private fun TierLine(label: String, bytes: Long, note: String, onMeme: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        if (note.isNotEmpty()) MemeText(tr(note), onMeme, style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant)
        MemeText(formatLimit(bytes), onMeme, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold))
    }
}

private fun orderStatusLabel(status: String): String = when (status) {
    "pending" -> tr("待审核")
    "approved" -> tr("已开通")
    "rejected" -> tr("已驳回")
    else -> status
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PaySheet(
    orderId: String,
    price: String,
    onMeme: (String) -> Unit,
    onUpload: () -> Unit,
    onDismiss: () -> Unit
) {
    NekoBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = NekoSolid.sheet
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl).padding(bottom = NekoSpace.xl)) {
            MemeText(tr("扫码支付 ¥{amount}", "amount" to price), onMeme, style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(NekoSpace.xs))
            Text(
                tr("付款后上传支付截图，核对通过就会开通，通常几分钟到几小时。"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(Modifier.height(NekoSpace.md))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
                listOf("wechat" to tr("微信"), "alipay" to tr("支付宝")).forEach { (kind, label) ->
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        AsyncImage(
                            model = "https://player.nekoh2o.top/reward/" + kind,
                            contentDescription = label,
                            contentScale = ContentScale.Fit,
                            modifier = Modifier.fillMaxWidth().height(180.dp).clip(RoundedCornerShape(NekoRadius.control))
                        )
                        Spacer(Modifier.height(NekoSpace.xs))
                        Text(label, style = MaterialTheme.typography.labelMedium)
                    }
                }
            }
            Spacer(Modifier.height(NekoSpace.lg))
            Button(onClick = { onUpload() }, modifier = Modifier.fillMaxWidth()) {
                Text(tr("我付好了，上传截图"))
            }
            TextButton(onClick = onDismiss, modifier = Modifier.fillMaxWidth()) { Text(tr("稍后再说")) }
            Text(
                tr("订单号 {id}", "id" to orderId),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}
