package top.nekoh2o.player.ui.screens.cloud

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.outlined.AddLink
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.CloudUpload
import androidx.compose.material.icons.outlined.HourglassEmpty
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.PrimaryScrollableTabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudFile
import top.nekoh2o.player.data.cloud.CloudNotice
import top.nekoh2o.player.data.cloud.CloudOrder
import top.nekoh2o.player.data.cloud.CloudShare
import top.nekoh2o.player.data.cloud.CloudState
import top.nekoh2o.player.data.cloud.CloudPricing
import top.nekoh2o.player.data.cloud.CloudTransfer
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.cloud.SharedCloudFile
import top.nekoh2o.player.data.cloud.TransferPhase
import top.nekoh2o.player.data.cloud.cloudShareToken
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.repo.PlainException
import top.nekoh2o.player.data.repo.StorageAccess
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.data.social.SendMessageRequest
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialRepository
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoTab
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.components.readablePage
import top.nekoh2o.player.ui.theme.NekoSpace

internal enum class CloudTab(private val raw: String) {
    FILES("文件"), TRANSFERS("传输"), SHARES("分享"), QUOTA("额度"), SPONSOR("赞赏");

    val label: String get() = tr(raw)
}

/** 顶栏、标签和正文的外框；截图测试用它套上假数据。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CloudFrame(
    tab: CloudTab,
    onTab: (CloudTab) -> Unit,
    running: Int,
    unread: Int,
    ready: Boolean,
    onBack: () -> Unit,
    onNotices: () -> Unit = {},
    onOpenLink: () -> Unit = {},
    onRefresh: () -> Unit = {},
    onUpload: () -> Unit = {},
    content: @Composable () -> Unit
) = Column(Modifier.readablePage()) {
    DetailTopBar(tr("云存储"), onBack, actions = {
        if (ready) {
            Box {
                IconButton(onClick = onNotices) { Icon(Icons.Outlined.Notifications, tr("消息")) }
                if (unread > 0) Box(
                    Modifier.align(Alignment.TopEnd).padding(top = 10.dp, end = 10.dp).size(8.dp)
                        .background(MaterialTheme.colorScheme.error, CircleShape)
                )
            }
            IconButton(onClick = onOpenLink) { Icon(Icons.Outlined.AddLink, tr("打开分享链接")) }
            IconButton(onClick = onRefresh) { Icon(Icons.Outlined.Refresh, tr("刷新")) }
            IconButton(onClick = onUpload) { Icon(Icons.Outlined.CloudUpload, tr("上传")) }
        }
    })
    if (ready) PrimaryScrollableTabRow(tab.ordinal, containerColor = Color.Transparent, edgePadding = NekoSpace.sm, divider = {}) {
        CloudTab.entries.forEach { item ->
            val label = if (item == CloudTab.TRANSFERS && running > 0) tr("传输 ({count})", "count" to running) else item.label
            NekoTab(label, tab == item) { onTab(item) }
        }
    }
    content()
}

@Composable
internal fun ScrollingTab(content: @Composable () -> Unit) =
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(PageContentPadding)) { content() }

/** 正在等用户决定的弹窗。 */
private sealed class Ask {
    data class Share(val file: CloudFile) : Ask()
    data class Shared(val name: String, val url: String) : Ask()
    data class Rename(val file: CloudFile) : Ask()
    data class Delete(val files: List<CloudFile>) : Ask()
    data class Receive(val file: SharedCloudFile) : Ask()
    data class Borrow(val state: CloudState) : Ask()
    data class UseCard(val kind: String) : Ask()
    data class Notices(val items: List<CloudNotice>) : Ask()
    data class Pay(val orderId: String, val amount: String) : Ask()
    data object OpenLink : Ask()
    data object Invite : Ask()
    data object Skland : Ask()
}

