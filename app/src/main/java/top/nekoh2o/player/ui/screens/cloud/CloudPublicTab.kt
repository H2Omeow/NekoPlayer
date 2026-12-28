package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.cloud.CategoryChoice
import top.nekoh2o.player.data.cloud.CloudFile
import top.nekoh2o.player.data.cloud.MyPublic
import top.nekoh2o.player.data.cloud.MyPublicFile
import top.nekoh2o.player.data.cloud.NewCategory
import top.nekoh2o.player.data.cloud.PublicBrowser
import top.nekoh2o.player.data.cloud.PublicFile
import top.nekoh2o.player.data.cloud.PublicTag
import top.nekoh2o.player.data.cloud.cloudDate
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.components.StatusBadge
import top.nekoh2o.player.ui.theme.NekoSpace

/** 能不能下载和转存。 */
internal enum class PublicAccess { SIGNED_OUT, NEED_SKLAND, READY }

internal class PublicActions(
    val download: (PublicFile) -> Unit = {},
    val save: (PublicFile) -> Unit = {},
    val report: (PublicFile) -> Unit = {},
    val unpublish: (PublicFile) -> Unit = {},
    /** 从自己的文件里挑一个公开。 */
    val publish: () -> Unit = {},
    /** 看我公开的。 */
    val mine: () -> Unit = {},
    /** 去登录或绑定。 */
    val unlock: () -> Unit = {}
)

/** 公开文件库：不登录也能看，下载和转存要登录。 */
@Composable
internal fun CloudPublicContent(browser: PublicBrowser, tags: List<PublicTag>, access: PublicAccess, actions: PublicActions) {
    val query = browser.query
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PageContentPadding, verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        item {
            when (access) {
                PublicAccess.READY -> Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    Button(onClick = actions.publish) { Text(tr("公开我的文件")) }
                    TextButton(onClick = actions.mine) { Text(tr("我公开的")) }
                }
                PublicAccess.SIGNED_OUT -> InlineNotice(tr("登录后可以下载、转存，也能公开自己的文件。")) {
                    TextButton(onClick = actions.unlock) { Text(tr("登录")) }
                }
                PublicAccess.NEED_SKLAND -> InlineNotice(tr("绑定森空岛账号后可以下载、转存，也能公开自己的文件。")) {
                    TextButton(onClick = actions.unlock) { Text(tr("去绑定")) }
                }
            }
        }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
                SearchRow(query.text, { browser.change(query.copy(text = it)) }, query.hot) { browser.change(query.copy(hot = it)) }
                if (tags.isNotEmpty()) TagFilter(tags, query.tag) { browser.change(query.copy(tag = it)) }
            }
        }
        val error = browser.error
        when {
            browser.items.isNotEmpty() -> items(browser.items, key = { it.id }) { PublicRow(it, actions) }
            error != null -> item {
                EmptyState(
                    Icons.Outlined.CloudOff, tr("加载失败"), description = error,
                    action = { OutlinedButton(onClick = { browser.refresh() }) { Text(tr("重试")) } }
                )
            }
            browser.loading || !browser.loaded -> Unit
            query.tag.isNotEmpty() || query.text.isNotBlank() -> item { EmptyState(Icons.Filled.Search, tr("没有符合条件的文件")) }
            else -> item { EmptyState(Icons.Outlined.Public, tr("还没有人公开文件"), description = tr("把你的文件公开出来，大家都能下载。")) }
        }
        if (browser.items.isNotEmpty() && error != null) item {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { TextButton(onClick = browser::more) { Text(tr("加载失败，点这里重试")) } }
        } else if (browser.loading || browser.hasMore) item(key = "more") {
            // 滑到底才会出现在屏幕上，出现了就接着加载
            LaunchedEffect(browser.items, browser.loading) { browser.more() }
            Box(Modifier.fillMaxWidth().padding(NekoSpace.lg), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        }
    }
}

