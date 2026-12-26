package top.nekoh2o.player.ui.screens

import androidx.activity.compose.BackHandler

import androidx.core.content.ContextCompat
import top.nekoh2o.player.ui.components.NekoAlertDialog

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.DeleteForever
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.outlined.Archive
import androidx.compose.material.icons.outlined.BatteryChargingFull
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.LibraryMusic
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.Subtitles
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.model.AppSettings
import top.nekoh2o.player.data.model.AudioEffectEngine
import top.nekoh2o.player.data.model.BgSource
import top.nekoh2o.player.data.model.FestivalTheme
import top.nekoh2o.player.diagnostics.AppDataExporter
import top.nekoh2o.player.diagnostics.CrashLog
import top.nekoh2o.player.diagnostics.DiagnosticsReporter
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.DetailPage
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.SettingsControlTile
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsSliderTile
import top.nekoh2o.player.ui.components.SettingsSwitchTile
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.theme.CustomFont
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoSpace
import top.nekoh2o.player.update.UpdateManager
import top.nekoh2o.player.update.UpdateState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** 设置页的各个子页面。 */
enum class SettingsDestination(private val rawTitle: String) {
    PERSONALIZATION("主题与背景"),
    AUDIO_EFFECTS("音效"),
    PLAYBACK("播放与歌词"),
    STORAGE("下载与存储"),
    CLOUD_SYNC("云端同步"),
    ACCOUNT("音乐平台 Cookie"),
    ADVANCED("后台播放"),
    BACKUP("数据与备份"),
    CACHE("缓存管理"),
    DOWNLOADS("下载管理"),
    ABOUT("关于");

    val title: String get() = tr(rawTitle)
}

@Composable
fun SettingsScreen(vm: PlayerViewModel, onBack: () -> Unit) {
    val sync by vm.cloudSync.state.collectAsState()
    // 子页面栈：从分类页进入缓存 / 下载管理后，返回时回到分类页。换语言会重建界面，要留在原来的页面
    var stack by rememberSaveable { mutableStateOf(listOf<SettingsDestination>()) }
    var cookieProvider by remember { mutableStateOf<String?>(null) }
    val open: (SettingsDestination) -> Unit = { stack = stack + it }
    val back: () -> Unit = { stack = stack.dropLast(1) }

    BackHandler(enabled = cookieProvider != null || stack.isNotEmpty()) {
        if (cookieProvider != null) cookieProvider = null else back()
    }

    cookieProvider?.let { provider ->
        CookieManagerScreen(vm, initialProvider = provider) { cookieProvider = null }
        return
    }
    when (val top = stack.lastOrNull()) {
        null -> {
            val state by vm.ui.collectAsState()
            val langLabel = LanguageOptions.firstOrNull { it.first == state.settings.language }?.let {
                if (it.first == NekoI18n.SYSTEM) tr("跟随系统") else it.second
            }
            val fxLabel = when (state.settings.audioEffects.engine) {
                AudioEffectEngine.NONE -> tr("已关闭")
                AudioEffectEngine.SYSTEM -> tr("系统音效")
                AudioEffectEngine.NATIVE_CPP -> tr("专业音效")
            }
            val qLabel = qualityLevels().firstOrNull { it.first == state.quality }?.second ?: state.quality
            val update by UpdateManager.state.collectAsState()
            val context = LocalContext.current
            val currentVersion = remember { UpdateManager.currentVersion(context) }
            val aboutLabel = if (update is UpdateState.Available) tr("有新版本") else currentVersion
            SettingsHome(
                conflicts = sync.conflictCount,
                onOpen = open,
                onBack = onBack,
                languageLabel = langLabel,
                audioEffectLabel = fxLabel,
                qualityLabel = qLabel,
                aboutLabel = aboutLabel
            )
        }
        SettingsDestination.CLOUD_SYNC -> CloudSyncScreen(vm, back)
        SettingsDestination.CACHE -> CacheManagerScreen(vm, back)
        SettingsDestination.DOWNLOADS -> DownloadManagerScreen(vm, back)
        else -> DetailPage(title = top.title, onBack = back) {
            val state by vm.ui.collectAsState()
            val s = state.settings
            when (top) {
                SettingsDestination.PERSONALIZATION -> PersonalizationSettings(vm, s)
                SettingsDestination.AUDIO_EFFECTS -> AudioEffectsSettingsContent(vm)
                SettingsDestination.PLAYBACK -> PlaybackSettings(vm, state.quality, s)
                SettingsDestination.STORAGE -> StorageSettings(vm, s, open)
                SettingsDestination.ACCOUNT -> AccountSettings { provider ->
                    vm.loadNcCookie()
                    cookieProvider = provider
                }
                SettingsDestination.ADVANCED -> AdvancedSettings(vm, LocalContext.current)
                SettingsDestination.BACKUP -> BackupSettings(LocalContext.current)
                SettingsDestination.ABOUT -> AboutSettings()
                else -> Unit
            }
        }
    }
}

