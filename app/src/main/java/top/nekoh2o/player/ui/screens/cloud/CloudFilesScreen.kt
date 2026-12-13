package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.material3.PrimaryTabRow
import top.nekoh2o.player.ui.components.NekoChip

import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoBottomSheet

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.CloudUpload
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import coil.compose.AsyncImage
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.Image
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.social.SendMessageRequest
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialRepository
import java.util.UUID
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.filled.Person
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

private enum class CloudTab(private val raw: String) {
    FILES("文件"),
    QUOTA("额度"),
    SPONSOR("赞赏");

    val label: String get() = tr(raw)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CloudFilesScreen(onLogin: (() -> Unit)? = null, onBack: () -> Unit) {
    val context = LocalContext.current

    val scope = rememberCoroutineScope()
    val social = remember { SocialRepository() }
    var tab by remember { mutableStateOf(CloudTab.FILES) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var needSkland by remember { mutableStateOf(false) }
    var files by remember { mutableStateOf(JsonArray(emptyList())) }
    var quota by remember { mutableStateOf<JsonObject?>(null) }
    var usage by remember { mutableStateOf<JsonObject?>(null) }
    var uploadProgress by remember { mutableStateOf<Float?>(null) }
    var showSkland by remember { mutableStateOf(false) }
    var shareTarget by remember { mutableStateOf<JsonObject?>(null) }
    var deleteTarget by remember { mutableStateOf<JsonObject?>(null) }
    var actionError by remember { mutableStateOf<String?>(null) }
    var memeKind by remember { mutableStateOf<String?>(null) }
    var notifications by remember { mutableStateOf(JsonArray(emptyList())) }

    LaunchedEffect(actionError) {
        actionError?.let {
            android.widget.Toast.makeText(context, it, android.widget.Toast.LENGTH_SHORT).show()
            actionError = null
        }
    }

    var unread by remember { mutableStateOf(0) }
    var showNotices by remember { mutableStateOf(false) }
    var pendingShare by remember { mutableStateOf<String?>(null) }
    var pendingName by remember { mutableStateOf("") }
    var showFriendPicker by remember { mutableStateOf(false) }

    suspend fun reload() {
        loading = true
        error = null
        try {
            val root = CloudApi.files()
            files = CloudApi.filesOf(root)
            quota = root["quota"] as? JsonObject
            usage = root["usage"] as? JsonObject
            needSkland = false
            runCatching { CloudApi.notifications() }.onSuccess { n ->
                notifications = n["data"] as? JsonArray ?: JsonArray(emptyList())
                unread = n["unread"]?.jsonPrimitive?.content?.toIntOrNull() ?: 0
            }
        } catch (e: CloudApi.CloudException) {
            needSkland = e.needSkland
            error = if (e.needSkland) null else e.message
        } catch (e: Throwable) {
            error = e.message ?: tr("加载失败")
        } finally {
            loading = false
        }
    }

    // 没登录时请求只会拿到 401；先给登录入口，在浏览器里登录完回到这里再加载
    var signedIn by remember { mutableStateOf(CookieStore.appTokenValue().isNotBlank()) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        signedIn = CookieStore.appTokenValue().isNotBlank()
    }
    LaunchedEffect(signedIn) { if (signedIn) reload() else loading = false }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            val (name, size) = queryNameAndSize(context, uri)
            uploadProgress = 0f
            try {
                CloudApi.upload(context, uri, name, size, guessCategory(name), { p -> uploadProgress = p })
                uploadProgress = null
                reload()
            } catch (e: CloudApi.CloudException) {
                uploadProgress = null
                needSkland = e.needSkland
                if (!e.needSkland) error = e.message
            } catch (e: Throwable) {
                uploadProgress = null
                error = e.message ?: tr("上传失败")
            }
        }
    }