@Composable
private fun SearchRow(text: String, onText: (String) -> Unit, hot: Boolean, onHot: (Boolean) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        OutlinedTextField(
            text, onText, Modifier.weight(1f), singleLine = true,
            placeholder = { Text(tr("搜索文件名")) },
            leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) }
        )
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.AutoMirrored.Filled.Sort, tr("排序")) }
            DropdownMenu(menu, onDismissRequest = { menu = false }) {
                listOf(false to tr("最新公开"), true to tr("下载最多")).forEach { (value, label) ->
                    DropdownMenuItem(
                        text = { Text(label, color = if (value == hot) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface) },
                        onClick = { onHot(value); menu = false }
                    )
                }
            }
        }
    }
}

/** 两行标签：大类，和选中的大类下面的小类。 */
@Composable
private fun TagFilter(tags: List<PublicTag>, selected: String, onSelect: (String) -> Unit) {
    val group = tags.firstOrNull { tag -> tag.id == selected || tag.children.any { it.id == selected } }
    TagRow {
        NekoChip(tr("全部"), group == null, { onSelect("") })
        tags.forEach { tag -> NekoChip(tr(tag.name), tag == group, { onSelect(tag.id) }) }
    }
    if (group != null && group.children.isNotEmpty()) TagRow {
        NekoChip(tr("全部{name}", "name" to tr(group.name)), selected == group.id, { onSelect(group.id) })
        group.children.forEach { tag -> NekoChip(tr(tag.name), tag.id == selected, { onSelect(tag.id) }) }
    }
}

@Composable
private fun TagRow(content: @Composable () -> Unit) =
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) { content() }

/** 类型：有扩展名就写扩展名，没有时写大概是什么。 */
internal fun fileKind(name: String, category: String): String =
    name.substringAfterLast('.', "").takeIf { it.length in 1..5 && it.all(Char::isLetterOrDigit) }?.uppercase()
        ?: tr(CATEGORIES.firstOrNull { it.first == category }?.second ?: "其他")

@Composable
private fun PublicRow(file: PublicFile, actions: PublicActions) = CloudCard {
    var menu by remember { mutableStateOf(false) }
    Row(
        Modifier.clickable { menu = true }.padding(start = NekoSpace.lg, end = NekoSpace.xs, top = NekoSpace.sm, bottom = NekoSpace.sm),
        verticalAlignment = Alignment.CenterVertically
    ) {
        FileThumb(file.name, file.category, file.thumb)
        Column(Modifier.weight(1f).padding(start = NekoSpace.md), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm), verticalAlignment = Alignment.CenterVertically) {
                Text(file.name, Modifier.weight(1f, fill = false), maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                if (file.mine) StatusBadge(tr("我的"), MaterialTheme.colorScheme.primary)
                else if (file.saved) StatusBadge(tr("已转存"), MaterialTheme.colorScheme.primary)
            }
            Small(tr("{name} 分享", "name" to file.owner) + " · " + file.tagLabel)
            Small(
                listOf(fileKind(file.name, file.category), formatBytes(file.size), tr("{count} 人下载过", "count" to file.downloads), cloudDate(file.publishedAt))
                    .joinToString(" · ")
            )
        }
        IconButton(onClick = { actions.download(file) }) { Icon(Icons.Outlined.Download, tr("下载")) }
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, tr("更多")) }
            Menu(
                menu, { menu = false },
                listOfNotNull(
                    tr("下载") to { actions.download(file) },
                    if (file.mine || file.saved) null else tr("转存到我的云存储") to { actions.save(file) },
                    if (file.mine) tr("取消公开") to { actions.unpublish(file) } else tr("举报") to { actions.report(file) }
                )
            )
        }
    }
}

