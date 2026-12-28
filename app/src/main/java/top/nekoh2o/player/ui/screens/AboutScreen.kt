package top.nekoh2o.player.ui.screens

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Autorenew
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.BugReport
import androidx.compose.material.icons.outlined.CloudDownload
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.SystemUpdate
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import top.nekoh2o.player.update.UpdateInstaller
import top.nekoh2o.player.update.InstallState
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle
import androidx.compose.runtime.DisposableEffect
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.R
import top.nekoh2o.player.diagnostics.DiagnosticsReporter
import top.nekoh2o.player.hotfix.Hotfix
import top.nekoh2o.player.hotfix.HotfixNews
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsSwitchTile
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace
import top.nekoh2o.player.update.ReleaseInfo
import top.nekoh2o.player.update.UpdateChecker
import top.nekoh2o.player.update.UpdateManager
import top.nekoh2o.player.update.UpdateSource
import top.nekoh2o.player.update.UpdateState
import java.util.Locale

private const val SITE_URL = "https://player.nekoh2o.top/"

/** 设置 → 关于：版本、检查更新、自动检查开关和项目链接。 */
@Composable
fun AboutSettings() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by UpdateManager.state.collectAsState()
    val autoCheck by UpdateManager.autoCheckEnabled(context).collectAsState()
    val version = remember { DiagnosticsReporter.versionName(context) }
    val sourceSetting by UpdateManager.sourceSetting(context).collectAsState()
    var dialog by remember { mutableStateOf<ReleaseInfo?>(null) }
    var choosingSource by remember { mutableStateOf(false) }

    Column(
        Modifier
            .fillMaxWidth()
            .padding(vertical = NekoSpace.lg),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Image(
            painterResource(R.mipmap.ic_launcher),
            contentDescription = null,
            modifier = Modifier
                .size(72.dp)
                .clip(RoundedCornerShape(NekoRadius.card))
        )
        Spacer(Modifier.height(NekoSpace.md))
        Text("NekoPlayer", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
        Text(
            tr("版本 {version}", "version" to version),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Text(
            tr("音乐与视频播放器 · Android / Windows / Linux"),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }

    SettingsSection(title = tr("更新")) {
        val (subtitle, value) = when (val s = state) {
            UpdateState.Idle -> tr("从 GitHub 获取最新正式版") to null
            UpdateState.Checking -> tr("正在检查…") to null
            is UpdateState.UpToDate -> tr("已是最新版本") to s.latest
            is UpdateState.Available -> tr("发现新版本，点按查看") to s.release.version
            is UpdateState.Patching -> tr("正在下载修复版 {version}…", "version" to s.version) to null
            is UpdateState.Patched -> tr("修复版已下载，下次打开软件时生效，点按立即重启") to s.version
            is UpdateState.Failed -> s.reason to null
        }
        SettingsTile(
            title = tr("检查更新"),
            icon = Icons.Outlined.SystemUpdate,
            subtitle = subtitle,
            value = value,
            enabled = state != UpdateState.Checking && state !is UpdateState.Patching,
            onClick = {
                val current = state
                if (current is UpdateState.Available) {
                    dialog = current.release
                } else if (current is UpdateState.Patched) {
                    Hotfix.restart(context)
                } else {
                    scope.launch {
                        UpdateManager.checkNow(context)
                        (UpdateManager.state.value as? UpdateState.Available)?.let { dialog = it.release }
                    }
                }
            }
        )
        SettingsSwitchTile(
            title = tr("自动检查更新"),
            subtitle = tr("每次打开软件时检查，有新版本时提醒"),
            icon = Icons.Outlined.Autorenew,
            checked = autoCheck ?: true,
            onCheckedChange = { UpdateManager.setAutoCheck(context, it) }
        )
        if (Hotfix.supported) {
            val hotfix by Hotfix.enabled.collectAsState()
            SettingsSwitchTile(
                title = tr("热更新"),
                subtitle = tr("小修复在后台下载，下次打开时生效，不用重新安装"),
                icon = Icons.Outlined.Bolt,
                checked = hotfix == true,
                onCheckedChange = { Hotfix.setEnabled(context, it) }
            )
        }
        val setting = sourceSetting ?: UpdateManager.SourceSetting()
        SettingsTile(
            title = tr("更新源"),
            subtitle = tr("GitHub 在国内较慢时，可改用镜像检查和下载"),
            value = sourceLabel(setting),
            icon = Icons.Outlined.CloudDownload,
            onClick = { choosingSource = true }
        )
    }

    SettingsSection(title = tr("链接")) {
        SettingsTile(
            title = tr("项目主页"),
            subtitle = "github.com/H2Omeow/NekoPlayer",
            icon = Icons.Outlined.Code,
            onClick = { openLink(context, UpdateChecker.REPO_URL) }
        )
        SettingsTile(
            title = tr("历史版本"),
            subtitle = tr("全部版本与更新说明"),
            icon = Icons.Outlined.History,
            onClick = { openLink(context, UpdateChecker.RELEASES_URL) }
        )
        SettingsTile(
            title = tr("问题反馈"),
            subtitle = tr("在 GitHub 上提交问题"),
            icon = Icons.Outlined.BugReport,
            onClick = { openLink(context, "${UpdateChecker.REPO_URL}/issues") }
        )
        SettingsTile(
            title = tr("官网"),
            subtitle = "player.nekoh2o.top",
            icon = Icons.Outlined.Language,
            onClick = { openLink(context, SITE_URL) }
        )
        SettingsTile(
            title = tr("许可证"),
            subtitle = tr("软件免费，源代码公开，不可二次分发。使用 PolyForm Strict 1.0.0 许可证，全文在 GitHub 项目页的 LICENSE 文件里。"),
            icon = Icons.Outlined.Description,
            onClick = { openLink(context, "${UpdateChecker.REPO_URL}/blob/main/LICENSE") }
        )
    }

    if (choosingSource) {
        SourceDialog(
            setting = sourceSetting ?: UpdateManager.SourceSetting(),
            onDismiss = { choosingSource = false },
            onConfirm = { choice, custom ->
                UpdateManager.setSource(context, choice, custom)
                choosingSource = false
            }
        )
    }

    dialog?.let { release ->
        UpdateDialog(
            release = release,
            currentVersion = UpdateManager.currentVersion(context),
            sources = UpdateManager.allSources(sourceSetting ?: UpdateManager.SourceSetting()),
            onDismiss = { dialog = null },
            onIgnore = {
                UpdateManager.ignore(context, release.version)
                dialog = null
            }
        )
    }
}

/** 主界面挂一个：每次打开软件检查一次更新，有新版本时弹窗。第一次打开先问要不要开热更新。 */
@Composable
fun UpdatePrompt(onMessage: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var newlyOpened by remember { mutableStateOf(true) }
    LifecycleEventEffect(Lifecycle.Event.ON_START) {
        val fresh = newlyOpened
        newlyOpened = false
        scope.launch {
            // 让首屏先加载完，再去访问网络
            if (fresh) delay(3_000)
            UpdateManager.autoCheck(context, fresh)
        }
    }
    val hotfix by Hotfix.enabled.collectAsState()
    val news by Hotfix.news.collectAsState()
    LaunchedEffect(news) {
        when (val n = news) {
            is HotfixNews.Updated -> onMessage(tr("已更新到 {version}", "version" to n.version))
            is HotfixNews.RolledBack ->
                onMessage(tr("修复版 {version} 没能正常启动，已换回 {installed}", "version" to n.version, "installed" to n.installed))
            null -> return@LaunchedEffect
        }
        Hotfix.newsShown()
    }
    val ready by Hotfix.ready.collectAsState()
    // 只说这次打开之后下好的
    val before = remember { ready }
    LaunchedEffect(ready) {
        if (ready.isNotEmpty() && ready != before) onMessage(tr("修复版 {version} 已下载，下次打开软件时生效", "version" to ready))
    }
    if (Hotfix.supported && hotfix == null) {
        HotfixAsk { Hotfix.setEnabled(context, it) }
        return
    }
    val release by UpdateManager.prompt.collectAsState()
    val sourceSetting by UpdateManager.sourceSetting(context).collectAsState()
    release?.let {
        UpdateDialog(
            release = it,
            currentVersion = UpdateManager.currentVersion(context),
            sources = UpdateManager.allSources(sourceSetting ?: UpdateManager.SourceSetting()),
            onDismiss = UpdateManager::dismissPrompt,
            onIgnore = { UpdateManager.ignore(context, it.version) }
        )
    }
}

/** 点旁边关不掉：不选的话下次还会问，不如一次问清楚。 */
@Composable
internal fun HotfixAsk(onAnswer: (Boolean) -> Unit) {
    NekoAlertDialog(
        onDismissRequest = {},
        title = { Text(tr("开启热更新？")) },
        text = { Text(tr("修好小问题时，会在后台下载几 MB 的补丁，下次打开软件就生效，不用重新安装。以后可以在「关于」页更改。")) },
        confirmButton = { Button(onClick = { onAnswer(true) }) { Text(tr("开启（推荐）")) } },
        dismissButton = { TextButton(onClick = { onAnswer(false) }) { Text(tr("暂不开启")) } }
    )
}

/** 新版本弹窗：看更新说明，在软件里直接下载并安装。 */
@Composable
fun UpdateDialog(
    release: ReleaseInfo,
    currentVersion: String,
    sources: List<UpdateSource>,
    onDismiss: () -> Unit,
    onIgnore: () -> Unit
) {
    val context = LocalContext.current
    val state by UpdateInstaller.state.collectAsState()
    var source by remember { mutableStateOf(release.source) }
    // 打开弹窗时就已经下载好的，等用户点；在弹窗里等到下载完的，直接弹系统安装界面
    var waiting by remember { mutableStateOf(false) }
    DisposableEffect(Unit) {
        UpdateInstaller.dialogVisible = true
        onDispose { UpdateInstaller.dialogVisible = false }
    }
    fun install(file: java.io.File) {
        if (!UpdateInstaller.install(context, file)) {
            Toast.makeText(context, tr("打不开系统安装器"), Toast.LENGTH_SHORT).show()
        }
    }
    LaunchedEffect(state) {
        when (val s = state) {
            is InstallState.Downloading, is InstallState.Verifying -> waiting = true
            is InstallState.Ready -> if (waiting) {
                waiting = false
                install(s.file)
            }
            else -> waiting = false
        }
    }
    UpdateDialogContent(
        release = release,
        currentVersion = currentVersion,
        state = state,
        sources = sources,
        source = source,
        onSource = { source = it },
        onDownload = { UpdateInstaller.start(context, release, source, sources) },
        onInstall = ::install,
        onCancel = UpdateInstaller::cancel,
        onOpenPage = { openLink(context, release.pageUrl) },
        onDismiss = onDismiss,
        onIgnore = onIgnore
    )
}

@Composable
internal fun UpdateDialogContent(
    release: ReleaseInfo,
    currentVersion: String,
    state: InstallState,
    sources: List<UpdateSource>,
    source: UpdateSource,
    onSource: (UpdateSource) -> Unit,
    onDownload: () -> Unit,
    onInstall: (java.io.File) -> Unit,
    onCancel: () -> Unit,
    onOpenPage: () -> Unit,
    onDismiss: () -> Unit,
    onIgnore: () -> Unit
) {
    val busy = state is InstallState.Downloading || state is InstallState.Verifying
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("发现新版本 {version}", "version" to release.version)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                val meta = buildList {
                    if (currentVersion.isNotEmpty()) add(tr("当前 {version}", "version" to currentVersion))
                    if (release.publishedAt.length >= 10) add(tr("发布于 {date}", "date" to release.publishedAt.take(10)))
                    if (release.apkSize > 0) add(tr("安装包 {size}", "size" to formatSize(release.apkSize)))
                }
                if (meta.isNotEmpty()) {
                    Text(
                        meta.joinToString(" · "),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                val notes = remember(release.notes) { plainReleaseNotes(release.notes) }
                if (notes.isNotEmpty()) {
                    Text(
                        notes,
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier
                            .weight(1f, fill = false)
                            .heightIn(max = 300.dp)
                            .verticalScroll(rememberScrollState())
                    )
                }
                when (state) {
                    is InstallState.Downloading -> DownloadProgress(state)
                    is InstallState.Verifying -> {
                        LinearProgressIndicator(Modifier.fillMaxWidth())
                        Text(tr("正在校验…"), style = MaterialTheme.typography.bodySmall)
                    }
                    is InstallState.Ready -> Text(
                        tr("安装包已下载好，点「安装」后按系统提示操作。"),
                        style = MaterialTheme.typography.bodySmall
                    )
                    is InstallState.Failed -> {
                        Text(
                            state.reason,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error
                        )
                        TextButton(onClick = onOpenPage, contentPadding = PaddingValues(horizontal = 0.dp)) {
                            Text(tr("打开发布页"))
                        }
                    }
                    InstallState.Idle -> Unit
                }
                if (!busy && state !is InstallState.Ready) SourcePicker(sources, source, onSource)
            }
        },
        confirmButton = {
            when (state) {
                is InstallState.Ready -> Button(onClick = { onInstall(state.file) }) { Text(tr("安装")) }
                is InstallState.Failed -> Button(onClick = onDownload) { Text(tr("重新下载")) }
                InstallState.Idle -> Button(onClick = onDownload) { Text(tr("立即更新")) }
                else -> Button(onClick = onDismiss) { Text(tr("后台下载")) }
            }
        },
        dismissButton = {
            Row {
                if (busy) {
                    TextButton(onClick = onCancel) { Text(tr("取消")) }
                } else {
                    TextButton(onClick = onIgnore) { Text(tr("忽略此版本")) }
                    TextButton(onClick = onDismiss) { Text(tr("稍后")) }
                }
            }
        }
    )
}

@Composable
private fun DownloadProgress(state: InstallState.Downloading) {
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
        if (state.total > 0) {
            val fraction = (state.received.toFloat() / state.total).coerceIn(0f, 1f)
            LinearProgressIndicator(progress = { fraction }, modifier = Modifier.fillMaxWidth(), drawStopIndicator = {})
        } else {
            LinearProgressIndicator(Modifier.fillMaxWidth())
        }
        Text(
            buildString {
                append(tr("正在下载…")).append(' ').append(formatSize(state.received))
                if (state.total > 0) append(" / ").append(formatSize(state.total))
                append(" · ").append(sourceName(state.source))
            },
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

/** 默认用检查成功的来源；下不动会自动换，也可以自己先选一个。 */
@Composable
private fun SourcePicker(sources: List<UpdateSource>, source: UpdateSource, onSource: (UpdateSource) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        TextButton(onClick = { open = true }, contentPadding = PaddingValues(horizontal = 0.dp)) {
            Text(tr("下载源：{source}", "source" to sourceName(source)))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            sources.forEach { item ->
                DropdownMenuItem(
                    text = { Text(sourceName(item)) },
                    onClick = {
                        open = false
                        onSource(item)
                    }
                )
            }
        }
    }
}

private fun sourceName(source: UpdateSource): String = if (source.isDirect) tr("GitHub 直连") else source.label

@Composable
private fun sourceLabel(setting: UpdateManager.SourceSetting): String = when (setting.choice) {
    UpdateManager.SOURCE_AUTO -> tr("自动")
    UpdateManager.SOURCE_CUSTOM -> setting.customPrefix.takeIf { it.isNotEmpty() }
        ?.let { UpdateManager.customSource(it).label } ?: tr("自定义镜像")
    UpdateChecker.DIRECT.id -> tr("GitHub 直连")
    else -> UpdateChecker.MIRRORS.firstOrNull { it.id == setting.choice }?.label ?: tr("自动")
}

/** 「更新源」：自动 / GitHub 直连 / 内置镜像 / 自定义镜像前缀。 */
@Composable
private fun SourceDialog(
    setting: UpdateManager.SourceSetting,
    onDismiss: () -> Unit,
    onConfirm: (choice: String, customPrefix: String?) -> Unit
) {
    var choice by remember { mutableStateOf(setting.choice) }
    var custom by remember { mutableStateOf(setting.customPrefix) }
    val normalized = UpdateChecker.normalizePrefix(custom)
    val customInvalid = choice == UpdateManager.SOURCE_CUSTOM && normalized == null
    val options = buildList {
        add(UpdateManager.SOURCE_AUTO to tr("自动（推荐）"))
        add(UpdateChecker.DIRECT.id to tr("GitHub 直连"))
        UpdateChecker.MIRRORS.forEach { add(it.id to it.label) }
        add(UpdateManager.SOURCE_CUSTOM to tr("自定义镜像"))
    }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("更新源")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                options.forEach { (id, label) ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .selectable(selected = choice == id, role = Role.RadioButton, onClick = { choice = id })
                            .padding(vertical = NekoSpace.sm),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        RadioButton(selected = choice == id, onClick = null)
                        Spacer(Modifier.width(NekoSpace.md))
                        Column {
                            Text(label)
                            if (id == UpdateManager.SOURCE_AUTO) {
                                Text(
                                    tr("依次尝试 GitHub 和内置镜像"),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }
                }
                if (choice == UpdateManager.SOURCE_CUSTOM) {
                    OutlinedTextField(
                        value = custom,
                        onValueChange = { custom = it },
                        label = { Text(tr("镜像地址")) },
                        placeholder = { Text("https://example.com/") },
                        singleLine = true,
                        isError = custom.isNotBlank() && normalized == null,
                        supportingText = { Text(tr("镜像地址需以 http:// 或 https:// 开头")) },
                        modifier = Modifier.fillMaxWidth().padding(top = NekoSpace.sm)
                    )
                }
            }
        },
        confirmButton = {
            TextButton(
                enabled = !customInvalid,
                onClick = {
                    onConfirm(choice, if (choice == UpdateManager.SOURCE_CUSTOM) normalized else null)
                }
            ) { Text(tr("确定")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

/**
 * 把 Release 的 Markdown 说明转成对话框里可读的纯文本：
 * 去掉开头重复的版本标题、标题井号、粗体和代码标记，列表改成圆点，连续空行合并。
 */
internal fun plainReleaseNotes(markdown: String): String {
    val lines = markdown.replace("\r\n", "\n").lines().map { it.trimEnd() }.toMutableList()
    while (lines.isNotEmpty() && lines.first().isBlank()) lines.removeAt(0)
    if (lines.firstOrNull()?.startsWith("# ") == true) lines.removeAt(0)
    val out = StringBuilder()
    var blank = true
    for (raw in lines) {
        if (raw.isBlank()) {
            if (!blank) out.append('\n')
            blank = true
            continue
        }
        var line = raw.replace("**", "").replace("`", "")
        val heading = line.trimStart()
        line = when {
            heading.startsWith("#") -> heading.trimStart('#').trim()
            heading.startsWith("- ") || heading.startsWith("* ") ->
                " ".repeat(line.length - heading.length) + "• " + heading.substring(2)
            else -> line
        }
        out.append(line).append('\n')
        blank = false
    }
    return out.toString().trim()
}

private fun formatSize(bytes: Long): String =
    String.format(Locale.US, "%.1f MB", bytes / 1_000_000.0)

private fun openLink(context: Context, url: String) {
    try {
        context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (_: ActivityNotFoundException) {
        Toast.makeText(context, tr("没有可以打开链接的应用"), Toast.LENGTH_SHORT).show()
    }
}
