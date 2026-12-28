package top.nekoh2o.player.hotfix

import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.content.res.AssetManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import top.nekoh2o.player.AppVisibility
import top.nekoh2o.player.BuildConfig
import top.nekoh2o.player.update.ReleaseInfo
import top.nekoh2o.player.update.UpdateManager
import top.nekoh2o.player.update.UpdateSource
import java.io.File
import java.io.InputStream
import java.util.zip.ZipFile
import kotlin.system.exitProcess

/** 打开软件后要告诉用户的一句话。 */
internal sealed interface HotfixNews {
    data class Updated(val version: String) : HotfixNews
    data class RolledBack(val version: String, val installed: String) : HotfixNews
}

/**
 * 软件内热更新：小修复不用重新安装。
 *
 * 发布 `-fix` 版本时会多放一个补丁，里面是这一版的全部代码，用安装包的密钥签名。后台下载、核对、放好，
 * 下次启动时由 [HotfixFactory] 换上；连续两次没能正常启动就退回安装包里的代码。
 * 系统从安卓 10 起才有换代码的正规接口，更旧的系统照旧下载完整安装包。
 */
object Hotfix {
    private const val PREFS = "hotfix"
    private const val KEY_ENABLED = "enabled"
    /** 打开后过这么久没出事，就算这次启动正常。 */
    private const val SETTLED_MS = 5_000L
    /** 离开软件这么久，而且什么都没在跑，就悄悄退出，好让下次打开用上补丁。 */
    private const val IDLE_MS = 60_000L
    /** 新一点的安卓会把后台软件冻住，上面那条来不及做；离开这么久再回来，就在打开时重启。 */
    private const val AWAY_MS = 10 * 60_000L

    val supported: Boolean get() = Build.VERSION.SDK_INT >= 29

    /** 正在用的补丁版本；用的是安装包里的代码时为空。 */
    val running: String = System.getProperty(HotfixBoot.RUNNING).orEmpty()

    private lateinit var store: HotfixStore
    private var installed = BuildConfig.VERSION_NAME
    private val main by lazy { Handler(Looper.getMainLooper()) }

    private val _enabled = MutableStateFlow<Boolean?>(null)

    /** 空 = 还没问过用户。 */
    val enabled: StateFlow<Boolean?> = _enabled.asStateFlow()

    private val _ready = MutableStateFlow("")

    /** 已经放好、等下次启动生效的版本。 */
    val ready: StateFlow<String> = _ready.asStateFlow()

    private val _news = MutableStateFlow<HotfixNews?>(null)
    internal val news: StateFlow<HotfixNews?> = _news.asStateFlow()

    fun start(app: Application) {
        val saved = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        _enabled.value = if (saved.contains(KEY_ENABLED)) saved.getBoolean(KEY_ENABLED, false) else null
        if (!supported) return
        installed = UpdateManager.installedVersion(app).ifEmpty { BuildConfig.VERSION_NAME }
        store = HotfixStore(File(app.noBackupFilesDir, "hotfix"))
        val record = store.read()
        // 装了新的完整版本，旧补丁就没用了；坏版本的记录也不用留着
        if (record.base.isNotEmpty() && record.base != installed) store.write(HotfixRecord())
        _news.value = when {
            record.rolledBack.isNotEmpty() -> HotfixNews.RolledBack(record.rolledBack, installed)
            running.isNotEmpty() && record.announced != running -> HotfixNews.Updated(running)
            else -> null
        }
        _ready.value = store.read().version.takeIf { it != running }.orEmpty()
        store.clean(setOf(running, _ready.value))
        if (running.isNotEmpty()) app.registerActivityLifecycleCallbacks(StartWatch(app, record.tries))
    }

    /** 说过一次就不再说。 */
    internal fun newsShown() {
        val shown = _news.value ?: return
        _news.value = null
        store.update { if (shown is HotfixNews.Updated) it.copy(announced = shown.version) else it.copy(rolledBack = "") }
    }

