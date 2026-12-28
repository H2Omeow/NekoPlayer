package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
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
import top.nekoh2o.player.data.cloud.MyPublic
import top.nekoh2o.player.data.cloud.MyPublicFile
import top.nekoh2o.player.data.cloud.NewCategory
import top.nekoh2o.player.data.cloud.NewCategoryQuota
import top.nekoh2o.player.data.cloud.PublicBrowser
import top.nekoh2o.player.data.cloud.PublicFile
import top.nekoh2o.player.data.cloud.PublicPage
import top.nekoh2o.player.data.cloud.PublicQuery
import top.nekoh2o.player.data.cloud.PublicTag
import top.nekoh2o.player.data.cloud.TransferPhase
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.theme.NekoSpace

private const val MB = 1024L * 1024
private const val GB = 1024 * MB
private val NOW = System.currentTimeMillis()
private const val HOUR = 3_600_000L

private val files = listOf(
    CloudFile("1", "夜航星 (Live).flac", 24 * MB, "audio", NOW, thumb = "https://player.nekoh2o.top/cloud/thumb/a1"),
    CloudFile("5", "系统清理小工具 v2.zip", 12 * MB, "custom", NOW, publicId = "p1"),
    CloudFile("6", "像素跑酷.zip", 86 * MB, "custom", NOW - HOUR, savedFrom = "public"),
    CloudFile("2", "毕业旅行混剪.mp4", 48 * MB, "video", NOW - 24 * HOUR, thumb = "https://player.nekoh2o.top/cloud/thumb/a2"),
    CloudFile("7", "桌面小工具安装包.exe", 60 * MB, "custom", NOW - 25 * HOUR),
    CloudFile("8", "测试版.apk", 30 * MB, "custom", NOW - 26 * HOUR),
    CloudFile("9", "排班表.xlsx", 90 * 1024, "custom", NOW - 27 * HOUR),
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

private val tags = listOf(
    PublicTag("game", "游戏", listOf(PublicTag("game-homebrew", "自制"), PublicTag("game-galgame", "galgame"), PublicTag("game-patch", "汉化补丁"), PublicTag("game-mod", "模组"), PublicTag("game-pack", "整合包"), PublicTag("game-save", "存档"), PublicTag("game-other", "其他"))),
    PublicTag("tool", "工具", listOf(PublicTag("tool-system", "系统优化"), PublicTag("tool-browser", "网页浏览"), PublicTag("tool-player", "影音播放"), PublicTag("tool-download", "下载传输"), PublicTag("tool-image", "图像处理"), PublicTag("tool-av", "音视频处理"), PublicTag("tool-office", "办公学习"), PublicTag("tool-android", "安卓应用"), PublicTag("tool-other", "其他"))),
    PublicTag("look", "美化", listOf(PublicTag("look-theme", "主题"), PublicTag("look-font", "字体"), PublicTag("look-icon", "图标"), PublicTag("look-cursor", "鼠标指针"), PublicTag("look-pet", "桌宠"), PublicTag("look-other", "其他"))),
    PublicTag("music", "音乐", listOf(PublicTag("music-original", "原创"), PublicTag("music-cover", "翻唱"), PublicTag("music-backing", "伴奏"), PublicTag("music-sfx", "音效素材"), PublicTag("music-lyrics", "歌词"), PublicTag("music-other", "其他"))),
    PublicTag("image", "图片", listOf(PublicTag("image-art", "插画"), PublicTag("image-wallpaper", "壁纸"), PublicTag("image-avatar", "头像"), PublicTag("image-sticker", "表情包"), PublicTag("image-photo", "摄影"), PublicTag("image-other", "其他"))),
    PublicTag("video", "视频", listOf(PublicTag("video-original", "原创"), PublicTag("video-edit", "剪辑"), PublicTag("video-record", "录屏"), PublicTag("video-mmd", "MMD"), PublicTag("video-other", "其他"))),
    PublicTag("doc", "文档", listOf(PublicTag("doc-guide", "教程"), PublicTag("doc-study", "学习资料"), PublicTag("doc-novel", "原创小说"), PublicTag("doc-template", "模板"), PublicTag("doc-other", "其他"))),
    PublicTag("dev", "开发", listOf(PublicTag("dev-source", "源码"), PublicTag("dev-plugin", "插件"), PublicTag("dev-script", "脚本"), PublicTag("dev-model", "AI 模型"), PublicTag("dev-other", "其他"))),
    PublicTag("other", "其他")
)

private val publicFiles = listOf(
    PublicFile("p1", "系统清理小工具 v2.zip", 12 * MB, "custom", "阿喵", "tool-system", "系统优化", "工具", 128, NOW, mine = true),
    PublicFile("p2", "像素跑酷.zip", 86 * MB, "custom", "小明", "game-homebrew", "自制", "游戏", 56, NOW - 5 * HOUR, saved = true),
    PublicFile("p3", "一个名字特别特别长的整合包，带说明书和常见问题解答（2026 冬季修订版）.7z", 3 * GB, "custom", "名字也很长很长的一位分享者", "game-other", "其他", "游戏", 1204, NOW - 30 * HOUR),
    PublicFile("p4", "广告过滤规则.txt", 640 * 1024, "custom", "Mikan", "tool-browser", "网页浏览", "工具", 9, NOW - 50 * HOUR),
    PublicFile("p5", "教程.mp4", 210 * MB, "video", "七月", "other", "其他", "", 0, NOW - 90 * HOUR)
)

private val myPublic = MyPublic(
    listOf(
        MyPublicFile(publicFiles[0], "5", down = false, reason = "", saves = 14, newTag = NewCategory("桌面美化")),
        MyPublicFile(publicFiles[3].copy(name = "旧版安装包.zip"), "7", down = true, reason = "侵权", saves = 0),
        MyPublicFile(publicFiles[4].copy(mine = true), "10", down = false, reason = "", saves = 1, newTag = NewCategory("课件", refused = true, reason = "已经有类似的分类"))
    ),
    tags, left = 18, rewardDownloads = 50, rewardKind = "five", newTag = NewCategoryQuota(4)
)

/** 公开文件库的几个弹窗，给截图用。 */
@Composable
internal fun PublicDialogSample(kind: String) = when (kind) {
    "publish" -> PublishDialog("歌单备份 2026 冬.zip", myPublic, "", {}) {}
    "newtag" -> PublishDialog("歌单备份 2026 冬.zip", myPublic, "", {}, creating = true) {}
    "report" -> ReportDialog(publicFiles[2], {}, { _, _ -> })
    else -> PickPublicDialog(files, {}, {}, {})
}

/** 云存储各标签页套上假数据，给截图用；[festive] 是元旦期间：打折，还送了重置卡；[signedIn] 为假是没登录时看公开文件库。 */
@Composable
internal fun CloudSample(tab: CloudTab, festive: Boolean = false, signedIn: Boolean = true) = CloudFrame(tab, {}, running = if (signedIn) 3 else 0, unread = 1, ready = signedIn, onBack = {}) {
    if (!signedIn && tab != CloudTab.PUBLIC) return@CloudFrame LoginGate({}, Modifier.fillMaxSize())
    when (tab) {
        CloudTab.PUBLIC -> {
            val scope = rememberCoroutineScope()
            val browser = remember {
                PublicBrowser(scope) { query, _ -> PublicPage(publicFiles.filter { it.tagId.startsWith(query.tag) }, "") }.apply { refresh() }
            }
            CloudPublicContent(browser, tags, if (signedIn) PublicAccess.READY else PublicAccess.SIGNED_OUT, PublicActions())
            if (!signedIn) LaunchedEffect(Unit) { browser.change(PublicQuery(tag = "tool")) }
        }
        CloudTab.FILES -> CloudFilesContent(files, state, FileActions({}, {}, {}, {}, {}, {}, {}, {}, {}))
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
            CloudMyPublicContent(myPublic, {}, {}, {})
            SectionHeader("分享链接", Modifier.padding(top = NekoSpace.xl, bottom = NekoSpace.sm))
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