/** 设置首页：按主题分组的入口。 */
@Composable
fun SettingsHome(
    conflicts: Int,
    onOpen: (SettingsDestination) -> Unit,
    onBack: () -> Unit,
    languageLabel: String? = null,
    audioEffectLabel: String? = null,
    qualityLabel: String? = null,
    aboutLabel: String? = null
) {
    DetailPage(title = tr("设置"), onBack = onBack) {
        SettingsSection(title = tr("外观")) {
            SettingsTile(
                title = tr("主题与背景"),
                subtitle = tr("语言、壁纸、模糊、遮罩与界面缩放"),
                value = languageLabel,
                icon = Icons.Outlined.Palette,
                onClick = { onOpen(SettingsDestination.PERSONALIZATION) }
            )
        }
        SettingsSection(title = tr("播放")) {
            SettingsTile(
                title = tr("音效"),
                subtitle = tr("均衡器、低音增强、环绕与混响"),
                value = audioEffectLabel,
                icon = Icons.Outlined.GraphicEq,
                onClick = { onOpen(SettingsDestination.AUDIO_EFFECTS) }
            )
            SettingsTile(
                title = tr("播放与歌词"),
                subtitle = tr("默认音质、淡入淡出、悬浮歌词"),
                value = qualityLabel,
                icon = Icons.Outlined.Subtitles,
                onClick = { onOpen(SettingsDestination.PLAYBACK) }
            )
        }
        SettingsSection(title = tr("数据与账号")) {
            SettingsTile(
                title = tr("下载与存储"),
                subtitle = tr("下载目录、歌曲缓存"),
                icon = Icons.Outlined.Folder,
                onClick = { onOpen(SettingsDestination.STORAGE) }
            )
            SettingsTile(
                title = tr("云端同步"),
                subtitle = if (conflicts > 0) tr("有 {count} 项两端都改过，需要选择方向", "count" to conflicts)
                else tr("选择上传、拉取或合并，并设置自动同步"),
                icon = Icons.Outlined.Cloud,
                onClick = { onOpen(SettingsDestination.CLOUD_SYNC) }
            )
            SettingsTile(
                title = tr("音乐平台 Cookie"),
                subtitle = tr("手动管理网易云 / 酷狗登录"),
                icon = Icons.Outlined.Key,
                onClick = { onOpen(SettingsDestination.ACCOUNT) }
            )
            SettingsTile(
                title = tr("数据与备份"),
                subtitle = tr("导出诊断信息与应用数据"),
                icon = Icons.Outlined.Archive,
                onClick = { onOpen(SettingsDestination.BACKUP) }
            )
        }
        SettingsSection(title = tr("系统")) {
            SettingsTile(
                title = tr("后台播放"),
                subtitle = tr("电池优化与自启动"),
                icon = Icons.Outlined.BatteryChargingFull,
                onClick = { onOpen(SettingsDestination.ADVANCED) }
            )
            SettingsTile(
                title = tr("关于 NekoPlayer"),
                subtitle = tr("版本、检查更新与项目主页"),
                value = aboutLabel,
                icon = Icons.Outlined.Info,
                onClick = { onOpen(SettingsDestination.ABOUT) }
            )
        }
    }
}

private fun percent(value: Float) = "${(value * 100).toInt()}%"

private val LanguageOptions = listOf(
    NekoI18n.SYSTEM to "跟随系统",
    NekoI18n.ZH_CN to "简体中文",
    NekoI18n.ZH_TW to "繁體中文",
    NekoI18n.EN to "English",
    NekoI18n.JA to "日本語"
)