@Composable
fun CloudFilesScreen(
    onLogin: (() -> Unit)? = null,
    /** 从分享链接打开时带上的口令，加载完直接问要不要下载。 */
    sharedToken: String? = null,
    onSharedOpened: () -> Unit = {},
    /** 一打开就停在「额度」。 */
    showQuota: Boolean = false,
    onQuotaShown: () -> Unit = {},
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val transfers = remember { CloudTransfers.get(context) }
    val tasks by transfers.tasks.collectAsState()
    val completed by transfers.completed.collectAsState()
    var tab by rememberSaveable { mutableStateOf(CloudTab.FILES) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var needSkland by remember { mutableStateOf(false) }
    var files by remember { mutableStateOf<List<CloudFile>>(emptyList()) }
    var state by remember { mutableStateOf<CloudState?>(null) }
    var shares by remember { mutableStateOf<List<CloudShare>?>(null) }
    var pricing by remember { mutableStateOf<CloudPricing?>(null) }
    var orders by remember { mutableStateOf<List<CloudOrder>>(emptyList()) }
    var unread by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var ask by remember { mutableStateOf<Ask?>(null) }
    var meme by remember { mutableStateOf<String?>(null) }
    var sendTo by remember { mutableStateOf<Pair<String, String>?>(null) }

    fun toast(text: String) = Toast.makeText(context, text, Toast.LENGTH_SHORT).show()

    /** 安卓 9 及以下先要存储权限，没给就不下。 */
    fun download(start: () -> Unit) {
        scope.launch {
            try {
                StorageAccess.ensure(context, SettingsStore(context).load().downloadDirUri)
            } catch (e: PlainException) {
                return@launch toast(e.message.orEmpty())
            }
            start()
        }
    }

    /** 执行一次操作，失败时提示原因；返回空表示失败。 */
    suspend fun <T> attempt(work: suspend () -> T): T? = try {
        work()
    } catch (e: CancellationException) {
        throw e
    } catch (e: Throwable) {
        toast(if (e is CloudApi.CloudException) tr(e.message) else tr("连接中断，请重试"))
        null
    }

    suspend fun reload(quiet: Boolean = false) {
        if (!quiet) loading = true
        try {
            val result = CloudApi.files()
            files = result.files
            state = result.state
            needSkland = false
            error = null
            runCatching { CloudApi.notifications() }.onSuccess { unread = it.second }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Throwable) {
            if (!quiet) {
                needSkland = (e as? CloudApi.CloudException)?.needSkland == true
                error = if (needSkland) null else if (e is CloudApi.CloudException) tr(e.message) else tr("连接中断，请重试")
            }
        } finally {
            loading = false
        }
    }

    suspend fun loadSponsor() {
        attempt { CloudApi.pricing() to CloudApi.myOrders() }?.let { pricing = it.first; orders = it.second }
    }

    /** 会改变额度的操作；成功后停在额度上的下载接着下。 */
    fun changeQuota(resume: Boolean = true, work: suspend () -> CloudState) {
        scope.launch {
            busy = true
            attempt(work)?.let {
                state = it
                if (resume) transfers.resumeQuota()
            }
            busy = false
        }
    }

    fun borrow() {
        scope.launch {
            val fresh = attempt { CloudApi.state() } ?: return@launch
            state = fresh
            if (fresh.borrowMax < 1) toast(tr("本周额度不够预支了")) else ask = Ask.Borrow(fresh)
        }
    }

    // 传输页的「用重置卡」：缺哪种额度就用哪种卡，没有卡时说清楚怎么得到
    fun useCardForQuota() {
        scope.launch {
            val fresh = attempt { CloudApi.state() } ?: return@launch
            state = fresh
            val week = fresh.week.full
            if ((if (week) fresh.weekCards else fresh.fiveCards) < 1) {
                toast(if (week) tr("没有每周重置卡") else tr("没有 5 小时重置卡，做完每周任务可以得到"))
                tab = CloudTab.QUOTA
            } else ask = Ask.UseCard(if (week) "week" else "five")
        }
    }

    fun openShared(token: String) {
        scope.launch { attempt { CloudApi.shared(token) }?.let { ask = Ask.Receive(it) } }
    }

    // 没登录时请求只会拿到 401；先给登录入口，在浏览器里登录完回到这里再加载
    var signedIn by remember { mutableStateOf(CookieStore.appTokenValue().isNotBlank()) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { signedIn = CookieStore.appTokenValue().isNotBlank() }
    LaunchedEffect(signedIn) { if (signedIn) reload() else loading = false }
    LaunchedEffect(completed) { if (completed > 0 && signedIn) reload(quiet = true) }
    val ready = signedIn && !needSkland && !loading && error == null
    LaunchedEffect(tab, ready) {
        if (!ready) return@LaunchedEffect
        when (tab) {
            CloudTab.SHARES -> shares = attempt { CloudApi.shares() } ?: shares ?: emptyList()
            CloudTab.QUOTA -> reload(quiet = true)
            CloudTab.SPONSOR -> loadSponsor()
            else -> Unit
        }
    }
    LaunchedEffect(showQuota) {
        if (showQuota) {
            tab = CloudTab.QUOTA
            onQuotaShown()
        }
    }
    LaunchedEffect(sharedToken, ready) {
        if (sharedToken != null && ready) {
            openShared(sharedToken)
            onSharedOpened()
        }
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        tab = CloudTab.TRANSFERS
        scope.launch {
            uris.forEach { uri ->
                val (name, size) = attempt { withContext(Dispatchers.IO) { CloudTransfers.describe(context, uri) } } ?: return@forEach
                transfers.upload(uri.toString(), name, size)
            }
        }
    }
    var receiptFor by rememberSaveable { mutableStateOf("") }
    val receiptPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            attempt {
                val mime = context.contentResolver.getType(uri) ?: "image/jpeg"
                val bytes = withContext(Dispatchers.IO) { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }
                    ?: throw CloudApi.CloudException(0, "无法读取文件")
                CloudApi.uploadReceipt(receiptFor, bytes, mime)
            }?.let { toast(tr("截图已上传，等待核对")) }
            loadSponsor()
        }
    }

    CloudFrame(
        tab, { tab = it }, tasks.count { it.phase != TransferPhase.DONE }, unread, signedIn && !needSkland, onBack,
        onNotices = {
            scope.launch {
                attempt { CloudApi.notifications() }?.let {
                    ask = Ask.Notices(it.first)
                    unread = 0
                    runCatching { CloudApi.markNotificationsRead() }
                }
            }
        },
        onOpenLink = { ask = Ask.OpenLink },
        onRefresh = {
            scope.launch {
                reload()
                if (tab == CloudTab.SHARES) attempt { CloudApi.shares() }?.let { shares = it }
            }
        },
        onUpload = { picker.launch(arrayOf("*/*")) }
    ) {
        when {
            !signedIn -> LoginGate(onLogin, Modifier.fillMaxSize())
            needSkland -> SklandGate(onBind = { ask = Ask.Skland }, modifier = Modifier.fillMaxSize())
            tab == CloudTab.TRANSFERS -> ScrollingTab {
                CloudTransfersContent(
                    tasks,
                    TransferActions(
                        pause = transfers::pause, resume = transfers::resume, remove = transfers::remove,
                        open = { if (!openFile(context, it)) toast(tr("打不开，文件可能被移动或删除了")) },
                        clearDone = transfers::clearDone, borrow = ::borrow, useCard = ::useCardForQuota
                    )
                )
            }
            loading -> Centered { CircularProgressIndicator() }
            error != null -> EmptyState(
                Icons.Outlined.CloudOff, tr("加载失败"), description = error,
                action = { OutlinedButton(onClick = { scope.launch { reload() } }) { Text(tr("重试")) } }
            )
            tab == CloudTab.FILES -> CloudFilesContent(
                files, state,
                FileActions(
                    upload = { picker.launch(arrayOf("*/*")) },
                    download = { picked ->
                        download {
                            picked.forEach { transfers.download(it.name, it.size, fileId = it.id) }
                            toast(tr("已加入下载：{count} 个文件", "count" to picked.size))
                        }
                    },
                    delete = { ask = Ask.Delete(it) },
                    share = { ask = Ask.Share(it) },
                    rename = { ask = Ask.Rename(it) },
                    quota = { tab = CloudTab.QUOTA },
                    meme = { meme = it }
                )
            )
            tab == CloudTab.SHARES -> shares?.let { rows ->
                ScrollingTab {
                    CloudSharesContent(
                        rows,
                        onCopy = { copy(context, it.url); toast(tr("链接已复制")) },
                        onSend = { sendTo = it.name to it.url },
                        onRevoke = { share ->
                            scope.launch {
                                if (attempt { CloudApi.revokeShare(share.token) } != null) {
                                    shares = rows.filter { it.token != share.token }
                                    toast(tr("已取消分享，链接失效了"))
                                }
                            }
                        }
                    )
                }
            } ?: Centered { CircularProgressIndicator() }
            tab == CloudTab.QUOTA -> state?.let {
                ScrollingTab {
                    CloudQuotaContent(
                        it, busy, ::borrow, { kind -> ask = Ask.UseCard(kind) }, { changeQuota(resume = false) { CloudApi.checkIn() } },
                        onCopyInvite = {
                            copy(context, tr("我在用 NekoPlayer 听歌。注册后在「云存储 → 额度」里填我的邀请码：{code}", "code" to it.tasks.inviteCode))
                            toast(tr("已复制，发给朋友吧"))
                        },
                        onEnterInvite = { ask = Ask.Invite },
                        onSponsor = { tab = CloudTab.SPONSOR }, onMeme = { kind -> meme = kind }
                    )
                }
            } ?: EmptyState(Icons.Outlined.HourglassEmpty, tr("暂时看不到额度"), description = tr("服务器正在升级云存储，请稍后刷新。"))
            else -> pricing?.let {
                ScrollingTab {
                    CloudSponsorContent(
                        it, orders, state?.tier?.id,
                        onOrder = { tier, months ->
                            scope.launch {
                                attempt { CloudApi.createOrder(tier.id, months) }
                                    ?.let { ask = Ask.Pay(it.id, it.amount.ifEmpty { orderTotal(tier.price, months) }) }
                                loadSponsor()
                            }
                        },
                        onPay = { order -> ask = Ask.Pay(order.id, order.amount) },
                        onMeme = { kind -> meme = kind }
                    )
                }
            } ?: Centered { CircularProgressIndicator() }
        }
    }

    val dismiss = { ask = null }
    when (val now = ask) {
        null -> Unit
        is Ask.Share -> CloudShareDialog(now.file, dismiss) { direct, days, limit ->
            scope.launch {
                attempt { CloudApi.share(now.file.id, direct, days, limit) }?.let { ask = Ask.Shared(now.file.name, it) }
            }
        }
        is Ask.Shared -> NekoAlertDialog(
            onDismissRequest = dismiss,
            title = { Text(tr("分享链接已生成")) },
            text = { Text(now.url) },
            confirmButton = { TextButton(onClick = { copy(context, now.url); toast(tr("链接已复制")); ask = null }) { Text(tr("复制链接")) } },
            dismissButton = { TextButton(onClick = { sendTo = now.name to now.url; ask = null }) { Text(tr("发送给好友")) } }
        )
        is Ask.Rename -> TextDialog(tr("重命名"), now.file.name, confirm = tr("保存"), onDismiss = dismiss) { name ->
            ask = null
            if (name != now.file.name) scope.launch { if (attempt { CloudApi.rename(now.file.id, name) } != null) reload(quiet = true) }
            null
        }
        is Ask.Delete -> ConfirmDialog(
            tr("删除文件"),
            if (now.files.size == 1) tr("确定删除「{name}」？删除后无法恢复，它的分享链接也会失效。", "name" to now.files[0].name)
            else tr("确定删除选中的 {count} 个文件？删除后无法恢复，它们的分享链接也会失效。", "count" to now.files.size),
            tr("删除"), dismiss, danger = true
        ) {
            ask = null
            scope.launch {
                now.files.all { attempt { CloudApi.delete(it.id) } != null }
                reload(quiet = true)
            }
        }
        is Ask.Receive -> ConfirmDialog(
            tr("下载分享的文件"),
            tr("{name}\n{size}，会用你自己的下载额度。", "name" to now.file.name, "size" to formatBytes(now.file.size)),
            tr("下载"), dismiss
        ) {
            ask = null
            download {
                transfers.download(now.file.name, now.file.size, shareToken = now.file.token)
                tab = CloudTab.TRANSFERS
            }
        }
        is Ask.Borrow -> CloudBorrowDialog(now.state, onDismiss = dismiss) { count ->
            ask = null
            changeQuota { CloudApi.borrow(count) }
        }
        is Ask.UseCard -> ConfirmDialog(
            if (now.kind == "five") tr("使用 5 小时重置卡") else tr("使用每周重置卡"),
            if (now.kind == "five") tr("5 小时额度立刻恢复到满，没用完的预支额度会清空。") else tr("每周额度立刻恢复到满。"),
            tr("使用"), dismiss
        ) {
            ask = null
            changeQuota { CloudApi.useCard(now.kind) }
        }
        is Ask.Notices -> NoticesDialog(now.items, dismiss)
        is Ask.Pay -> PaySheet(
            now.orderId, now.amount, { meme = it },
            onUpload = { receiptFor = now.orderId; ask = null; receiptPicker.launch(arrayOf("image/png", "image/jpeg")) },
            onDismiss = dismiss
        )
        Ask.OpenLink -> {
            // 剪贴板里正好是分享链接时直接填上
            val copied = remember { clipboardText(context).takeIf { cloudShareToken(it) != null }.orEmpty() }
            TextDialog(tr("打开分享链接"), copied, confirm = tr("打开"), hint = tr("粘贴别人发来的文件分享链接"), onDismiss = dismiss) { text ->
                val token = cloudShareToken(text) ?: return@TextDialog tr("这不是 NekoPlayer 的文件分享链接")
                ask = null
                openShared(token)
                null
            }
        }
        Ask.Invite -> TextDialog(tr("填写邀请码"), "", confirm = tr("填写"), hint = tr("朋友给你的 8 位邀请码"), onDismiss = dismiss) { text ->
            if (text.isBlank()) return@TextDialog tr("朋友给你的 8 位邀请码")
            ask = null
            changeQuota(resume = false) { CloudApi.enterInvite(text.trim()) }
            null
        }
        Ask.Skland -> SklandBindDialog(onDismiss = dismiss, onBound = { ask = null; scope.launch { reload() } })
    }

    sendTo?.let { (name, url) ->
        FriendPickerDialog(onDismiss = { sendTo = null }) { peerId, peerName ->
            scope.launch {
                attempt {
                    SocialRepository().sendMessage(
                        SendMessageRequest(
                            to = peerId, kind = "text", body = tr("分享了一个文件给你：") + name + "\n" + url,
                            clientId = UUID.randomUUID().toString()
                        )
                    )
                }?.let {
                    sendTo = null
                    toast(tr("已发送给") + peerName)
                }
            }
        }
    }
    var gift by remember { mutableStateOf("") }
    LaunchedEffect(meme) {
        gift = ""
        val kind = meme ?: return@LaunchedEffect
        if (!signedIn) return@LaunchedEffect
        gift = try {
            CloudApi.mark(kind)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            ""
        }
        if (gift.isNotEmpty()) reload(quiet = true)
    }
    meme?.let { kind -> MemeSheet(kind, gift) { meme = null } }
}

