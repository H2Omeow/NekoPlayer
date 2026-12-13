package top.nekoh2o.player.update

import android.content.Context
import android.content.SharedPreferences
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 检查更新的界面状态。 */
sealed interface UpdateState {
    data object Idle : UpdateState
    data object Checking : UpdateState
    data class UpToDate(val latest: String) : UpdateState
    data class Available(val release: ReleaseInfo) : UpdateState
    data class Failed(val reason: String) : UpdateState
}

/**
 * 检查更新的入口：「关于」页手动检查，启动时按设置自动检查。
 *
 * 自动检查一天最多一次，网络失败静默；被「忽略此版本」的版本不再自动弹出，手动检查仍会显示。
 * 这些记录只在本机，不参与云同步。
 */
object UpdateManager {
    private const val PREFS = "update_check"
    private const val KEY_AUTO = "auto_check"
    private const val KEY_LAST = "last_check_at"
    private const val KEY_IGNORED = "ignored_version"
    private const val KEY_SOURCE = "source"
    private const val KEY_CUSTOM = "custom_mirror"

    /** 「更新源」设置的取值：自动、自定义，其余是 [UpdateSource.id]。 */
    const val SOURCE_AUTO = "auto"
    const val SOURCE_CUSTOM = "custom"
    const val AUTO_INTERVAL_MS = 24 * 60 * 60 * 1000L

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

    fun currentVersion(context: Context): String = runCatching {
        context.packageManager.getPackageInfo(context.packageName, 0).versionName
    }.getOrNull().orEmpty()

    /** 是否该自动检查：开关打开，且距上次检查满 [AUTO_INTERVAL_MS]（时间被调回过去也算满）。 */
    internal fun shouldAutoCheck(enabled: Boolean, lastCheckAt: Long, now: Long): Boolean =
        enabled && (lastCheckAt <= 0 || now < lastCheckAt || now - lastCheckAt >= AUTO_INTERVAL_MS)

    /** 自动检查是否要弹窗：比当前新，且不是用户忽略过的版本。 */
    internal fun shouldPrompt(latest: String, current: String, ignored: String?): Boolean =
        UpdateChecker.isNewer(latest, current) && latest != ignored

    /** 手动检查：结果写进 [state]，忽略过的版本也照常显示。 */
    suspend fun checkNow(context: Context) {
        if (_state.value == UpdateState.Checking) return
        _state.value = UpdateState.Checking
        _state.value = try {
            val release = checker.latest(sources(context))
            prefs(context).edit().putLong(KEY_LAST, System.currentTimeMillis()).apply()
            if (UpdateChecker.isNewer(release.version, currentVersion(context))) UpdateState.Available(release)
            else UpdateState.UpToDate(release.version)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w("UpdateManager", "检查更新失败", e)
            UpdateState.Failed(reasonOf(e))
        }
    }

    /** 启动后自动检查：不满足条件直接返回，失败不打扰用户。 */
    suspend fun autoCheck(context: Context) {
        val p = prefs(context)
        val now = System.currentTimeMillis()
        if (!shouldAutoCheck(p.getBoolean(KEY_AUTO, true), p.getLong(KEY_LAST, 0), now)) return
        try {
            val release = checker.latest(sources(context))
            p.edit().putLong(KEY_LAST, now).apply()
            val current = currentVersion(context)
            if (UpdateChecker.isNewer(release.version, current)) {
                _state.value = UpdateState.Available(release)
                if (shouldPrompt(release.version, current, p.getString(KEY_IGNORED, null))) _prompt.value = release
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.i("UpdateManager", "自动检查更新失败：${e.message}")
        }
    }

    fun ignore(context: Context, version: String) {
        prefs(context).edit().putString(KEY_IGNORED, version).apply()
        dismissPrompt()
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