@Composable
private fun Small(text: String) =
    Text(text, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
internal fun Menu(open: Boolean, onClose: () -> Unit, items: List<Pair<String, () -> Unit>>) = DropdownMenu(open, onDismissRequest = onClose) {
    items.forEach { (label, action) -> DropdownMenuItem(text = { Text(label) }, onClick = { onClose(); action() }) }
}

/** 我公开的，放在「分享」页最上面。 */
@Composable
internal fun CloudMyPublicContent(
    mine: MyPublic, onPublish: () -> Unit, onTag: (MyPublicFile) -> Unit, onUnpublish: (PublicFile) -> Unit
) = Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
    SectionHeader(tr("我公开的"), actionLabel = if (mine.banned) null else tr("公开我的文件"), onAction = onPublish)
    if (mine.banned) InlineNotice(bannedText(mine), error = true)
    if (mine.items.isEmpty()) Small(tr("公开的文件会列在这里，随时可以取消。"))
    mine.items.forEach { item ->
        var menu by remember { mutableStateOf(false) }
        CloudCard {
            Row(
                Modifier.padding(start = NekoSpace.lg, end = NekoSpace.xs, top = NekoSpace.sm, bottom = NekoSpace.sm),
                verticalAlignment = Alignment.CenterVertically
            ) {
                FileThumb(item.file.name, item.file.category, item.file.thumb)
                Column(Modifier.weight(1f).padding(horizontal = NekoSpace.md), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(item.file.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                    if (item.down) Text(
                        if (item.reason.isEmpty()) tr("被管理员下架了，原文件还在你的云存储里。")
                        else tr("被管理员下架了：{reason}。原文件还在你的云存储里。", "reason" to item.reason),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error
                    ) else Small(
                        listOf(
                            item.file.tagLabel, tr("{count} 人下载过", "count" to item.file.downloads), tr("{count} 人转存", "count" to item.saves)
                        ).joinToString(" · ")
                    )
                    if (!item.down) item.newTag?.let { note ->
                        Text(
                            newCategoryText(note), style = MaterialTheme.typography.bodySmall,
                            color = if (note.refused) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
                if (!item.down) Box {
                    IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, tr("更多")) }
                    Menu(menu, { menu = false }, listOf(tr("换标签") to { onTag(item) }, tr("取消公开") to { onUnpublish(item.file) }))
                }
            }
        }
    }
}

internal fun bannedText(mine: MyPublic): String =
    if (mine.banReason.isEmpty()) tr("你暂时不能公开文件") else tr("你暂时不能公开文件：{reason}", "reason" to mine.banReason)

/** 从自己的文件里挑一个公开；转存来的和已经公开的不列。 */
@Composable
internal fun PickPublicDialog(files: List<CloudFile>, onDismiss: () -> Unit, onUpload: () -> Unit, onPick: (CloudFile) -> Unit) {
    val choices = remember(files) { files.filter { it.publicId.isEmpty() && it.savedFrom.isEmpty() } }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("选一个文件公开")) },
        text = {
            if (choices.isEmpty()) Text(tr("没有可以公开的文件，先上传一个吧。"))
            else LazyColumn(Modifier.heightIn(max = 360.dp)) {
                items(choices, key = { it.id }) { file ->
                    Row(
                        Modifier.fillMaxWidth().clickable { onPick(file) }.padding(vertical = NekoSpace.sm),
                        horizontalArrangement = Arrangement.spacedBy(NekoSpace.md), verticalAlignment = Alignment.CenterVertically
                    ) {
                        FileThumb(file.name, file.category, file.thumb)
                        Column {
                            Text(file.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                            Small(formatBytes(file.size) + " · " + cloudDate(file.createdAt))
                        }
                    }
                }
            }
        },
        confirmButton = {
            if (choices.isEmpty()) TextButton(onClick = onUpload) { Text(tr("上传文件")) }
            else TextButton(onClick = onDismiss) { Text(tr("取消")) }
        },
        dismissButton = if (choices.isEmpty()) ({ TextButton(onClick = onDismiss) { Text(tr("取消")) } }) else null
    )
}

