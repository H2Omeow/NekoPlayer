package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.runtime.Composable
import top.nekoh2o.player.data.cloud.CloudDiscount
import top.nekoh2o.player.data.cloud.CloudFile
import top.nekoh2o.player.data.cloud.CloudGift
import top.nekoh2o.player.data.cloud.CloudMeter
import top.nekoh2o.player.data.cloud.CloudOrder
import top.nekoh2o.player.data.cloud.CloudPricing
import top.nekoh2o.player.data.cloud.CloudShare
import top.nekoh2o.player.data.cloud.CloudState
import top.nekoh2o.player.data.cloud.CloudTasks
import top.nekoh2o.player.data.cloud.CloudTier
import top.nekoh2o.player.data.cloud.CloudTransfer
import top.nekoh2o.player.data.cloud.TransferPhase

private const val MB = 1024L * 1024
private const val GB = 1024 * MB
private val NOW = System.currentTimeMillis()
private const val HOUR = 3_600_000L

private val files = listOf(
    CloudFile("1", "夜航星 (Live).flac", 24 * MB, "audio", NOW),
    CloudFile("2", "毕业旅行混剪.mp4", 48 * MB, "video", NOW - 24 * HOUR),
    CloudFile("3", "专辑封面.png", 3 * MB, "image", NOW - 48 * HOUR),
    CloudFile("4", "歌单备份 2026 冬.zip", 320 * MB, "custom", NOW - 72 * HOUR)
)

private val state = CloudState(
    tier = CloudTier("free", "免费", "0", 5 * GB, 500 * MB, 5 * GB, fileLimits = List(4) { 1L shl 30 }),
    storage = CloudMeter(395 * MB, 5 * GB), files = 4, fileLimit = 50,
    five = CloudMeter(500 * MB, 500 * MB, NOW + 2 * HOUR), extra = CloudMeter(0, 500 * MB),
    week = CloudMeter(1700 * MB, 5 * GB, NOW + 100 * HOUR), available = 500 * MB, sitePaused = false,
    borrowMax = 6, borrowBytes = 500 * MB, borrowHours = 10, borrowDays = 1, fiveCards = 2, weekCards = 0,
    tasks = CloudTasks(
        transferred = true, listenSeconds = 780, listenNeed = 1200, points = 3, weekNeed = 5, weekEndsAt = NOW + 70 * HOUR,
        weeks = 2, weeksNeed = 4, inviteCode = "7KQ2MXRA", canEnterInvite = true
    )
)

private val tiers = listOf(
    CloudTier("sponsor", "Pro", "7.99", 34896609280, 1744830464, 17448304640, 60, trafficNote = "= 免费 × 3.25"),
    CloudTier("sponsor_plus", "Max", "32.5", 106 * GB, 5690831667, 53 * GB, 30, "≈ Pro × 3.25", "≈ Pro × 3.25"),
    CloudTier("sponsor_pro", "Ultra", "64.8", 212 * GB, 11381663334, 106 * GB, 30, "= Max × 2", "= Max × 2")
)

/** 云存储各标签页套上假数据，给截图用；[festive] 是元旦期间：打折，还送了重置卡。 */
@Composable
internal fun CloudSample(tab: CloudTab, festive: Boolean = false) = CloudFrame(tab, {}, running = 3, unread = 1, ready = true, onBack = {}) {
    when (tab) {
        CloudTab.FILES -> CloudFilesContent(files, state, FileActions({}, {}, {}, {}, {}, {}, {}))
        CloudTab.TRANSFERS -> ScrollingTab {
            CloudTransfersContent(
                listOf(
                    CloudTransfer(1, "毕业旅行混剪.mp4", 48 * MB, false, phase = TransferPhase.QUOTA, transferred = 16 * MB, error = "5 小时下载额度用完了", resetAt = NOW + 2 * HOUR),
                    CloudTransfer(2, "歌单备份 2026 冬.zip", 320 * MB, true, phase = TransferPhase.RUNNING, transferred = 120 * MB, speed = 3 * MB),
                    CloudTransfer(3, "专辑封面.png", 3 * MB, false, phase = TransferPhase.QUEUED),
                    CloudTransfer(4, "夜航星 (Live).flac", 24 * MB, false, phase = TransferPhase.DONE, transferred = 24 * MB)
                ),
                TransferActions({}, {}, {}, {}, {}, {}, {})
            )
        }
        CloudTab.SHARES -> ScrollingTab {
            CloudSharesContent(
                listOf(
                    CloudShare("a", "夜航星 (Live).flac", false, "", 3, 0, NOW + 160 * HOUR),
                    CloudShare("b", "毕业旅行混剪.mp4", true, "", 2, 5, NOW + 700 * HOUR)
                ), {}, {}, {}
            )
        }
        CloudTab.QUOTA -> ScrollingTab { CloudQuotaContent(if (festive) state.copy(weekCards = 2, gifts = listOf(CloudGift("five", "gift:newyear2027"), CloudGift("week", "gift:newyear2027"))) else state, false, {}, {}, {}, {}, {}, {}, {}) }
        CloudTab.SPONSOR -> ScrollingTab {
            CloudSponsorContent(
                if (festive) CloudPricing(
                    tiers.zip(listOf("6.39", "26", "51.84")) { tier, price -> tier.copy(price = price, originalPrice = tier.price) },
                    CloudDiscount("元旦优惠", 80.0, 1_798_992_000_000)
                ) else CloudPricing(tiers),
                listOf(CloudOrder("NP20261217", "sponsor", 3, "23.97", "pending", NOW, false, "")), "free", { _, _ -> }, {}, {}
            )
        }
    }
}
