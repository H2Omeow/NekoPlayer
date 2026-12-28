package top.nekoh2o.player.ui.local

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.outlined.CloudDownload
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.documentfile.provider.DocumentFile
import top.nekoh2o.player.data.local.LocalFile
import top.nekoh2o.player.data.local.LocalFolder
import top.nekoh2o.player.data.local.LocalLibraryState
import top.nekoh2o.player.data.local.LocalMedia
import top.nekoh2o.player.data.local.MediaAccess
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoSpace

/** 本地媒体的弹窗、权限和选文件夹，放在最上层，哪个页面都能叫出来。 */
@Composable
fun LocalMediaHost(model: LocalMediaModel, toast: (String) -> Unit) {
    val context = LocalContext.current
    val ask by model.ask.collectAsState()
    var denied by rememberSaveable { mutableStateOf(false) }

    val folders = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) model.scanFolder(keepFolder(context, uri))
    }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (MediaAccess.of(context).any) model.scanDisk() else denied = true
    }
    fun pickFolder() {
        try {
            folders.launch(null)
        } catch (_: ActivityNotFoundException) {
            toast(tr("这台手机没有选择文件夹的界面，请用全盘扫描。"))
        }
    }

    when (val now = ask) {
        LocalAsk.Folder -> LaunchedEffect(Unit) {
            model.answered()
            pickFolder()
        }
        is LocalAsk.Disk ->
            if (!now.again && MediaAccess.of(context).any) LaunchedEffect(Unit) {
                model.answered()
                model.scanDisk()
            } else PermissionDialog(
                onContinue = {
                    model.answered()
                    permissions.launch(MediaAccess.permissions().toTypedArray())
                },
                onDismiss = model::answered
            )
        is LocalAsk.Missing -> {
            val library = model.state.collectAsState().value.library
            MissingDialog(
                songs = now.songs,
                scannedBefore = library.hasSources,
                onFolder = { model.ask(LocalAsk.Folder) },
                onDisk = { model.ask(LocalAsk.Disk()) },
                onRescan = { model.answered(); model.rescan() },
                onCloud = { model.answered(); model.fetch(now.songs) },
                onDismiss = model::answered
            )
        }
        is LocalAsk.Info -> InfoDialog(now.song, model.fileOf(now.song), model::answered)
        LocalAsk.Sources -> SourcesDialog(
            library = model.state.collectAsState().value.library,
            onRemove = { dropFolder(context, model, it) },
            onDismiss = model::answered
        )
        null -> Unit
    }
    if (denied) DeniedDialog(
        onFolder = { denied = false; pickFolder() },
        onSettings = {
            denied = false
            context.startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
            )
        },
        onDismiss = { denied = false }
    )
}

/** 记住这个文件夹的读取许可，重启后还能扫描。 */
private fun keepFolder(context: Context, uri: Uri): LocalFolder {
    runCatching { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    val id = runCatching { DocumentsContract.getTreeDocumentId(uri) }.getOrDefault("")
    val name = runCatching { DocumentFile.fromTreeUri(context, uri)?.name }.getOrNull()
    return LocalFolder(uri.toString(), name ?: id.substringAfterLast('/').substringAfterLast(':'), "${uri.authority}/$id")
}

private fun dropFolder(context: Context, model: LocalMediaModel, folder: LocalFolder) {
    model.removeSource(folder)
    if (folder.isDisk) return
    // 下载文件夹也可能是它，那边要写入，许可不能一起收回
    val uri = Uri.parse(folder.uri)
    val writing = context.contentResolver.persistedUriPermissions.any { it.uri == uri && it.isWritePermission }
    if (!writing) runCatching {
        context.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
}

/** 先说清楚要什么权限、拿来做什么，再让系统去问。 */
@Composable
internal fun PermissionDialog(onContinue: () -> Unit, onDismiss: () -> Unit, sdk: Int = Build.VERSION.SDK_INT) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(tr("需要读取音乐和视频")) },
    text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            Text(tr("用来找出这台手机上的音乐和视频，并播放它们。文件留在原来的位置，不会自动上传。"))
            Text(
                if (sdk >= Build.VERSION_CODES.TIRAMISU) tr("系统会分开问音乐和视频，可以只允许一种。")
                else tr("系统会问要不要允许访问存储空间，NekoPlayer 只读里面的音乐和视频。"),
                style = MaterialTheme.typography.bodySmall
            )
            if (sdk >= Build.VERSION_CODES.Q) Text(
                tr("还包括视频里的拍摄地点：少了它，文件内容会变，就对不上别的设备上的同一个视频。地点不会显示出来，只有你把视频传到云存储时才跟着文件走。"),
                style = MaterialTheme.typography.bodySmall
            )
        }
    },
    confirmButton = { TextButton(onClick = onContinue) { Text(tr("继续")) } },
    dismissButton = { Quiet(tr("取消"), onDismiss) }
)