@Composable
private fun PersonalizationSettings(vm: PlayerViewModel, s: AppSettings) {
    val context = LocalContext.current
    val fontPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        if (uri != null) {
            runCatching { CustomFont.install(context, uri) }
                .onSuccess { installed ->
                    vm.setCustomFont(installed.path, installed.name)
                    Toast.makeText(context, tr("字体已应用"), Toast.LENGTH_SHORT).show()
                }
                .onFailure {
                    Toast.makeText(
                        context,
                        it.message ?: tr("字体加载失败"),
                        Toast.LENGTH_SHORT
                    ).show()
                }
        }
    }
    var showLanguageDialog by remember { mutableStateOf(false) }
    val currentLanguageLabel = LanguageOptions.firstOrNull { it.first == s.language }?.let {
        if (it.first == NekoI18n.SYSTEM) tr("跟随系统") else it.second
    } ?: tr("跟随系统")
    SettingsSection(
        title = tr("界面语言"),
        description = tr("默认跟随系统；切换后立即生效")
    ) {
        SettingsTile(
            title = tr("语言"),
            value = currentLanguageLabel,
            onClick = { showLanguageDialog = true }
        )
    }
    if (showLanguageDialog) {
        NekoAlertDialog(
            onDismissRequest = { showLanguageDialog = false },
            title = { Text(tr("界面语言")) },
            text = {
                Column {
                    LanguageOptions.forEach { (tag, label) ->
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .selectable(
                                    selected = s.language == tag,
                                    role = Role.RadioButton,
                                    onClick = {
                                        showLanguageDialog = false
                                        vm.setLanguage(tag)
                                        NekoI18n.applyFrom(context, tag)
                                    }
                                )
                                .padding(vertical = NekoSpace.sm),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            RadioButton(selected = s.language == tag, onClick = null)
                            Spacer(Modifier.width(NekoSpace.md))
                            Text(if (tag == NekoI18n.SYSTEM) tr("跟随系统") else label)
                        }
                    }
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { showLanguageDialog = false }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
            }
        )
    }
    FestivalThemeSetting(s.festivalTheme, vm::setFestivalTheme)
    SettingsSection(title = tr("布局")) {
        SettingsSwitchTile(
            title = tr("横屏模式"),
            subtitle = tr("全屏播放器固定为横屏布局（封面 + 歌词），平板会自动检测"),
            checked = s.landscapeMode,
            onCheckedChange = vm::setLandscapeMode
        )
        SettingsSliderTile(
            title = tr("界面缩放"),
            subtitle = tr("调整界面元素大小，适配小屏设备或视力需求"),
            value = s.uiScale,
            valueLabel = percent(s.uiScale),
            onValueChange = vm::setUiScale,
            valueRange = 0.8f..1.3f,
            steps = 9
        )
    }
    SettingsSection(
        title = tr("字体"),
        description = tr("选择本地 TTF / OTF 字体应用到整个界面；字体缺少的中文会回退到系统字体。")
    ) {
        SettingsTile(
            title = tr("界面字体"),
            subtitle = if (s.customFontPath.isBlank()) {
                tr("使用系统默认字体")
            } else {
                s.customFontName.ifBlank { File(s.customFontPath).name }
            },
            onClick = { fontPicker.launch(arrayOf("*/*")) }
        )
        if (s.customFontPath.isNotBlank()) {
            SettingsTile(
                title = tr("恢复默认字体"),
                subtitle = tr("删除已复制的字体文件"),
                onClick = { vm.clearCustomFont() }
            )
        }
    }
    SettingsSection(
        title = tr("全局背景"),
        description = if (s.globalBgEnabled) tr("控件透明度只在壁纸背景下生效。") else null
    ) {
        SettingsSwitchTile(
            title = tr("壁纸背景"),
            checked = s.globalBgEnabled,
            onCheckedChange = vm::setGlobalBgEnabled
        )
        if (s.globalBgEnabled) {
            SettingsTile(title = tr("换一张壁纸"), onClick = { vm.refreshWallpaper(s.landscapeMode) })
            SettingsSliderTile(
                title = tr("遮罩明暗"), value = s.globalMaskAlpha, valueLabel = percent(s.globalMaskAlpha),
                onValueChange = vm::setGlobalMaskAlpha, valueRange = 0f..0.9f
            )
            SettingsSliderTile(
                title = tr("模糊强度"), value = s.globalBlurRadius.toFloat(), valueLabel = "${s.globalBlurRadius}px",
                onValueChange = { vm.setGlobalBlurRadius(it.toInt()) }, valueRange = 0f..40f
            )
            SettingsSliderTile(
                title = tr("控件不透明度"), value = s.controlAlpha, valueLabel = percent(s.controlAlpha),
                onValueChange = vm::setControlAlpha
            )
        }
    }
    SettingsSection(title = tr("全屏播放器"), description = tr("模糊仅在 Android 12 及以上生效。")) {
        SettingsControlTile(title = tr("背景")) {
            Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                NekoChip(tr("歌曲封面"), s.fpBgSource == BgSource.COVER, { vm.setFpBgSource(BgSource.COVER) })
                NekoChip(tr("壁纸"), s.fpBgSource == BgSource.WALLPAPER, { vm.setFpBgSource(BgSource.WALLPAPER) })
            }
        }
        SettingsSliderTile(
            title = tr("遮罩明暗"), value = s.fpMaskAlpha, valueLabel = percent(s.fpMaskAlpha),
            onValueChange = vm::setFpMaskAlpha, valueRange = 0f..0.9f
        )
        SettingsSliderTile(
            title = tr("模糊强度"), value = s.fpBlurRadius.toFloat(), valueLabel = "${s.fpBlurRadius}px",
            onValueChange = { vm.setFpBlurRadius(it.toInt()) }, valueRange = 0f..40f
        )
    }
}