    fun setEnabled(context: Context, value: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, value).apply()
        _enabled.value = value
    }

    /** 这个新版本能不能只打补丁：开着热更新、是同一个版本的修复版、以前没失败过。 */
    internal fun wants(version: String): Boolean =
        supported && ::store.isInitialized && _enabled.value == true && isFixOf(version, installed) &&
            version !in store.read().bad

    /**
     * 下载并放好补丁，成功后下次启动生效。返回 false 表示这次打不了补丁，要装完整版本。
     */
    internal suspend fun prepare(context: Context, release: ReleaseInfo, sources: List<UpdateSource>): Boolean {
        if (!wants(release.version)) return false
        if (store.read().version == release.version && store.patch(release.version).isFile) return true
        return try {
            HotfixDownload.fetch(context, release, sources, installed, store.patch(release.version))
            val saved = store.update { it.copy(version = release.version, base = installed, tries = 0) }
            if (saved) {
                _ready.value = release.version
                store.clean(setOf(running, release.version))
            }
            saved
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.i("Hotfix", "这次打不了补丁：${e.message}")
            false
        }
    }

    /** 马上重启，用上刚下好的补丁。 */
    fun restart(context: Context) {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.component ?: return
        context.startActivity(Intent.makeRestartActivityTask(intent))
        exitProcess(0)
    }

    /** 软件退到后台时调用：补丁放好了、什么都没在跑，就退出，安卓平时会一直留着后台的软件。 */
    fun onLeft(context: Context) {
        leftAt = SystemClock.elapsedRealtime()
        if (_ready.value.isEmpty()) return
        main.removeCallbacksAndMessages(LEAVE)
        val app = context.applicationContext
        val at = SystemClock.uptimeMillis() + IDLE_MS
        main.postAtTime({
            // 晚了很多才轮到，说明刚从冻住里醒来，多半是用户正在打开软件
            val late = SystemClock.uptimeMillis() - at > 5_000
            if (!late && !AppVisibility.foreground && !busy(app)) exitProcess(0)
        }, LEAVE, at)
    }

    /** 从桌面图标回到软件时调用。 */
    fun onReturned(activity: Activity) {
        val away = if (leftAt > 0) SystemClock.elapsedRealtime() - leftAt else 0
        if (_ready.value.isNotEmpty() && away > AWAY_MS && activity.intent?.action == Intent.ACTION_MAIN && !busy(activity)) restart(activity)
    }

    private val LEAVE = Any()
    private var leftAt = 0L

    /** 自己的服务只要有一个在跑，就是在放歌、下载、显示悬浮歌词之类的，不能打断。 */
    @Suppress("DEPRECATION")
    private fun busy(app: Context): Boolean = runCatching {
        (app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getRunningServices(Int.MAX_VALUE).isNotEmpty()
    }.getOrDefault(true)

    /** 3.0.0-fix.2 是 3.0.0 和 3.0.0-fix 的修复版，不是 3.0.1 的。 */
    internal fun isFixOf(version: String, installed: String): Boolean =
        HotfixStore.isVersion(version) && "-fix" in version && version.substringBefore('-') == installed.substringBefore('-')

    /**
     * 确认用补丁的这次启动正常。
     * 桌面小组件、通知按钮也会在后台启动软件，这时看不到界面，不能算成功也不能算失败。
     */
    private class StartWatch(private val app: Application, private val tries: Int) : Application.ActivityLifecycleCallbacks {
        private var opened = false
        private val settled = Runnable { done() }

        init {
            main.postDelayed({ if (!opened) record(tries - 1) }, 1_000)
        }

        private fun record(value: Int) = store.update { if (it.version == running) it.copy(tries = maxOf(0, value)) else it }

        private fun done() {
            main.removeCallbacks(settled)
            app.unregisterActivityLifecycleCallbacks(this)
            record(0)
        }

        override fun onActivityCreated(activity: Activity, state: Bundle?) {
            if (!opened) record(tries)
            opened = true
        }

        override fun onActivityResumed(activity: Activity) {
            main.postDelayed(settled, SETTLED_MS)
        }

        // 打开后马上又离开，也是正常的
        override fun onActivityStopped(activity: Activity) = done()
        override fun onActivityStarted(activity: Activity) = Unit
        override fun onActivityPaused(activity: Activity) = Unit
        override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) = Unit
        override fun onActivityDestroyed(activity: Activity) = Unit
    }

    private val patch: ZipFile? by lazy {
        if (running.isEmpty() || !::store.isInitialized) null else runCatching { ZipFile(store.patch(running)) }.getOrNull()
    }

    /** 读安装包里的附带文件：补丁里有新的就用新的。翻译、音源规则和动态歌词页面都从这里读。 */
    fun open(assets: AssetManager, path: String): InputStream {
        val zip = patch
        val entry = zip?.getEntry("assets/$path") ?: return assets.open(path)
        return zip.getInputStream(entry)
    }
}