/** 选好标签才能公开；[current] 是已经公开的文件现在的标签，这时只是换标签。[note] 是它之前新建、还没有结果的分类。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun PublishDialog(
    name: String, mine: MyPublic, current: String, onDismiss: () -> Unit, note: NewCategory? = null, creating: Boolean = false, onPublish: (CategoryChoice) -> Unit
) {
    var choice by remember { mutableStateOf(CategoryChoice(current)) }
    var fresh by remember { mutableStateOf(creating) }
    var group by remember { mutableStateOf(mine.tags.firstOrNull { tag -> tag.id == current || tag.children.any { it.id == current } }) }
    val quota = mine.newTag
    val full = current.isEmpty() && mine.left == 0
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (current.isEmpty()) tr("公开到文件库") else tr("换标签")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(name, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                note?.let { Text(newCategoryText(it), style = MaterialTheme.typography.bodySmall) }
                if (current.isEmpty()) {
                    Text(tr("所有人都能看到你的名字和这个文件，下载用对方自己的额度。随时可以取消，取消后别人转存的也会一起消失。"), style = MaterialTheme.typography.bodySmall)
                    rewardText(mine)?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                }
                // 分类很多，一次全列出来要翻两屏：先选大类，再选它下面的小类
                FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    mine.tags.forEach { tag ->
                        DialogChip(tr(tag.name), !fresh && group == tag) {
                            if (fresh || group != tag) choice = CategoryChoice(if (tag.children.isEmpty()) tag.id else "")
                            group = tag
                            fresh = false
                        }
                    }
                }
                group?.takeIf { !fresh && it.children.isNotEmpty() }?.let { open ->
                    Text(tr(open.name), Modifier.padding(top = NekoSpace.xs), style = MaterialTheme.typography.labelLarge)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                        open.children.forEach { DialogChip(tr(it.name), choice.id == it.id) { choice = CategoryChoice(it.id) } }
                    }
                }
                if (quota != null) {
                    DialogChip(tr("新建分类"), fresh) { fresh = true }
                    if (fresh) NewCategoryFields(
                        choice, { choice = it }, quota, tr("审核前先放在「其他」，通过后自动归过去。"), mine.tags.filter { it.children.isNotEmpty() }
                    )
                }
                if (current.isEmpty() && mine.left >= 0) Text(
                    if (full) tr("今天公开的文件已经到上限了，明天再来") else tr("今天还能公开 {count} 个", "count" to mine.left),
                    style = MaterialTheme.typography.bodySmall,
                    color = if (full) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        },
        confirmButton = {
            val chosen = if (fresh) quota != null && quota.left > 0 && choice.newName.isNotBlank()
                else choice.id.isNotEmpty() && (choice.id != current || note != null)
            TextButton(onClick = { onPublish(if (fresh) choice.copy(id = "", newName = choice.newName.trim()) else CategoryChoice(choice.id)) }, enabled = chosen && !full) {
                Text(if (current.isEmpty()) tr("公开") else tr("保存"))
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

internal fun rewardText(mine: MyPublic): String? = when {
    mine.rewardDownloads <= 0 -> null
    mine.rewardKind == "week" -> tr("有 {count} 个人下载过，就送你一张每周重置卡。", "count" to mine.rewardDownloads)
    else -> tr("有 {count} 个人下载过，就送你一张 5 小时重置卡。", "count" to mine.rewardDownloads)
}

private val REPORT_REASONS = listOf(
    "malware" to "病毒或恶意软件", "copyright" to "侵权", "illegal" to "违法违规", "tag" to "标签不对", "other" to "其他"
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ReportDialog(file: PublicFile, onDismiss: () -> Unit, onReport: (reason: String, note: String) -> Unit) {
    var reason by remember { mutableStateOf("") }
    var note by remember { mutableStateOf("") }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("举报这个文件")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(file.name, maxLines = 2, overflow = TextOverflow.Ellipsis)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    REPORT_REASONS.forEach { (id, label) -> DialogChip(tr(label), reason == id, { reason = id }) }
                }
                OutlinedTextField(note, { note = it.take(200) }, Modifier.fillMaxWidth(), maxLines = 4, placeholder = { Text(tr("补充说明，可以不填")) })
            }
        },
        confirmButton = { TextButton(onClick = { onReport(reason, note.trim()) }, enabled = reason.isNotEmpty()) { Text(tr("举报")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}
