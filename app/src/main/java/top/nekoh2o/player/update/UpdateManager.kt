package top.nekoh2o.player.update

import android.content.Context
import android.content.SharedPreferences
import android.os.SystemClock
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import top.nekoh2o.player.hotfix.Hotfix
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 检查更新的界面状态。 */
sealed interface UpdateState {
    data object Idle : UpdateState
    data object Checking : UpdateState
    data class UpToDate(val latest: String) : UpdateState
    data class Available(val release: ReleaseInfo) : UpdateState

    /** 正在后台下载补丁；放好了，下次打开生效。 */
    data class Patching(val version: String) : UpdateState
    data class Patched(val version: String) : UpdateState
    data class Failed(val reason: String) : UpdateState
}

/**
 * 检查更新的入口：「关于」页手动检查，启动时按设置自动检查。
 *
 * 每次打开软件自动检查一次，网络失败静默；被「忽略此版本」的版本不再自动弹出，手动检查仍会显示。
 * 这些记录只在本机，不参与云同步。
 */
object UpdateManager {
    private const val PREFS = "update_check"
    private const val KEY_AUTO = "auto_check"
    private const val KEY_IGNORED = "ignored_version"
    private const val KEY_SOURCE = "source"
    private const val KEY_CUSTOM = "custom_mirror"

    /** 「更新源」设置的取值：自动、自定义，其余是 [UpdateSource.id]。 */
    const val SOURCE_AUTO = "auto"
    const val SOURCE_CUSTOM = "custom"

    /** 软件一直在后台没退出时，隔这么久再切回来也算「重新打开」。 */
    private const val REOPEN_AFTER_MS = 60 * 60 * 1000L
    private var lastAutoCheckAt = 0L

    private val _state = MutableStateFlow<UpdateState>(UpdateState.Idle)
    val state: StateFlow<UpdateState> = _state.asStateFlow()

    /** 自动检查发现的新版本：由主界面弹窗展示，展示后清空。 */
    private val _prompt = MutableStateFlow<ReleaseInfo?>(null)
    val prompt: StateFlow<ReleaseInfo?> = _prompt.asStateFlow()

    private val _autoCheck = MutableStateFlow<Boolean?>(null)

    /** 当前「更新源」选择与自定义镜像前缀。 */
    data class SourceSetting(val choice: String = SOURCE_AUTO, val customPrefix: String = "")

    private val _source = MutableStateFlow<SourceSetting?>(null)

    var checker: UpdateChecker = UpdateChecker()

    private fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun autoCheckEnabled(context: Context): StateFlow<Boolean?> {
        if (_autoCheck.value == null) _autoCheck.value = prefs(context).getBoolean(KEY_AUTO, true)
        return _autoCheck.asStateFlow()
    }

