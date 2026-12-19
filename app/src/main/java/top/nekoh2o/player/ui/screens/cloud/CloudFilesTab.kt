package top.nekoh2o.player.ui.screens.cloud

import top.nekoh2o.player.data.cloud.CloudTier
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SelectAll
import androidx.compose.material.icons.outlined.CloudUpload
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import top.nekoh2o.player.data.cloud.CloudFile
import top.nekoh2o.player.data.cloud.CloudState
import top.nekoh2o.player.data.cloud.cloudDate
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.theme.NekoSpace

internal enum class CloudSort(private val raw: String) {
    NEWEST("最新上传"), NAME("名称"), LARGEST("从大到小");

    val label: String get() = tr(raw)
}

private val CATEGORIES = listOf("" to "全部", "audio" to "音乐", "video" to "视频", "image" to "图片", "custom" to "其他")

internal fun filterFiles(files: List<CloudFile>, query: String, category: String, sort: CloudSort): List<CloudFile> =
    files.filter { (category.isEmpty() || it.category == category) && it.name.contains(query.trim(), ignoreCase = true) }
        .let { rows ->
            when (sort) {
                CloudSort.NEWEST -> rows.sortedByDescending { it.createdAt }
                CloudSort.NAME -> rows.sortedBy { it.name.lowercase() }
                CloudSort.LARGEST -> rows.sortedByDescending { it.size }
            }
        }

internal class FileActions(
    val upload: () -> Unit,
    val download: (List<CloudFile>) -> Unit,
    val delete: (List<CloudFile>) -> Unit,
    val share: (CloudFile) -> Unit,
    val rename: (CloudFile) -> Unit,
    val quota: () -> Unit,
    val meme: (String) -> Unit
)

@Composable
internal fun CloudFilesContent(files: List<CloudFile>, state: CloudState?, actions: FileActions) {
    if (files.isEmpty()) {
        EmptyState(
            Icons.Outlined.CloudUpload, tr("还没有上传任何文件"),
            description = state?.tier?.let(::fileLimitText),
            action = { Button(onClick = actions.upload) { Text(tr("上传文件")) } }
        )
        return
    }
    var query by rememberSaveable { mutableStateOf("") }
    var category by rememberSaveable { mutableStateOf("") }
    var sort by rememberSaveable { mutableStateOf(CloudSort.NEWEST) }
    var selected by remember { mutableStateOf<Set<String>?>(null) }
    val rows = remember(files, query, category, sort) { filterFiles(files, query, category, sort) }
    val picked = selected

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PageContentPadding, verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        if (state != null) item {
            CloudCard(Modifier.padding(top = NekoSpace.sm)) {
                Column(
                    Modifier.clickable(onClick = actions.quota).padding(NekoSpace.lg),
                    verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
                ) {
                    CloudMeterBar(tr("存储空间"), state.storage, actions.meme)
                    CloudMeterBar(tr("5 小时下载额度"), state.five, actions.meme)
                }
            }
        }
        item {
            if (picked != null) SelectionBar(files.filter { it.id in picked }, actions, onAll = { selected = picked + rows.map { it.id } }) { selected = null }
            else FilterBar(query, { query = it }, category, { category = it }, sort) { sort = it }
        }
        if (rows.isEmpty()) item {
            Box(Modifier.fillMaxWidth().padding(NekoSpace.xxl), contentAlignment = Alignment.Center) { Text(tr("没有符合条件的文件")) }
        }
        items(rows, key = { it.id }) { file ->
            FileRow(
                file, picked?.contains(file.id), actions,
                onToggle = {
                    val current = picked.orEmpty()
                    selected = (if (file.id in current) current - file.id else current + file.id).ifEmpty { null }
                }
            )
        }
    }
}