@Composable
private fun Centered(content: @Composable () -> Unit) = Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { content() }

@Composable
private fun ConfirmDialog(title: String, text: String, confirm: String, onDismiss: () -> Unit, danger: Boolean = false, onConfirm: () -> Unit) =
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(text) },
        confirmButton = {
            TextButton(onClick = onConfirm) { Text(confirm, color = if (danger) MaterialTheme.colorScheme.error else Color.Unspecified) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )

/** 填一行字；[onConfirm] 返回非空时把它当错误显示出来。 */
@Composable
private fun TextDialog(title: String, initial: String, confirm: String, hint: String = "", onDismiss: () -> Unit, onConfirm: (String) -> String?) {
    var text by remember { mutableStateOf(initial) }
    var problem by remember { mutableStateOf<String?>(null) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            OutlinedTextField(
                text, { text = it; problem = null }, Modifier.fillMaxWidth(), maxLines = 3, isError = problem != null,
                supportingText = { Text(problem ?: hint) }
            )
        },
        confirmButton = { TextButton(onClick = { problem = onConfirm(text.trim()) }, enabled = text.isNotBlank()) { Text(confirm) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

@Composable
private fun NoticesDialog(items: List<CloudNotice>, onDismiss: () -> Unit) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(tr("消息")) },
    text = {
        if (items.isEmpty()) Text(tr("暂时没有新消息"))
        else LazyColumn(Modifier.heightIn(max = 360.dp), verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
            items(items) {
                Column {
                    Text(tr(it.title), fontWeight = if (it.read) null else FontWeight.SemiBold, style = MaterialTheme.typography.bodyLarge)
                    Text(tr(it.body), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    },
    confirmButton = { TextButton(onClick = onDismiss) { Text(tr("关闭")) } }
)

@Composable
private fun FriendPickerDialog(
    onDismiss: () -> Unit,
    onPick: (peerId: String, peerName: String) -> Unit
) {
    val repo = remember { SocialRepository() }
    var loading by remember { mutableStateOf(true) }
    var conversations by remember { mutableStateOf<List<SocialConversation>>(emptyList()) }
    LaunchedEffect(Unit) {
        runCatching { repo.conversations() }.onSuccess { conversations = it }
        loading = false
    }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("发送给好友")) },
        text = {
            when {
                loading -> Box(Modifier.fillMaxWidth().padding(NekoSpace.lg), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                conversations.isEmpty() -> Text(tr("还没有可以发消息的好友，先去「社区」关注或搜索朋友。"))
                else -> LazyColumn(Modifier.heightIn(max = 340.dp)) {
                    items(conversations, key = { it.id }) { conversation ->
                        val name = conversation.peer?.displayName ?: tr("用户")
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clickable { onPick(conversation.peerId, name) }
                                .padding(horizontal = NekoSpace.xs, vertical = NekoSpace.sm),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(
                                Icons.Filled.Person,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(Modifier.width(NekoSpace.sm))
                            Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

private fun copy(context: Context, text: String) =
    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("NekoPlayer", text))

private fun clipboardText(context: Context): String = runCatching {
    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).primaryClip?.getItemAt(0)?.coerceToText(context)?.toString()
}.getOrNull().orEmpty()

private fun openFile(context: Context, task: CloudTransfer): Boolean {
    val intent = Intent(Intent.ACTION_VIEW)
        .setDataAndType(Uri.parse(task.uri), CloudTransfers.mimeOf(task.name))
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    return try {
        context.startActivity(intent)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: RuntimeException) {
        // 旧系统的 file:// 地址不能交给别的应用；文件被删时也会走到这里
        false
    }
}
