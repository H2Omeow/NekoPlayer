package top.nekoh2o.player.ui.screens.wallpaper

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.cloud.CategoryChoice
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.NewCategory
import top.nekoh2o.player.data.cloud.SharedCloudFile
import top.nekoh2o.player.data.cloud.cloudShareToken
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.data.wallpaper.Wallpaper
import top.nekoh2o.player.data.wallpaper.WallpaperKind
import top.nekoh2o.player.data.wallpaper.WallpaperLibrary
import top.nekoh2o.player.data.wallpaper.WallpaperSource
import top.nekoh2o.player.data.wallpaper.wallpaperError
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.screens.cloud.DialogChip
import top.nekoh2o.player.ui.screens.cloud.NewCategoryFields
import top.nekoh2o.player.ui.screens.cloud.newCategoryText
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

@Composable
private fun DialogBody(content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.md), content = content)

/** 从本机添加时，问要不要同时存到云端。 */
@Composable
internal fun AddWallpaperDialog(count: Int, onDismiss: () -> Unit, onAdd: (cloud: Boolean) -> Unit) {
    var cloud by remember { mutableStateOf(false) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("添加壁纸")) },
        text = {
            DialogBody {
                Text(tr("已选 {count} 个文件", "count" to count))
                Row(
                    Modifier.fillMaxWidth().toggleable(cloud, role = Role.Checkbox) { cloud = it }.padding(vertical = NekoSpace.sm),
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.md), verticalAlignment = Alignment.CenterVertically
                ) {
                    Checkbox(cloud, onCheckedChange = null)
                    Column {
                        Text(tr("同时存到云端"), style = MaterialTheme.typography.bodyLarge)
                        Text(tr("占用你的云存储空间，换设备也能用，还能分享给别人。"), style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { onAdd(cloud) }) { Text(tr("添加")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

/** 贴上别人给的链接。 */
@Composable
internal fun OpenWallpaperShareDialog(initial: String, onDismiss: () -> Unit, onOpen: (token: String) -> Unit) {
    var text by remember { mutableStateOf(initial) }
    var wrong by remember { mutableStateOf(false) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("打开分享")) },
        text = {
            OutlinedTextField(
                text, { text = it; wrong = false }, Modifier.fillMaxWidth(), maxLines = 3, isError = wrong,
                supportingText = { Text(if (wrong) tr("这不是 NekoPlayer 的分享链接") else tr("粘贴壁纸的分享链接")) }
            )
        },
        confirmButton = {
            TextButton(
                onClick = { cloudShareToken(text.trim())?.let(onOpen) ?: run { wrong = true } }, enabled = text.isNotBlank()
            ) { Text(tr("打开")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

private fun facts(wallpaper: Wallpaper, bytes: Long): String = listOfNotNull(
    if (wallpaper.width > 0) "${wallpaper.width} × ${wallpaper.height}" else null,
    if (wallpaper.video) wallpaperDuration(wallpaper.duration) else null,
    if (bytes > 0) formatBytes(bytes) else null
).joinToString(" · ")

/** 大图留多高：小屏幕里要给下面的文字和按钮留地方。 */
@Composable
private fun previewHeight(): Dp = (LocalConfiguration.current.screenHeightDp - 440).coerceIn(120, 320).dp

/** 别人分享来的，存之前看一眼。 */
@Composable
internal fun SharedWallpaperDialog(library: WallpaperLibrary, file: SharedCloudFile, onDismiss: () -> Unit, onDownload: (() -> Unit)? = null, onSave: () -> Unit) {
    val info = file.wallpaper ?: return
    val preview = remember(file) {
        Wallpaper(
            // 只用来取小图，不进壁纸库
            id = "share-${file.token}", source = WallpaperSource.CLOUD,
            kind = if (info.video) WallpaperKind.VIDEO else WallpaperKind.IMAGE,
            name = file.name.substringBeforeLast('.'), width = info.width, height = info.height, duration = info.duration,
            thumb = Wallpaper.sitePath(info.thumb)
        )
    }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("分享的壁纸")) },
        text = {
            DialogBody {
                if (preview.thumb.isNotEmpty()) {
                    WallpaperThumb(
                        library, preview,
                        Modifier.fillMaxWidth().height(previewHeight()).clip(RoundedCornerShape(NekoRadius.control)), ContentScale.Fit
                    )
                }
                Column {
                    Text(preview.title, style = MaterialTheme.typography.titleMedium)
                    Text(facts(preview, file.size), style = MaterialTheme.typography.bodySmall)
                }
                if (info.label.isNotEmpty()) Text(tr("分类：{name}", "name" to tr(info.label)), style = MaterialTheme.typography.bodySmall)
                Text(tr("存进我的壁纸库，不占你的云存储空间。用的时候才下载，会用你自己的下载额度。"))
                if (onDownload != null) OutlinedButton(onClick = onDownload) { Text(tr("只下载文件")) }
            }
        },
        confirmButton = { TextButton(onClick = onSave) { Text(tr("存进壁纸库")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

/** 一张壁纸的大图和能做的事。[onUpload] 存到云端，返回成功没有；[onLink] 拿到分享链接；提示由页面来说。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun WallpaperDialog(
    library: WallpaperLibrary,
    wallpaper: Wallpaper,
    onUpload: suspend (Wallpaper) -> Boolean,
    onLink: (link: String) -> Unit,
    onUnshared: () -> Unit,
    onDismiss: () -> Unit
) {
    val state by library.state.collectAsState()
    val cached by library.cache.items.collectAsState()
    val tasks by library.uploads.collectAsState()
    val scope = rememberCoroutineScope()
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var sharing by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf(false) }

    // 云端编号之类随时会变，每次都取最新的
    val entry = cached.firstOrNull { it.id == wallpaper.id }
    val now = state.mine.firstOrNull { it.id == wallpaper.id } ?: entry?.wallpaper ?: wallpaper
    val own = state.inMine(now.id)
    val using = now.id in state.current.values
    val uploading = library.uploading(now, tasks)
    val idle = !working && uploading == null

    fun run(block: suspend () -> Unit) {
        scope.launch {
            working = true
            error = null
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                error = wallpaperError(e)
            } finally {
                working = false
            }
        }
    }

    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(now.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        text = {
            DialogBody {
                val shape = Modifier.fillMaxWidth().height(previewHeight()).clip(RoundedCornerShape(NekoRadius.control))
                val still = entry?.still
                if (still == null) WallpaperThumb(library, now, shape, ContentScale.Fit)
                else AsyncImage(File(still), contentDescription = null, contentScale = ContentScale.Fit, modifier = shape)
                Column {
                    Text(facts(now, entry?.bytes ?: now.size), style = MaterialTheme.typography.bodySmall)
                    val where = when {
                        now.source == WallpaperSource.SITE -> null
                        now.fromShare -> tr("别人分享的，不占你的云存储空间")
                        now.shared -> tr("已存到云端，正在分享")
                        now.inCloud -> tr("已存到云端")
                        else -> tr("只存在本机")
                    }
                    if (where != null) Text(where, style = MaterialTheme.typography.bodySmall)
                    if (now.label.isNotEmpty()) Text(tr("分类：{name}", "name" to tr(now.label)), style = MaterialTheme.typography.bodySmall)
                    noteOf(now)?.let {
                        Text(newCategoryText(it), style = MaterialTheme.typography.bodySmall, color = if (it.refused) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                val progress = uploading ?: state.progress
                if (!idle && progress != null) LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                else if (!idle) LinearProgressIndicator(Modifier.fillMaxWidth())
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    val site = now.source == WallpaperSource.SITE
                    if (!own && site) OutlinedButton(onClick = { run { library.addToMine(now) } }) { Text(tr("加入我的壁纸库")) }
                    if (own && now.source == WallpaperSource.LOCAL && !now.inCloud && library.signedIn) {
                        OutlinedButton(onClick = { run { onUpload(now) } }, enabled = idle) { Text(tr("存到云端")) }
                    }
                    if (own && !site && !now.fromShare && library.signedIn) {
                        if (now.shared) {
                            OutlinedButton(onClick = { run { onLink(library.share(now)) } }, enabled = idle) { Text(tr("复制分享链接")) }
                            OutlinedButton(onClick = { sharing = true }, enabled = idle) { Text(tr("改分类")) }
                            OutlinedButton(onClick = { run { library.unshare(now); onUnshared() } }, enabled = idle) { Text(tr("取消分享")) }
                        } else {
                            OutlinedButton(onClick = { sharing = true }, enabled = idle) { Text(tr("分享")) }
                        }
                    }
                    if (own && site) {
                        TextButton(onClick = { run { library.removeFromMine(now) } }, enabled = idle) { Text(tr("移出我的壁纸库")) }
                    } else if (own) {
                        TextButton(onClick = { removing = true }, enabled = idle) { Text(tr("删除"), color = MaterialTheme.colorScheme.error) }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(
                onClick = { run { if (library.use(now)) onDismiss() else error = library.state.value.error } },
                enabled = !working && !using
            ) { Text(if (using) tr("正在使用") else tr("设为壁纸")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("关闭")) } }
    )
    if (sharing) {
        val labels by produceState<CloudApi.WallpaperLabels?>(null) { value = library.labels() }
        ShareWallpaperDialog(upload = !now.inCloud, size = entry?.bytes ?: now.size, labels, now, onDismiss = { sharing = false }) { label ->
            sharing = false
            run {
                if (now.inCloud || onUpload(now)) {
                    val latest = library.state.value.mine.first { it.id == now.id }
                    onLink(library.share(latest, label))
                }
            }
        }
    }
    if (removing) {
        NekoAlertDialog(
            onDismissRequest = { removing = false },
            title = { Text(tr("删除壁纸")) },
            text = {
                Text(
                    when {
                        now.fromShare -> tr("从你的壁纸库里去掉「{name}」，分享的人那份不受影响。", "name" to now.title)
                        now.inCloud -> tr("本机和云端的「{name}」都会删掉，删了找不回来。分享出去的链接会失效，别人存的也看不到了。", "name" to now.title)
                        else -> tr("确定删除「{name}」？只有本机这一份，删了找不回来。", "name" to now.title)
                    }
                )
            },
            confirmButton = {
                TextButton(onClick = {
                    removing = false
                    run { library.removeFromMine(now, cloud = now.inCloud); onDismiss() }
                }) { Text(tr("删除"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { removing = false }) { Text(tr("取消")) } }
        )
    }
}

private fun noteOf(wallpaper: Wallpaper): NewCategory? =
    wallpaper.newLabel.takeIf { it.isNotEmpty() }?.let { NewCategory(it, wallpaper.labelRefused, wallpaper.labelReason) }

/** 分享前说明对方存下来会怎样，顺便选分类。[upload] 是还没存到云端，要先传上去。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ShareWallpaperDialog(
    upload: Boolean, size: Long, labels: CloudApi.WallpaperLabels?, wallpaper: Wallpaper, onDismiss: () -> Unit, creating: Boolean = false,
    onShare: (CategoryChoice?) -> Unit
) {
    var choice by remember { mutableStateOf(CategoryChoice(wallpaper.labelId.toString())) }
    var fresh by remember { mutableStateOf(creating) }
    val quota = labels?.quota
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("分享壁纸")) },
        text = {
            DialogBody {
                Text(tr("对方存进壁纸库后，用的是你云端的同一份文件，不占对方的空间。你删掉它，对方那份也会没有。"))
                Text(tr("链接一直有效，可以随时取消分享。"))
                if (upload) Text(tr("要先存到云端，占用你的云存储空间 {size}。", "size" to formatBytes(size)))
                // 服务器还没有分类时不问
                if (labels != null) {
                    Text(tr("分类"), style = MaterialTheme.typography.labelLarge)
                    noteOf(wallpaper)?.let { Text(newCategoryText(it), style = MaterialTheme.typography.bodySmall) }
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                        (listOf(0 to tr("不分类")) + labels.items.map { it.first to tr(it.second) }).forEach { (id, name) ->
                            DialogChip(name, !fresh && choice.id == id.toString()) { choice = CategoryChoice(id.toString()); fresh = false }
                        }
                        if (quota != null) DialogChip(tr("新建分类"), fresh) { fresh = true }
                    }
                    if (fresh && quota != null) NewCategoryFields(choice, { choice = it }, quota, tr("审核通过后自动归过去，之前算不分类。"))
                }
            }
        },
        confirmButton = {
            // 还在等审核的，没改动就别动它
            val same = !fresh && noteOf(wallpaper)?.refused == false && choice.id == wallpaper.labelId.toString()
            TextButton(
                onClick = { onShare(if (labels == null || same) null else if (fresh) CategoryChoice(newName = choice.newName.trim()) else CategoryChoice(choice.id)) },
                enabled = !fresh || (quota != null && quota.left > 0 && choice.newName.isNotBlank())
            ) { Text(if (upload) tr("存到云端并复制链接") else tr("复制链接")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}