@Composable
internal fun FestivalThemeSetting(theme: FestivalTheme, onChange: (FestivalTheme) -> Unit) {
    SettingsSection(title = tr("节日")) {
        SettingsControlTile(
            title = tr("节日主题"),
            subtitle = when (theme) {
                FestivalTheme.AUTO -> tr("12 月 24 日到 1 月 3 日换上红金配色，主页显示跨年倒计时")
                FestivalTheme.ALWAYS -> tr("一直用红金配色，倒计时只在元旦前后显示")
                FestivalTheme.OFF -> tr("元旦前后也不换颜色，不显示倒计时")
            }
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                NekoChip(tr("自动"), theme == FestivalTheme.AUTO, { onChange(FestivalTheme.AUTO) })
                NekoChip(tr("一直打开"), theme == FestivalTheme.ALWAYS, { onChange(FestivalTheme.ALWAYS) })
                NekoChip(tr("不开启"), theme == FestivalTheme.OFF, { onChange(FestivalTheme.OFF) })
            }
        }
    }
}

internal fun qualityLevels() = listOf(
    "standard" to tr("标准"), "higher" to tr("较高"), "exhigh" to tr("极高"),
    "lossless" to tr("无损 SQ"), "hires" to "Hi-Res", "jyeffect" to tr("高清臻音"),
    "sky" to tr("沉浸环绕声"), "jymaster" to tr("超清母带"), "dolby" to tr("臻音全景声")
)