@Composable
internal fun DeniedDialog(onFolder: () -> Unit, onSettings: () -> Unit, onDismiss: () -> Unit) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(tr("没有权限，不能全盘扫描")) },
    text = { Text(tr("可以在系统设置里允许 NekoPlayer 读取音乐和视频，或者只选一个文件夹来扫描，那样不需要权限。")) },
    confirmButton = { TextButton(onClick = onFolder) { Text(tr("选择文件夹")) } },
    dismissButton = {
        Quiet(tr("取消"), onDismiss)
        Quiet(tr("去设置"), onSettings)
    }
)

@Composable
private fun Quiet(label: String, onClick: () -> Unit) =
    TextButton(onClick = onClick, colors = NekoDefaults.textButtonColors()) { Text(label) }

/** 歌单里有歌不在这台手机上：问要不要扫描。 */
@Composable
internal fun MissingDialog(
    songs: List<Song>,
    scannedBefore: Boolean,
    onFolder: () -> Unit,
    onDisk: () -> Unit,
    onRescan: () -> Unit,
    onCloud: () -> Unit,
    onDismiss: () -> Unit
) {
    val cloud = songs.count { it.local?.cloudId?.isNotEmpty() == true }
    val small = MaterialTheme.typography.bodySmall
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("有 {count} 首本地歌曲不在这台手机上", "count" to songs.size)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(tr("你的歌单里有别的设备上的本地歌曲。要扫描这台手机，找找有没有同样的文件吗？"))
                Text(tr("按文件内容核对，改过名字也认得出。找不到的歌播放时会跳过。"), style = small)
                Column(Modifier.padding(vertical = NekoSpace.xs)) {
                    songs.take(5).forEach { song ->
                        Text(
                            listOf(song.nm, song.ar).filter { it.isNotBlank() }.joinToString(" · "),
                            maxLines = 1, overflow = TextOverflow.Ellipsis
                        )
                    }
                    if (songs.size > 5) Text(tr("等 {count} 首", "count" to songs.size), style = small)
                }
                if (cloud > 0) OutlinedButton(onClick = onCloud, colors = NekoDefaults.outlinedButtonColors()) {
                    Icon(Icons.Outlined.CloudDownload, null, Modifier.padding(end = NekoSpace.xs).size(18.dp))
                    Text(tr("从云存储下载其中 {count} 首", "count" to cloud))
                }
            }
        },
        confirmButton = {
            if (scannedBefore) TextButton(onClick = onRescan) { Text(tr("重新扫描")) }
            else TextButton(onClick = onDisk) { Text(tr("全盘扫描")) }
        },
        dismissButton = {
            Quiet(tr("以后再说"), onDismiss)
            Quiet(tr("选择文件夹"), onFolder)
        }
    )
}

/** 文件信息；这台手机上没有文件时 [file] 是 null。 */
@Composable
internal fun InfoDialog(song: Song, file: LocalFile?, onDismiss: () -> Unit) {
    val media = file?.media ?: song.local ?: LocalMedia()
    val rows = listOf(
        tr("文件名") to media.name,
        tr("歌手") to (file?.artist ?: song.ar),
        tr("专辑") to media.album,
        tr("音质") to media.quality,
        tr("格式") to media.format,
        tr("时长") to media.clock,
        tr("大小") to media.sizeText,
        tr("位置") to (file?.place ?: tr("不在这台手机上")),
        tr("云存储") to if (media.cloudId.isEmpty()) tr("没有上传") else tr("已上传")
    )
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("文件信息")) },
        text = {
            SelectionContainer {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    rows.forEach { (label, value) ->
                        Row {
                            Text(label, Modifier.width(72.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(value.ifBlank { tr("未知") }, Modifier.weight(1f))
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(tr("关闭")) } }
    )
}

/** 管理扫描哪些地方。 */
@Composable
internal fun SourcesDialog(library: LocalLibraryState, onRemove: (LocalFolder) -> Unit, onDismiss: () -> Unit) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(tr("扫描位置")) },
    text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            Text(
                tr("去掉以后，里面的文件会从本地媒体里拿掉，歌单里的也要重新扫描才能放。文件本身不会动。"),
                style = MaterialTheme.typography.bodySmall
            )
            if (!library.hasSources) Text(tr("还没有选过扫描位置。"))
            (listOfNotNull(LocalFolder(LocalFolder.DISK).takeIf { library.wholeDisk }) + library.folders).forEach { folder ->
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (folder.isDisk) Icons.Outlined.PhoneAndroid else Icons.Outlined.Folder, contentDescription = null)
                    Text(
                        if (folder.isDisk) tr("全盘") else folder.name,
                        Modifier.weight(1f).padding(horizontal = NekoSpace.md), maxLines = 2, overflow = TextOverflow.Ellipsis
                    )
                    IconButton(onClick = { onRemove(folder) }, enabled = !library.scanning) {
                        Icon(Icons.Filled.Close, contentDescription = tr("去掉"))
                    }
                }
            }
        }
    },
    confirmButton = { TextButton(onClick = onDismiss) { Text(tr("关闭")) } }
)