    Column(Modifier.fillMaxSize()) {
        DetailTopBar(tr("云存储"), onBack, actions = {
            if (signedIn) Box {
                IconButton(onClick = { showNotices = true }) {
                    Icon(Icons.Outlined.Notifications, contentDescription = tr("消息"))
                }
                if (unread > 0) {
                    Box(
                        Modifier.align(Alignment.TopEnd).padding(top = 8.dp, end = 6.dp)
                            .size(8.dp)
                            .background(MaterialTheme.colorScheme.error, RoundedCornerShape(50))
                    )
                }
            }
            if (signedIn) IconButton(onClick = { picker.launch(arrayOf("*/*")) }) {
                Icon(Icons.Outlined.CloudUpload, contentDescription = tr("上传"))
            }
        })

        PrimaryTabRow(selectedTabIndex = tab.ordinal, containerColor = Color.Transparent) {
            CloudTab.entries.forEach { item ->
                Tab(selected = tab == item, onClick = { tab = item }, text = { Text(item.label) })
            }
        }

        when {
            !signedIn -> LoginGate(onLogin, Modifier.fillMaxSize())
            needSkland -> SklandGate(onBind = { showSkland = true }, modifier = Modifier.fillMaxSize())
            loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            error != null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(error!!, color = MaterialTheme.colorScheme.error)
                    Spacer(Modifier.height(NekoSpace.md))
                    OutlinedButton(onClick = { scope.launch { reload() } }) { Text(tr("重试")) }
                }
            }
            else -> when (tab) {
                CloudTab.FILES -> FilesTab(
                    files = files,
                    quota = quota,
                    usage = usage,
                    uploadProgress = uploadProgress,
                    onUpload = { picker.launch(arrayOf("*/*")) },
                    onDelete = { item -> deleteTarget = item },
                    onShare = { item -> shareTarget = item },
                    onMeme = { memeKind = it }
                )
                CloudTab.QUOTA -> QuotaTab(quota, usage) { memeKind = it }
                CloudTab.SPONSOR -> SponsorTab(scope, onMeme = { memeKind = it }, onChanged = { scope.launch { reload() } })
            }
        }
    }

    if (showNotices) {
        NekoAlertDialog(
            onDismissRequest = { showNotices = false },
            title = { Text(tr("消息")) },
            text = {
                Column {
                    if (notifications.isEmpty()) {
                        Text(tr("暂时没有新消息"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    } else {
                        notifications.take(20).forEach { el ->
                            val item = el as JsonObject
                            Text(
                                item["title"]?.jsonPrimitive?.content ?: "",
                                fontWeight = FontWeight.SemiBold
                            )
                            Text(
                                item["body"]?.jsonPrimitive?.content ?: "",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                            Spacer(Modifier.height(NekoSpace.sm))
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    showNotices = false
                    scope.launch { runCatching { CloudApi.markNotificationsRead() }; reload() }
                }) { Text(tr("全部已读")) }
            },
            dismissButton = { TextButton(onClick = { showNotices = false }) { Text(tr("关闭")) } }
        )
    }

    if (showSkland) {
        SklandBindDialog(onDismiss = { showSkland = false }, onBound = {
            showSkland = false
            scope.launch { reload() }
        })
    }

    deleteTarget?.let { item ->
        NekoAlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text(tr("删除文件")) },
            text = {
                Text(
                    tr("删除后无法恢复，确定删除") +
                        "「" + (item["name"]?.jsonPrimitive?.content ?: "") + "」？"
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    val id = item["id"]?.jsonPrimitive?.content
                    deleteTarget = null
                    if (id != null) {
                        scope.launch {
                            val result = runCatching { CloudApi.delete(id) }
                            actionError = result.exceptionOrNull()?.message
                            reload()
                        }
                    }
                }) { Text(tr("删除"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { deleteTarget = null }) { Text(tr("取消")) } }
        )
    }

    shareTarget?.let { item ->
        ShareDialog(
            item = item,
            onDismiss = { shareTarget = null },
            onShare = { mode, days ->
                val id = item["id"]?.jsonPrimitive?.content
                if (id == null) {
                    actionError = tr("文件信息不完整")
                } else {
                    scope.launch {
                        val result = runCatching { CloudApi.share(id, mode, days) }
                        val token = result.getOrNull()?.get("token")?.jsonPrimitive?.content
                        if (token != null) {
                            pendingShare = token
                            pendingName = item["name"]?.jsonPrimitive?.content ?: tr("文件")
                            shareTarget = null
                        } else {
                            actionError = result.exceptionOrNull()?.message ?: tr("分享失败")
                        }
                    }
                }
            }
        )
    }
    pendingShare?.let { token ->
        val base = "https://player.nekoh2o.top/s/$token"
        NekoAlertDialog(
            onDismissRequest = { pendingShare = null },
            title = { Text(tr("分享链接已生成")) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(base)
                    Text(
                        tr("直链不需要登录即可下载，流量按分享者计算。"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            },
            confirmButton = {
                Row {
                    TextButton(onClick = {
                        val cm = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                        cm.setPrimaryClip(android.content.ClipData.newPlainText("NekoPlayer", base))
                        android.widget.Toast.makeText(context, tr("链接已复制"), android.widget.Toast.LENGTH_SHORT).show()
                    }) { Text(tr("复制链接")) }
                    TextButton(onClick = { showFriendPicker = true }) { Text(tr("发送给好友")) }
                    TextButton(onClick = { pendingShare = null }) { Text(tr("完成")) }
                }
            }
        )
    }
    if (showFriendPicker && pendingShare != null) {
        FriendPickerDialog(
            onDismiss = { showFriendPicker = false },
            onPick = { peerId, peerName ->
                val link = "https://player.nekoh2o.top/s/$pendingShare"
                scope.launch {
                    runCatching {
                        social.sendMessage(
                            SendMessageRequest(
                                to = peerId,
                                kind = "text",
                                body = tr("分享了一个文件给你：") + pendingName + "\n" + link,
                                clientId = UUID.randomUUID().toString()
                            )
                        )
                    }.onSuccess {
                        showFriendPicker = false
                        pendingShare = null
                        android.widget.Toast.makeText(
                            context, tr("已发送给") + peerName, android.widget.Toast.LENGTH_SHORT
                        ).show()
                    }
                }
            }
        )
    }
    memeKind?.let { kind ->
        MemeSheet(kind) { memeKind = null }
    }
}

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

@Composable
private fun FilesTab(
    files: JsonArray,
    quota: JsonObject?,
    usage: JsonObject?,
    uploadProgress: Float?,
    onUpload: () -> Unit,
    onDelete: (JsonObject) -> Unit,
    onShare: (JsonObject) -> Unit,
    onMeme: (String) -> Unit
) {
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(NekoSpace.lg)) {
        item { QuotaHeader(quota, usage, onMeme) }
        if (uploadProgress != null) {
            item {
                Column(Modifier.padding(top = NekoSpace.md)) {
                    Text(tr("上传中") + " " + ((uploadProgress * 100).toInt()) + "%", style = MaterialTheme.typography.labelMedium)
                    LinearProgressIndicator(progress = { uploadProgress }, modifier = Modifier.fillMaxWidth().height(6.dp))
                }
            }
        }
        if (files.isEmpty()) {
            item {
                Column(Modifier.fillMaxWidth().padding(top = 60.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(tr("还没有上传任何文件"), style = MaterialTheme.typography.titleMedium)
                    Spacer(Modifier.height(NekoSpace.sm))
                    Text(tr("视频最多 50MB，图片 5MB，音乐 25MB，自定义文件 1GB"), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.height(NekoSpace.lg))
                    Button(onClick = onUpload) { Text(tr("上传文件")) }
                }
            }
        }
        items(files.toList()) { element ->
            val item = element as JsonObject
            FileRow(item, onDelete = { onDelete(item) }, onShare = { onShare(item) })
        }
    }
}

@Composable
private fun FileRow(item: JsonObject, onDelete: () -> Unit, onShare: () -> Unit) {
    val name = item["name"]?.jsonPrimitive?.content ?: ""
    val size = item["size"]?.jsonPrimitive?.content?.toLongOrNull() ?: 0L
    val created = item["created_at"]?.jsonPrimitive?.content?.toLongOrNull() ?: 0L
    Card(
        modifier = Modifier.fillMaxWidth().padding(top = NekoSpace.sm),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)
    ) {
        Row(Modifier.padding(NekoSpace.md), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold)
                Text(
                    formatBytes(size) + " · " + formatDate(created),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            IconButton(onClick = onShare) { Icon(Icons.Filled.Share, contentDescription = tr("分享")) }
            IconButton(onClick = onDelete) { Icon(Icons.Filled.Delete, contentDescription = tr("删除")) }
        }
    }
}

@Composable
private fun QuotaHeader(quota: JsonObject?, usage: JsonObject?, onMeme: (String) -> Unit) {
    val storageTotal = quota?.get("storageBytes")?.jsonPrimitive?.content?.toLongOrNull() ?: 0L
    val trafficTotal = quota?.get("trafficBytes")?.jsonPrimitive?.content?.toLongOrNull() ?: 0L
    val storageUsed = usage?.get("storage_bytes")?.jsonPrimitive?.content?.toLongOrNull() ?: 0L
    val trafficUsed = usage?.get("traffic_bytes")?.jsonPrimitive?.content?.toLongOrNull() ?: 0L
    val count = usage?.get("files_count")?.jsonPrimitive?.content?.toLongOrNull() ?: 0L

    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)) {
        Column(Modifier.padding(NekoSpace.md)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(tr("存储"), style = MaterialTheme.typography.labelMedium)
                val storageText = "${formatBytes(storageUsed)} / ${if (storageTotal > 0) formatBytes(storageTotal) else "∞"}"
                val storageKind = if (storageTotal == 3489660928L) "325" else null
                if (storageKind != null) {
                    MemeText(storageText, storageKind, MaterialTheme.typography.bodyMedium, onTrigger = onMeme)
                } else {
                    Text(storageText)
                }
            }
            LinearProgressIndicator(
                progress = { if (storageTotal > 0) (storageUsed.toFloat() / storageTotal).coerceIn(0f, 1f) else 0f },
                modifier = Modifier.fillMaxWidth().padding(top = 6.dp).height(6.dp)
            )
            Spacer(Modifier.height(NekoSpace.sm))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(tr("本月流量"), style = MaterialTheme.typography.labelMedium)
                MemeAwareText("${formatBytes(trafficUsed)} / ${if (trafficTotal > 0) formatBytes(trafficTotal) else "∞"}", onMeme)
            }
            LinearProgressIndicator(
                progress = { if (trafficTotal > 0) (trafficUsed.toFloat() / trafficTotal).coerceIn(0f, 1f) else 0f },
                modifier = Modifier.fillMaxWidth().padding(top = 6.dp).height(6.dp)
            )
            Spacer(Modifier.height(NekoSpace.sm))
            Text(tr("文件数") + " " + count, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

private fun memeKindOf(text: String): String? = when {
    text.contains("3.25") || text.contains("32.5") -> "325"
    text.contains("7.99") -> "799"
    else -> null
}

@Composable
private fun MemeAwareText(
    text: String,
    onMeme: (String) -> Unit,
    style: TextStyle = MaterialTheme.typography.bodyMedium,
    color: Color = Color.Unspecified
) {
    val kind = memeKindOf(text) ?: run {
        Text(text, style = style, color = color)
        return
    }
    // 直接在数字上挂可点链接，避免整段文字吸收点击后看不到反馈
    val annotated = remember(text, kind) {
        buildAnnotatedString {
            var index = 0
            while (index < text.length) {
                val hit = listOf("3.25", "32.5", "7.99")
                    .map { it to text.indexOf(it, index) }
                    .filter { it.second >= 0 }
                    .minByOrNull { it.second }
                if (hit == null) {
                    append(text.substring(index))
                    break
                }
                if (hit.second > index) append(text.substring(index, hit.second))
                pushStringAnnotation(tag = "meme", annotation = kind)
                withLink(
                    LinkAnnotation.Clickable(
                        tag = kind,
                        styles = TextLinkStyles(style = SpanStyle(color = color, textDecoration = null))
                    ) { if (MemeTaps.tap(kind)) onMeme(kind) }
                ) {
                    append(hit.first)
                }
                pop()
                index = hit.second + hit.first.length
            }
        }
    }
    Text(
        annotated,
        style = style,
        color = color,
        modifier = Modifier.clickable { if (MemeTaps.tap(kind)) onMeme(kind) }
    )
}

@Composable
private fun QuotaTab(quota: JsonObject?, usage: JsonObject?, onMeme: (String) -> Unit) {
    val rows = listOf(
        tr("总存储") to (quota?.get("storageBytes")?.jsonPrimitive?.content?.toLongOrNull()?.let(::formatBytes) ?: "∞"),
        tr("月流量") to (quota?.get("trafficBytes")?.jsonPrimitive?.content?.toLongOrNull()?.let(::formatBytes) ?: "∞"),
        tr("文件份数") to ((quota?.get("fileCount")?.jsonPrimitive?.content?.toIntOrNull() ?: 0).let { if (it > 0) it.toString() else tr("不限") }),
        tr("视频上限") to (quota?.get("maxVideo")?.jsonPrimitive?.content?.toLongOrNull()?.let(::formatBytes) ?: tr("不限")),
        tr("图片上限") to (quota?.get("maxImage")?.jsonPrimitive?.content?.toLongOrNull()?.let(::formatBytes) ?: tr("不限")),
        tr("音乐上限") to (quota?.get("maxAudio")?.jsonPrimitive?.content?.toLongOrNull()?.let(::formatBytes) ?: tr("不限")),
        tr("自定义上限") to (quota?.get("maxCustom")?.jsonPrimitive?.content?.toLongOrNull()?.let(::formatBytes) ?: tr("不限"))
    )
    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(NekoSpace.lg)) {
        item { QuotaHeader(quota, usage, onMeme) }
        item {
            Spacer(Modifier.height(NekoSpace.lg))
            Text(tr("额度规则"), style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(NekoSpace.sm))
        }
        items(rows) { (k, v) ->
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(k, color = MaterialTheme.colorScheme.onSurfaceVariant)
                MemeAwareText(v, onMeme, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium))
            }
        }
        item {
            Spacer(Modifier.height(NekoSpace.lg))
            Text(
                tr("免费用户超过 180 天未登录会清理上传的文件（歌单、收藏、播放记录不受影响），清理前 7 天会在消息里提醒。分享和下载消耗分享者的流量，应用内下载减半。"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun SponsorTab(scope: kotlinx.coroutines.CoroutineScope, onMeme: (String) -> Unit, onChanged: () -> Unit) {
    var tiers by remember { mutableStateOf<List<Pair<String, JsonObject>>>(emptyList()) }
    var orders by remember { mutableStateOf<JsonArray?>(null) }
    val context = LocalContext.current
    var receiptFor by remember { mutableStateOf<String?>(null) }
    var payFor by remember { mutableStateOf<Pair<String, String>?>(null) }

    LaunchedEffect(Unit) {
        runCatching { CloudApi.pricing() }.onSuccess { body ->
            val map = body["tiers"] as? JsonObject
            tiers = map?.entries
                ?.filter { it.key != "free" }
                ?.mapNotNull { (key, value) -> (value as? JsonObject)?.let { key to it } }
                ?: emptyList()
        }
        runCatching { CloudApi.myOrders() }.onSuccess { orders = it["data"] as? JsonArray ?: (it["orders"] as? JsonArray) }
    }

    val receiptPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val orderId = receiptFor
        if (uri != null && orderId != null) {
            scope.launch {
                val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                val mime = context.contentResolver.getType(uri) ?: "image/jpeg"
                if (bytes != null) {
                    runCatching { CloudApi.uploadReceipt(orderId, bytes, mime) }
                    onChanged()
                }
            }
        }
        receiptFor = null
    }

    LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(NekoSpace.lg)) {
        item {
            Text(tr("赞赏 NekoPlayer"), style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(NekoSpace.xs))
            MemeAwareText(
                tr("赞赏后不限文件份数、单文件大小，且文件永不清理。不同档位的容量见下方，支付后上传截图，人工核对后开通。"),
                onMeme,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(Modifier.height(NekoSpace.lg))
            RewardCodes()
            Spacer(Modifier.height(NekoSpace.lg))
        }
        items(tiers) { (id, tier) ->
            val label = tier["label"]?.jsonPrimitive?.content ?: ""
            val price = tier["price"]?.jsonPrimitive?.content ?: ""
            Card(
                modifier = Modifier.fillMaxWidth().padding(bottom = NekoSpace.sm),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)
            ) {
                Row(Modifier.padding(NekoSpace.md), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(label, fontWeight = FontWeight.SemiBold)
                        val storageText = tier["storageBytes"]?.jsonPrimitive?.longOrNull
                        val trafficText = tier["trafficBytes"]?.jsonPrimitive?.longOrNull
                        if (storageText != null && trafficText != null) {
                            Text(
                                tr("存储 ") + formatBytes(storageText) + " · " + tr("月流量 ") + formatBytes(trafficText),
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        if (price == "7.99") {
                            MemeText(
                                "¥$price / " + tr("月"),
                                "799",
                                MaterialTheme.typography.bodySmall,
                                MaterialTheme.colorScheme.onSurfaceVariant
                            ) { onMeme(it) }
                        } else {
                            Text(
                                "¥$price / " + tr("月"),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                    Button(onClick = {
                        scope.launch {
                            runCatching { CloudApi.createOrder(id, 1) }
                                .onSuccess {
                                    val orderId = it["id"]?.jsonPrimitive?.content
                                    if (orderId != null) payFor = orderId to price
                                }
                                .onFailure {
                                    android.widget.Toast.makeText(context, it.message ?: tr("创建订单失败"), android.widget.Toast.LENGTH_SHORT).show()
                                }
                            onChanged()
                        }
                    }) { Text(tr("去赞赏")) }
                }
            }
        }
        item {
            Spacer(Modifier.height(NekoSpace.lg))
            Text(tr("我的订单"), style = MaterialTheme.typography.titleMedium)
        }
        items((orders ?: JsonArray(emptyList())).toList()) { el ->
            val order = el as JsonObject
            val status = order["status"]?.jsonPrimitive?.content ?: ""
            Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                Column {
                    Text(order["id"]?.jsonPrimitive?.content ?: "")
                    Text(
                        (order["tier"]?.jsonPrimitive?.content ?: "") + " × " + (order["months"]?.jsonPrimitive?.content ?: "") + " " + tr("个月"),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Column(horizontalAlignment = Alignment.End) {
                    Text(orderStatusLabel(status), fontWeight = FontWeight.Medium)
                    if (status == "rejected") {
                        val reason = order["reject_reason"]?.jsonPrimitive?.content?.takeIf { it.isNotBlank() }
                        Text(
                            reason ?: tr("未填写原因，可联系管理员"),
                            style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.error
                        )
                    }
                    if (status == "pending") {
                        TextButton(onClick = { receiptFor = order["id"]!!.jsonPrimitive.content; receiptPicker.launch(arrayOf("image/*")) }) {
                            Text(tr("上传凭证"))
                        }
                    }
                }
            }
        }
    }

    val pay = payFor
    if (pay != null) {
        PaySheet(
            orderId = pay.first,
            price = pay.second,
            onUpload = {
                receiptFor = pay.first
                payFor = null
                receiptPicker.launch(arrayOf("image/*"))
            },
            onDismiss = { payFor = null }
        )
    }
}

@Composable
private fun RewardCodes() {
    Card(
        modifier = Modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)
    ) {
        Column(Modifier.padding(NekoSpace.md)) {
            Text(tr("扫码支付"), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(NekoSpace.sm))
            Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                listOf("wechat" to tr("微信"), "alipay" to tr("支付宝")).forEach { (kind, label) ->
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        AsyncImage(
                            model = "https://player.nekoh2o.top/reward/" + kind,
                            contentDescription = label,
                            contentScale = ContentScale.Fit,
                            modifier = Modifier.fillMaxWidth().height(150.dp)
                                .clip(RoundedCornerShape(NekoRadius.control))
                        )
                        Spacer(Modifier.height(NekoSpace.xs))
                        Text(label, style = MaterialTheme.typography.labelMedium)
                    }
                }
            }
            Spacer(Modifier.height(NekoSpace.xs))
            Text(
                tr("微信或支付宝扫码支付，付款后点「去赞赏」下单并上传截图。"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PaySheet(
    orderId: String,
    price: String,
    onUpload: () -> Unit,
    onDismiss: () -> Unit
) {
    NekoBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = NekoSolid.sheet
    ) {
        Column(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl).padding(bottom = NekoSpace.xl)) {
            Text(tr("扫码支付 ¥") + price, style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(NekoSpace.xs))
            Text(
                tr("微信或支付宝扫码支付，付款后点下面的按钮上传支付截图，核对通过会自动开通。"),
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
                Text(tr("我已完成支付，上传凭证"))
            }
            TextButton(onClick = onDismiss, modifier = Modifier.fillMaxWidth()) { Text(tr("稍后再说")) }
            Text(
                tr("订单号 ") + orderId,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}

private fun orderStatusLabel(status: String): String = when (status) {
    "pending" -> tr("待审核")
    "approved" -> tr("已开通")
    "rejected" -> tr("已驳回")
    else -> status
}

@Composable
private fun LoginGate(onLogin: (() -> Unit)?, modifier: Modifier = Modifier) {
    Box(modifier, contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(NekoSpace.xl)) {
            Icon(Icons.Outlined.CloudOff, contentDescription = null, modifier = Modifier.size(40.dp))
            Spacer(Modifier.height(NekoSpace.md))
            Text(tr("登录后使用云存储"), style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(NekoSpace.sm))
            Text(
                if (onLogin == null) tr("请先在「我的」页登录 NekoPlayer 账号。")
                else tr("上传文件、生成分享链接，在设备之间取用。"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center
            )
            if (onLogin != null) {
                Spacer(Modifier.height(NekoSpace.lg))
                Button(onClick = onLogin) { Text(tr("登录 NekoPlayer 账号")) }
            }
        }
    }
}

@Composable
private fun SklandGate(onBind: () -> Unit, modifier: Modifier = Modifier) {
    Box(modifier, contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(NekoSpace.xl)) {
            Icon(Icons.Outlined.Info, contentDescription = null, modifier = Modifier.size(40.dp))
            Spacer(Modifier.height(NekoSpace.md))
            Text(tr("云存储需要绑定森空岛账号"), style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(NekoSpace.sm))
            Text(
                tr("绑定后用于确认账号归属，不会读取你的游戏数据。"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(Modifier.height(NekoSpace.lg))
            Button(onClick = onBind) { Text(tr("去绑定")) }
        }
    }
}

@Composable
private fun SklandBindDialog(onDismiss: () -> Unit, onBound: () -> Unit) {
    var mode by remember { mutableStateOf("scan") }
    var sid by remember { mutableStateOf<String?>(null) }
    var url by remember { mutableStateOf<String?>(null) }
    var state by remember { mutableStateOf("loading") }
    var message by remember { mutableStateOf("") }

    var phone by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var showWeb by remember { mutableStateOf(false) }
    var countdown by remember { mutableStateOf(0) }
    var hint by remember { mutableStateOf("") }
    var failed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun startScan() {
        state = "loading"
        sid = null
        url = null
        scope.launch {
            runCatching { CloudApi.sklandStart() }
                .onSuccess {
                    sid = it["sid"]?.jsonPrimitive?.content
                    url = it["url"]?.jsonPrimitive?.content
                    state = "waiting"
                }
                .onFailure { state = "error"; message = it.message ?: "" }
        }
    }

    LaunchedEffect(mode) { if (mode == "scan" && sid == null) startScan() }

    LaunchedEffect(countdown) {
        if (countdown > 0) {
            delay(1000)
            countdown -= 1
        }
    }

    LaunchedEffect(sid) {
        val key = sid ?: return@LaunchedEffect
        while (true) {
            delay(2000)
            val res = runCatching { CloudApi.sklandPoll(key) }.getOrNull() ?: continue
            when (res["state"]?.jsonPrimitive?.content) {
                "waiting" -> state = "waiting"
                "scanned" -> state = "scanned"
                "ok" -> { state = "ok"; onBound(); return@LaunchedEffect }
                "expired" -> { state = "expired"; return@LaunchedEffect }
                "login_required" -> { state = "login_required"; return@LaunchedEffect }
            }
        }
    }

    fun requirePhone(): Boolean {
        if (phone.length != 11) {
            failed = true
            hint = tr("请输入 11 位手机号")
            return false
        }
        return true
    }

    NekoAlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NekoSolid.dialog,
        title = { Text(tr("绑定森空岛")) },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    FilterChipLike(selected = mode == "scan", label = tr("扫码"), modifier = Modifier.weight(1f)) { mode = "scan" }
                    FilterChipLike(selected = mode == "sms", label = tr("验证码"), modifier = Modifier.weight(1f)) { mode = "sms" }
                    FilterChipLike(selected = mode == "password", label = tr("密码"), modifier = Modifier.weight(1f)) { mode = "password" }
                }

                when (mode) {
                    "scan" -> {
                        var bitmap by remember(url) { mutableStateOf<Bitmap?>(null) }
                        LaunchedEffect(url) {
                            bitmap = url?.let {
                                withContext(kotlinx.coroutines.Dispatchers.Default) { qrBitmap(it) }
                            }
                        }
                        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                            val qr = bitmap
                            if (qr != null) {
                                Image(
                                    qr.asImageBitmap(),
                                    contentDescription = tr("二维码"),
                                    modifier = Modifier.size(190.dp),
                                    contentScale = ContentScale.Fit
                                )
                            } else {
                                CircularProgressIndicator(Modifier.size(36.dp))
                            }
                        }
                        Text(
                            when (state) {
                                "scanned" -> tr("已扫码，请在手机上确认")
                                "expired" -> tr("二维码已失效，点击重新生成")
                                "login_required" -> tr("请先在账户中心登录")
                                "error" -> message.ifBlank { tr("森空岛暂时不可用") }
                                else -> tr("打开森空岛 App 扫码")
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    else -> {
                        OutlinedTextField(
                            value = phone,
                            onValueChange = { phone = it.filter { ch -> ch.isDigit() }.take(11) },
                            label = { Text(tr("手机号")) },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                            modifier = Modifier.fillMaxWidth()
                        )
                        if (mode == "sms") {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                OutlinedTextField(
                                    value = code,
                                    onValueChange = { code = it.filter { ch -> ch.isDigit() }.take(6) },
                                    label = { Text(tr("验证码")) },
                                    singleLine = true,
                                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                    modifier = Modifier.weight(1f)
                                )
                                TextButton(
                                    enabled = !busy && countdown == 0,
                                    onClick = {
                                        if (!requirePhone()) return@TextButton
                                        busy = true
                                        failed = false
                                        scope.launch {
                                            runCatching { CloudApi.sklandSmsSend(phone) }
                                                .onSuccess {
                                                    hint = tr("验证码已发送")
                                                    countdown = 60
                                                }
                                                .onFailure {
                                                    failed = true
                                                    hint = it.message ?: tr("发送失败")
                                                }
                                            busy = false
                                        }
                                    }
                                ) { Text(if (countdown > 0) "$countdown s" else tr("发送")) }
                            }
                        } else {
                            OutlinedTextField(
                                value = password,
                                onValueChange = { password = it },
                                label = { Text(tr("密码")) },
                                singleLine = true,
                                visualTransformation = PasswordVisualTransformation(),
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                                modifier = Modifier.fillMaxWidth()
                            )
                        }
                        Text(
                            hint.ifBlank {
                                if (mode == "sms") tr("验证码会发送到该手机号，只用于换取凭证。")
                                else tr("密码只在内存中使用一次，服务器不会保存。")
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = if (failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Button(
                            enabled = !busy,
                            onClick = {
                                if (!requirePhone()) return@Button
                                busy = true
                                failed = false
                                scope.launch {
                                    val result = if (mode == "password") {
                                        runCatching { CloudApi.sklandPasswordVerify(phone, password) }
                                    } else {
                                        if (code.length < 4) {
                                            failed = true
                                            hint = tr("请输入验证码")
                                            busy = false
                                            return@launch
                                        }
                                        runCatching { CloudApi.sklandSmsVerify(phone, code) }
                                    }
                                    result.onSuccess { state = "ok"; onBound() }
                                        .onFailure {
                                            failed = true
                                            hint = it.message ?: tr("绑定失败")
                                        }
                                    busy = false
                                }
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) { Text(tr("绑定")) }
                    }
                }
            }
        },
        confirmButton = {
            Row {
                if (mode == "scan" && state == "expired") {
                    TextButton(onClick = { startScan() }) { Text(tr("重新生成")) }
                }
                TextButton(onClick = { showWeb = true }) { Text(tr("网页登录")) }
                TextButton(onClick = onDismiss) { Text(tr("关闭")) }
            }
        }
    )

    if (showWeb) {
        SklandWebLoginDialog(
            onDismiss = { showWeb = false },
            onBound = { showWeb = false; onBound() }
        )
    }
}

@Composable
private fun ShareDialog(item: JsonObject, onDismiss: () -> Unit, onShare: (String, Int) -> Unit) {
    var mode by remember { mutableStateOf("app") }
    var days by remember { mutableStateOf(7) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("分享") + " " + (item["name"]?.jsonPrimitive?.content ?: "")) },
        text = {
            Column {
                Text(tr("分享方式"), style = MaterialTheme.typography.labelMedium)
                Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChipLike(selected = mode == "app", label = tr("应用内（流量减半）")) { mode = "app" }
                    FilterChipLike(selected = mode == "direct", label = tr("直链（免登录）")) { mode = "direct" }
                }
                Spacer(Modifier.height(NekoSpace.md))
                Text(tr("有效期") + " $days " + tr("天"), style = MaterialTheme.typography.labelMedium)
                Spacer(Modifier.height(4.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(1, 7, 30).forEach { d -> FilterChipLike(selected = days == d, label = "$d " + tr("天")) { days = d } }
                }
            }
        },
        confirmButton = { Button(onClick = { onShare(mode, days) }) { Text(tr("生成链接")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

@Composable
private fun FilterChipLike(
    selected: Boolean,
    label: String,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    NekoChip(label = label, selected = selected, onClick = onClick, modifier = modifier)
}

// ---------- 工具 ----------
private fun queryNameAndSize(context: Context, uri: Uri): Pair<String, Long> {
    var name = uri.lastPathSegment ?: "file"
    var size = 0L
    runCatching {
        context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
            if (cursor.moveToFirst()) {
                if (nameIdx >= 0) name = cursor.getString(nameIdx) ?: name
                if (sizeIdx >= 0) size = cursor.getLong(sizeIdx)
            }
        }
    }
    if (size == 0L) {
        size = runCatching {
            context.contentResolver.openInputStream(uri)?.use { it.available().toLong() } ?: 0L
        }.getOrDefault(0L)
    }
    return name to size
}

private fun guessCategory(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
    "mp4", "mkv", "webm", "mov", "avi" -> "video"
    "jpg", "jpeg", "png", "gif", "webp", "heic" -> "image"
    "mp3", "flac", "m4a", "wav", "ogg", "aac" -> "audio"
    else -> "custom"
}

fun formatBytes(bytes: Long): String {
    if (bytes <= 0) return "0B"
    val units = arrayOf("B", "KB", "MB", "GB", "TB")
    var value = bytes.toDouble()
    var index = 0
    while (value >= 1024 && index < units.lastIndex) {
        value /= 1024
        index++
    }
    if (index == 0 || value >= 100) return String.format("%.0f%s", value, units[index])
    val text = String.format("%.2f", value).trimEnd('0').trimEnd('.')
    return "$text${units[index]}"
}

private fun formatDate(ms: Long): String {
    if (ms <= 0) return ""
    val fmt = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.getDefault())
    return fmt.format(java.util.Date(ms))
}

private fun qrBitmap(content: String, size: Int = 512): Bitmap {
    val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, size, size)
    val pixels = IntArray(size * size)
    for (y in 0 until size) {
        for (x in 0 until size) {
            pixels[y * size + x] = if (matrix[x, y]) 0xFF000000.toInt() else 0xFFFFFFFF.toInt()
        }
    }
    return Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).apply { setPixels(pixels, 0, size, 0, 0, size, size) }
}