@Composable
private fun PlaybackSettings(vm: PlayerViewModel, quality: String, s: AppSettings) {
    var showQualityDialog by remember { mutableStateOf(false) }
    val levels = qualityLevels()
    val currentQualityLabel = levels.firstOrNull { it.first == quality }?.second ?: quality
    SettingsSection(
        title = tr("音质"),
        description = tr("每首歌先查询可用音质；支持默认档位时优先使用，否则选择当前账号可播放的最高档位。下载另行核验下载权限。")
    ) {
        SettingsTile(
            title = tr("默认播放音质"),
            value = currentQualityLabel,
            onClick = { showQualityDialog = true }
        )
    }
    if (showQualityDialog) {
        NekoAlertDialog(
            onDismissRequest = { showQualityDialog = false },
            title = { Text(tr("默认播放音质")) },
            text = {
                LazyColumn(Modifier.heightIn(max = 380.dp)) {
                    items(levels, key = { it.first }) { (value, label) ->
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .selectable(
                                    selected = quality == value,
                                    role = Role.RadioButton,
                                    onClick = {
                                        showQualityDialog = false
                                        vm.setQuality(value)
                                    }
                                )
                                .padding(vertical = NekoSpace.sm),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            RadioButton(selected = quality == value, onClick = null)
                            Spacer(Modifier.width(NekoSpace.md))
                            Text(label)
                        }
                    }
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { showQualityDialog = false }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
            }
        )
    }
    SettingsSection(
        title = tr("播放 / 暂停淡入淡出"),
        description = tr("播放或暂停时平滑调整音量，避免突然的响声")
    ) {
        SettingsSwitchTile(
            title = tr("启用淡入淡出"),
            checked = s.fadePlayback,
            onCheckedChange = vm::setFadePlayback
        )
        if (s.fadePlayback) {
            SettingsSliderTile(
                title = tr("淡入淡出时长"),
                value = s.fadeMilliseconds.toFloat(),
                valueLabel = tr(
                    "{seconds} 秒",
                    "seconds" to String.format(
                        java.util.Locale.US,
                        "%.1f",
                        s.fadeMilliseconds / 1000f
                    )
                ),
                onValueChange = { vm.setFadeMilliseconds(it.toInt()) },
                valueRange = 50f..2000f,
                steps = 38
            )
        }
    }
    SettingsSection(title = tr("悬浮歌词"), description = tr("在全屏播放器中点「悬浮词」开启，这里的设置即时生效。")) {
        SettingsSwitchTile(
            title = tr("双行显示"),
            subtitle = tr("同时显示当前行与翻译或下一行"),
            checked = s.floatingLyricDoubleRow,
            onCheckedChange = vm::setFloatingLyricDoubleRow
        )
        SettingsSwitchTile(
            title = tr("显示翻译"),
            subtitle = tr("外语歌曲显示翻译行（需歌词含翻译）"),
            checked = s.floatingLyricShowTranslation,
            onCheckedChange = vm::setFloatingLyricShowTranslation
        )
    }
}

@Composable
private fun StorageSettings(
    vm: PlayerViewModel,
    s: AppSettings,
    open: (SettingsDestination) -> Unit
) {
    val context = LocalContext.current
    val dirPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri: Uri? ->
        if (uri != null) {
            runCatching {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
            }
            vm.setDownloadDir(uri.toString())
        }
    }
    SettingsSection(title = tr("下载")) {
        SettingsTile(
            title = tr("下载目录"),
            value = if (s.downloadDirUri.isBlank()) tr("音乐/NekoPlayer")
            else Uri.parse(s.downloadDirUri).lastPathSegment ?: s.downloadDirUri,
            onClick = { dirPicker.launch(null) }
        )
        if (s.downloadDirUri.isNotBlank()) {
            SettingsTile(title = tr("恢复默认目录"), onClick = { vm.setDownloadDir("") })
        }
        SettingsTile(title = tr("下载管理"), onClick = { open(SettingsDestination.DOWNLOADS) })
    }
    SettingsSection(title = tr("歌曲缓存")) {
        SettingsSwitchTile(
            title = tr("缓存播放过的歌曲"),
            subtitle = tr("没有网络时仍可播放"),
            checked = s.cacheEnabled,
            onCheckedChange = vm::setCacheEnabled
        )
        SettingsTile(
            title = tr("管理已缓存音乐"),
            onClick = { vm.refreshCacheList(); open(SettingsDestination.CACHE) }
        )
    }
}

@Composable
private fun AccountSettings(onOpenCookies: (String) -> Unit) {
    SettingsSection(
        description = tr("Cookie 用于获取账号权限内的歌曲和音质。扫码登录入口在「我的」页；多端同步请使用「云端同步」。")
    ) {
        SettingsTile(title = tr("网易云音乐 Cookie"), icon = Icons.Outlined.LibraryMusic, onClick = { onOpenCookies("netease") })
        SettingsTile(title = tr("酷狗音乐 Cookie"), subtitle = tr("原版与概念版分别保存"), icon = Icons.Outlined.LibraryMusic, onClick = { onOpenCookies("kugou") })
    }
}