    fun setAutoCheck(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_AUTO, enabled).apply()
        _autoCheck.value = enabled
    }

    fun sourceSetting(context: Context): StateFlow<SourceSetting?> {
        if (_source.value == null) {
            val p = prefs(context)
            _source.value = SourceSetting(
                p.getString(KEY_SOURCE, SOURCE_AUTO) ?: SOURCE_AUTO,
                p.getString(KEY_CUSTOM, "").orEmpty()
            )
        }
        return _source.asStateFlow()
    }

    /** 选择更新源；选自定义时 [customPrefix] 必须已经过 [UpdateChecker.normalizePrefix]。 */
    fun setSource(context: Context, choice: String, customPrefix: String? = null) {
        val current = sourceSetting(context).value ?: SourceSetting()
        val next = current.copy(choice = choice, customPrefix = customPrefix ?: current.customPrefix)
        prefs(context).edit().putString(KEY_SOURCE, next.choice).putString(KEY_CUSTOM, next.customPrefix).apply()
        _source.value = next
    }

    fun customSource(prefix: String) = UpdateSource(SOURCE_CUSTOM, prefix.removePrefix("https://").removePrefix("http://").trimEnd('/'), prefix)

    /** 下载时可选的全部来源：直连、内置镜像，以及填过的自定义镜像。 */
    fun allSources(setting: SourceSetting): List<UpdateSource> =
        listOf(UpdateChecker.DIRECT) + UpdateChecker.MIRRORS +
            listOfNotNull(setting.customPrefix.takeIf { it.isNotEmpty() }?.let(::customSource))

    private val builtIn = listOf(UpdateChecker.DIRECT) + UpdateChecker.MIRRORS

    /** 检查时依次尝试的来源：自动 = 直连 → 内置镜像（与桌面端一致，不含自定义）；选了某一个就只用它。 */
    internal fun sourcesFor(setting: SourceSetting): List<UpdateSource> = when (setting.choice) {
        SOURCE_AUTO -> builtIn
        SOURCE_CUSTOM -> listOfNotNull(setting.customPrefix.takeIf { it.isNotEmpty() }?.let(::customSource))
            .ifEmpty { builtIn }
        else -> builtIn.filter { it.id == setting.choice }.ifEmpty { builtIn }
    }

    private fun sources(context: Context) = sourcesFor(sourceSetting(context).value ?: SourceSetting())

    /** 正在运行的版本；打了补丁时比装着的新。 */
    fun currentVersion(context: Context): String = Hotfix.running.ifEmpty { installedVersion(context) }

    fun installedVersion(context: Context): String = runCatching {
        context.packageManager.getPackageInfo(context.packageName, 0).versionName
    }.getOrNull().orEmpty()

    /** 是否该自动检查：开关打开，且是新打开的界面，或离上次检查已经很久（[elapsedMs] 为空 = 还没查过）。 */
    internal fun shouldAutoCheck(enabled: Boolean, newlyOpened: Boolean, elapsedMs: Long?): Boolean =
        enabled && (newlyOpened || elapsedMs == null || elapsedMs >= REOPEN_AFTER_MS)

    /** 自动检查是否要弹窗：比当前新，且不是用户忽略过的版本。 */
    internal fun shouldPrompt(latest: String, current: String, ignored: String?): Boolean =
        UpdateChecker.isNewer(latest, current) && latest != ignored

    /** 手动检查：结果写进 [state]，忽略过的版本也照常显示。 */
    suspend fun checkNow(context: Context) {
        if (_state.value == UpdateState.Checking || _state.value is UpdateState.Patching) return
        val before = _state.value
        _state.value = UpdateState.Checking
        _state.value = try {
            val release = checker.latest(sources(context))
            if (!UpdateChecker.isNewer(release.version, currentVersion(context))) UpdateState.UpToDate(release.version)
            else if (patch(context, release)) UpdateState.Patched(release.version)
            else UpdateState.Available(release)
        } catch (e: CancellationException) {
            // 离开了关于页：检查没做完，不能一直停在「正在检查…」，否则再也点不了
            _state.value = before
            throw e
        } catch (e: Exception) {
            Log.w("UpdateManager", "检查更新失败", e)
            UpdateState.Failed(reasonOf(e))
        }
    }

    /** 打开软件后自动检查：不满足条件直接返回，失败不打扰用户。 */
    suspend fun autoCheck(context: Context, newlyOpened: Boolean) {
        val p = prefs(context)
        val now = SystemClock.elapsedRealtime()
        val elapsed = lastAutoCheckAt.takeIf { it > 0 }?.let { now - it }
        if (!shouldAutoCheck(p.getBoolean(KEY_AUTO, true), newlyOpened, elapsed)) return
        if (_state.value is UpdateState.Patching) return
        lastAutoCheckAt = now
        UpdateInstaller.cleanUp(context, currentVersion(context))
        try {
            val release = checker.latest(sources(context))
            val current = currentVersion(context)
            if (UpdateChecker.isNewer(release.version, current)) {
                if (patch(context, release)) {
                    _state.value = UpdateState.Patched(release.version)
                    return
                }
                _state.value = UpdateState.Available(release)
                if (shouldPrompt(release.version, current, p.getString(KEY_IGNORED, null))) _prompt.value = release
            }
        } catch (e: CancellationException) {
            if (_state.value is UpdateState.Patching) _state.value = UpdateState.Idle
            throw e
        } catch (e: Exception) {
            Log.i("UpdateManager", "自动检查更新失败：${e.message}")
        }
    }

    /** 小修复直接在后台打补丁，打不了才让用户装完整的新版本。 */
    private suspend fun patch(context: Context, release: ReleaseInfo): Boolean {
        if (!Hotfix.wants(release.version)) return false
        _state.value = UpdateState.Patching(release.version)
        return Hotfix.prepare(context.applicationContext, release, sources(context))
    }

    fun ignore(context: Context, version: String) {
        prefs(context).edit().putString(KEY_IGNORED, version).apply()
        dismissPrompt()
    }

    /** 收起到后台的下载完成了：重新弹出，让用户点安装。 */
    internal fun promptAgain(release: ReleaseInfo) {
        _prompt.value = release
    }

    fun dismissPrompt() {
        _prompt.value = null
    }

    private fun reasonOf(e: Exception): String = when (e) {
        is java.net.UnknownHostException, is java.net.ConnectException, is java.io.InterruptedIOException,
        is javax.net.ssl.SSLException ->
            tr("连不上 GitHub 和镜像，请检查网络，或在「更新源」里换一个镜像")
        else -> e.message?.takeIf { it.isNotBlank() } ?: tr("检查更新失败")
    }
}