@Composable
private fun FilterBar(
    query: String, onQuery: (String) -> Unit, category: String, onCategory: (String) -> Unit, sort: CloudSort, onSort: (CloudSort) -> Unit
) = Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
    var menu by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedTextField(
            query, onQuery, Modifier.weight(1f), singleLine = true,
            placeholder = { Text(tr("搜索文件名")) },
            leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) }
        )
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.AutoMirrored.Filled.Sort, tr("排序")) }
            DropdownMenu(menu, onDismissRequest = { menu = false }) {
                CloudSort.entries.forEach {
                    DropdownMenuItem(
                        text = { Text(it.label, color = if (it == sort) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface) },
                        onClick = { onSort(it); menu = false }
                    )
                }
            }
        }
    }
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        CATEGORIES.forEach { (id, label) -> NekoChip(tr(label), category == id, { onCategory(id) }) }
    }
}

@Composable
private fun SelectionBar(files: List<CloudFile>, actions: FileActions, onAll: () -> Unit, onClose: () -> Unit) =
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onClose) { Icon(Icons.Filled.Close, tr("取消")) }
        Text(
            tr("已选 {count} 个，{size}", "count" to files.size, "size" to formatBytes(files.sumOf { it.size })),
            Modifier.weight(1f), style = MaterialTheme.typography.titleSmall
        )
        IconButton(onClick = onAll) { Icon(Icons.Filled.SelectAll, tr("全选")) }
        IconButton(onClick = { actions.download(files); onClose() }) { Icon(Icons.Outlined.Download, tr("下载")) }
        IconButton(onClick = { actions.delete(files) }) { Icon(Icons.Outlined.Delete, tr("删除")) }
    }

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FileRow(file: CloudFile, selected: Boolean?, actions: FileActions, onToggle: () -> Unit) = CloudCard {
    var menu by remember { mutableStateOf(false) }
    Row(
        Modifier
            .combinedClickable(onLongClick = onToggle, onClick = { if (selected != null) onToggle() else menu = true })
            .padding(start = NekoSpace.lg, end = NekoSpace.xs, top = NekoSpace.sm, bottom = NekoSpace.sm),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            when (file.category) {
                "audio" -> Icons.Outlined.MusicNote
                "video" -> Icons.Outlined.Movie
                "image" -> Icons.Outlined.Image
                else -> Icons.AutoMirrored.Outlined.InsertDriveFile
            },
            contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Column(Modifier.weight(1f).padding(start = NekoSpace.md)) {
            Text(file.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
            Text(
                formatBytes(file.size) + " · " + cloudDate(file.createdAt),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        if (selected != null) {
            Checkbox(selected, onCheckedChange = { onToggle() })
        } else {
            IconButton(onClick = { actions.download(listOf(file)) }) { Icon(Icons.Outlined.Download, tr("下载")) }
            Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, tr("更多")) }
                DropdownMenu(menu, onDismissRequest = { menu = false }) {
                    listOf<Pair<String, () -> Unit>>(
                        tr("下载") to { actions.download(listOf(file)) },
                        tr("分享") to { actions.share(file) },
                        tr("重命名") to { actions.rename(file) },
                        tr("多选") to onToggle,
                        tr("删除") to { actions.delete(listOf(file)) }
                    ).forEach { (label, action) -> DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; action() }) }
                }
            }
        }
    }
}

/** 上传前的说明，数字按服务器后台的设置来。 */
internal fun fileLimitText(tier: CloudTier): String? {
    if (!tier.free) return tr("文件数量和大小都不限")
    val limits = tier.fileLimits ?: return null
    fun size(bytes: Long) = if (bytes > 0) formatBytes(bytes) else tr("不限")
    return when {
        limits.all { it == 0L } -> tr("单个文件大小不限")
        limits.distinct().size == 1 -> tr("每个文件最多 {size}", "size" to size(limits[0]))
        else -> tr(
            "视频最多 {video}，图片 {image}，音乐 {audio}，自定义文件 {custom}",
            "video" to size(limits[0]), "image" to size(limits[1]), "audio" to size(limits[2]), "custom" to size(limits[3])
        )
    }
}