@Composable
private fun AdvancedSettings(vm: PlayerViewModel, context: Context) {
    val state by vm.ui.collectAsState()
    SettingsSection(
        title = tr("社区"),
        description = tr("开启后使用前台服务保持私信实时连接并显示系统通知。国产系统若限制后台，请同时允许自启动。")
    ) {
        SettingsSwitchTile(
            title = tr("后台消息推送"),
            subtitle = tr("关闭后仅在打开 App 时接收消息"),
            checked = state.settings.socialPushEnabled,
            onCheckedChange = vm::setSocialPushEnabled
        )
    }
    SettingsSection(
        title = tr("电池优化"),
        description = tr("允许应用忽略电池优化，防止系统在后台暂停播放。部分机型长时间熄屏后仍可能结束播放，请同时设置自启动白名单。")
    ) {
        SettingsTile(title = tr("申请电池优化豁免"), onClick = { vm.requestIgnoreBatteryOptimizations(context) })
    }
    InlineNotice(
        tr("MIUI、ColorOS、HarmonyOS 等系统需要手动允许自启动：系统设置 → 应用管理 → NekoPlayer → 自启动 / 后台限制。")
    )
}

@Composable
private fun BackupSettings(context: Context) {
    val scope = rememberCoroutineScope()
    val crashLog = remember { CrashLog.latest() }
    val diagnosticsExporter = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("text/plain")
    ) { uri: Uri? ->
        if (uri != null) scope.launch {
            val result = runCatching {
                val report = withContext(Dispatchers.IO) {
                    DiagnosticsReporter.build(context.applicationContext)
                }
                writeExportFile(context, uri, report)
            }
            Toast.makeText(
                context,
                result.fold(
                    { tr("诊断信息已导出") },
                    { tr("导出失败：{reason}", "reason" to (it.message ?: tr("操作失败"))) }
                ),
                Toast.LENGTH_SHORT
            ).show()
        }
    }
    val dataExporter = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/json")
    ) { uri: Uri? ->
        if (uri != null) scope.launch {
            val result = runCatching {
                val data = AppDataExporter.build(context.applicationContext)
                writeExportFile(context, uri, data)
            }
            Toast.makeText(
                context,
                result.fold(
                    { tr("应用数据已导出") },
                    { tr("导出失败：{reason}", "reason" to (it.message ?: tr("操作失败"))) }
                ),
                Toast.LENGTH_SHORT
            ).show()
        }
    }

    SettingsSection(
        title = tr("崩溃日志与诊断"),
        description = tr("查看或导出运行日志，反馈问题时附上")
    ) {
        SettingsTile(
            title = tr("导出诊断信息"),
            onClick = {
                diagnosticsExporter.launch("nekoplayer-diagnostics-${exportStamp()}.txt")
            }
        )
        if (crashLog != null) {
            SettingsTile(
                title = tr("复制最近崩溃日志"),
                onClick = {
                    val text = runCatching { crashLog.readText() }.getOrNull()
                    if (text.isNullOrBlank()) {
                        Toast.makeText(context, tr("没有可用的崩溃日志"), Toast.LENGTH_SHORT).show()
                    } else {
                        ContextCompat.getSystemService(context, ClipboardManager::class.java)
                            ?.setPrimaryClip(ClipData.newPlainText("NekoPlayer crash log", text))
                        Toast.makeText(context, tr("已复制崩溃日志"), Toast.LENGTH_SHORT).show()
                    }
                }
            )
        }
    }
    SettingsSection(
        title = tr("应用数据"),
        description = tr("导出设置、收藏、歌单、音源与下载记录，不包含登录凭据和音频文件。")
    ) {
        SettingsTile(
            title = tr("导出应用数据"),
            onClick = {
                dataExporter.launch("nekoplayer-data-${exportStamp()}.json")
            }
        )
    }
}

private suspend fun writeExportFile(context: Context, uri: Uri, text: String) =
    withContext(Dispatchers.IO) {
        context.contentResolver.openOutputStream(uri)?.use { output ->
            output.write(text.toByteArray(Charsets.UTF_8))
        } ?: error(tr("无法写入文件"))
    }

private fun exportStamp(): String =
    SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date())

// ========== 缓存管理页面 ==========
@Composable
fun CacheManagerScreen(vm: PlayerViewModel, onBack: () -> Unit) {
    val state by vm.ui.collectAsState()
    val cacheList = state.cachedItems
    val selected = state.selectedCacheKeys
    val allSelected = selected.size == cacheList.size && cacheList.isNotEmpty()
    var showClearConfirm by remember { mutableStateOf(false) }

    if (showClearConfirm) {
        NekoAlertDialog(
            onDismissRequest = { showClearConfirm = false },
            title = { Text(tr("清空全部缓存？")) },
            text = { Text(tr("将删除全部缓存音乐，此操作不可撤销。")) },
            confirmButton = {
                TextButton(
                    onClick = { vm.clearAllCache(); showClearConfirm = false },
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)
                ) { Text(tr("清空")) }
            },
            dismissButton = {
                TextButton(onClick = { showClearConfirm = false }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
            }
        )
    }

    Column(Modifier.fillMaxSize()) {
        DetailTopBar(title = tr("缓存管理"), onBack = onBack) {
            if (cacheList.isNotEmpty()) {
                IconButton(onClick = {
                    if (allSelected) cacheList.forEach { vm.toggleCacheSelect(it.key) } else vm.selectAllCache()
                }) {
                    Icon(
                        if (allSelected) Icons.Default.CheckBox else Icons.Default.CheckBoxOutlineBlank,
                        contentDescription = if (allSelected) tr("取消全选") else tr("全选")
                    )
                }
                if (selected.isNotEmpty()) {
                    IconButton(onClick = vm::clearSelectedCache) {
                        Icon(Icons.Default.DeleteSweep, contentDescription = tr("删除选中"))
                    }
                }
                IconButton(onClick = { showClearConfirm = true }) {
                    Icon(Icons.Default.DeleteForever, contentDescription = tr("清空全部"))
                }
            }
        }
        if (cacheList.isEmpty()) {
            EmptyState(Icons.Default.DeleteSweep, tr("没有缓存的歌曲"), description = tr("开启歌曲缓存后，播放过的歌曲会保存在这里。"))
        } else {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
                items(cacheList, key = { it.key }) { item ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clickable { vm.toggleCacheSelect(item.key) }
                            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
                    ) {
                        Artwork(item.song?.pc, size = 44.dp)
                        Column(Modifier.weight(1f)) {
                            Text(item.song?.nm ?: tr("未知歌曲"), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(
                                item.song?.ar ?: item.key,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1, overflow = TextOverflow.Ellipsis
                            )
                        }
                        Checkbox(checked = item.key in selected, onCheckedChange = { vm.toggleCacheSelect(item.key) })
                    }
                }
            }
        }
    }
}

// ========== Cookie 管理页面 ==========
@Composable
fun CookieManagerScreen(vm: PlayerViewModel, initialProvider: String = "netease", onBack: () -> Unit) {
    val state by vm.ui.collectAsState()
    var ncCookieText by remember { mutableStateOf(state.ncCookie) }
    var provider by remember { mutableStateOf(initialProvider) }
    val providers = listOf("netease" to tr("网易云音乐"), "kugou" to tr("酷狗音乐"))

    LaunchedEffect(Unit) { vm.loadNcCookie() }
    LaunchedEffect(state.ncCookie) { ncCookieText = state.ncCookie }

    DetailPage(title = tr("Cookie 管理"), onBack = onBack) {
        ChipRow(
            items = providers,
            selected = providers.first { it.first == provider },
            label = { it.second },
            onSelect = { provider = it.first },
            contentPadding = PaddingValues(0.dp)
        )
        if (provider == "kugou") {
            KugouCookieEditor(vm)
        } else {
            InlineNotice(
                if (state.ncCookie.isNotEmpty()) tr("已设置网易云 Cookie。") else tr("未设置 Cookie，将以游客身份访问。")
            )
            Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(
                    tr("在网页版网易云音乐登录后，从浏览器开发者工具复制请求头中的 Cookie 粘贴到这里，可获取更高音质和完整歌曲。"),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                OutlinedTextField(
                    value = ncCookieText,
                    onValueChange = { ncCookieText = it },
                    label = { Text(tr("网易云 Cookie")) },
                    modifier = Modifier.fillMaxWidth().height(160.dp),
                    maxLines = 6,
                    colors = NekoDefaults.textFieldColors()
                )
                if (ncCookieText.length > 200) {
                    Text(
                        tr("共 {count} 个字符", "count" to ncCookieText.length),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    Button(onClick = { vm.saveNcCookie(ncCookieText) }, modifier = Modifier.weight(1f)) { Text(tr("保存")) }
                    OutlinedButton(
                        onClick = { ncCookieText = ""; vm.saveNcCookie("") },
                        colors = NekoDefaults.outlinedButtonColors()
                    ) { Text(tr("清除")) }
                }
            }
        }
    }
}
