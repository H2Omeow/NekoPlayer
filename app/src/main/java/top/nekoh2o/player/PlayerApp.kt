package top.nekoh2o.player

import android.app.Application
import android.content.Context
import android.os.Build
import android.util.Log
import coil.ImageLoader
import coil.ImageLoaderFactory
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import top.nekoh2o.player.asr.AsrService
import top.nekoh2o.player.data.cache.MusicCache
import top.nekoh2o.player.data.local.DeviceMedia
import top.nekoh2o.player.data.local.LocalLibrary
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.net.LegacyTls
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.KugouRepository
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.repo.MusicRepository
import top.nekoh2o.player.data.stats.StatsCenter
import top.nekoh2o.player.data.storage.StorageCenter
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.diagnostics.CrashLog
import top.nekoh2o.player.hotfix.Hotfix
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.widget.Widgets

class PlayerApp : Application(), ImageLoaderFactory {

    private val scopeHandler = CoroutineExceptionHandler { _, error ->
        Log.e(TAG, "后台初始化任务失败", error)
        AppLog.error(TAG, "后台初始化任务失败", error)
    }
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.IO + scopeHandler)

    lateinit var localStore: LocalStore
        private set

    /** 这台手机上的音乐和视频。界面和播放服务共用，离开页面也接着扫描。 */
    val localLibrary by lazy { LocalLibrary(DeviceMedia(this), java.io.File(filesDir, "local-media.json"), appScope) }

    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        SystemCompat.install(this)
    }

    /** 图片也要用补过根证书的客户端，否则旧系统上封面和头像加载不出来。 */
    override fun newImageLoader(): ImageLoader = ImageLoader.Builder(this)
        .okHttpClient { OkHttpClient.Builder().withModernRoots().build() }
        // 4.4 没有它用来监听网络变化的接口
        .networkObserverEnabled(Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP)
        .build()

    override fun onCreate() {
        super.onCreate()
        if (AsrService.isHelper(this)) {
            // 识别进程只要认得语言和根证书；缓存、下载记录这些不能两个进程一起开
            runCatching { NekoI18n.initialize(this) }
            LegacyTls.init(this)
            return
        }
        AppLog.install(this)
        CrashLog.install(this)
        runCatching { Hotfix.start(this) }.onFailure { AppLog.error(TAG, "热更新初始化失败", it) }

        // 界面语言必须在 ViewModel 和任何界面文案之前初始化
        runCatching { NekoI18n.initialize(this) }
            .onFailure {
                Log.e(TAG, "语言初始化失败，使用默认语言", it)
                AppLog.error(TAG, "语言初始化失败，使用默认语言", it)
            }
        // 缓存 / 下载索引损坏时不能阻止冷启动
        runCatching { MusicCache.init(this) }
            .onFailure {
                Log.e(TAG, "音乐缓存初始化失败，将直接读取网络或本地文件", it)
                AppLog.error(TAG, "音乐缓存初始化失败，将直接读取网络或本地文件", it)
            }
        runCatching { DownloadIndex.init(this) }
            .onFailure {
                Log.e(TAG, "下载索引读取失败", it)
                AppLog.error(TAG, "下载索引读取失败", it)
            }
        localStore = LocalStore(this)
        StorageCenter.start(this, appScope)
        StatsCenter.start(this) { localStore.history.size }
        Widgets.start(this)

        // 必须同步完成：PlayerViewModel 在构造时就会创建 Repository，
        // 直接访问 ApiFactory 的 lateinit 客户端。若放到后台协程里，
        // 冷启动时可能与界面初始化竞争并抛 UninitializedPropertyAccessException。
        LegacyTls.init(this)
        runCatching { ApiFactory.init(this) }
            .onFailure {
                Log.e(TAG, "接口初始化失败", it)
                AppLog.error(TAG, "接口初始化失败", it)
            }
        runCatching { top.nekoh2o.player.data.bilibili.BiliSession.init(this) }
            .onFailure {
                Log.e(TAG, "网络层初始化失败", it)
                AppLog.error(TAG, "网络层初始化失败", it)
            }

        appScope.launch {
            runCatching { top.nekoh2o.player.data.plugins.PluginStore.initialize(this@PlayerApp) }
                .onFailure {
                    Log.e(TAG, "音源插件初始化失败", it)
                    AppLog.error(TAG, "音源插件初始化失败", it)
                }
        }

        // CookieStore 异步加载，拦截器在每次请求时读取 token
        appScope.launch {
            runCatching { CookieStore.init(this@PlayerApp) }
                .onFailure {
                    Log.e(TAG, "登录凭据初始化失败", it)
                    AppLog.error(TAG, "登录凭据初始化失败", it)
                }

            // 确保网易云有游客 Cookie
            if (!CookieStore.hasAnyCookie()) {
                runCatching { MusicRepository().ensureGuestCookie() }
                    .onFailure {
                        Log.w(TAG, "获取游客 Cookie 失败", it)
                        AppLog.warn(TAG, "获取游客 Cookie 失败", it)
                    }
            }

            // 确保酷狗有 dfid
            if (CookieStore.kgDfidValue().isEmpty()) {
                runCatching {
                    val dfid = KugouRepository().getDfid()
                    if (dfid != null) {
                        CookieStore.setKgDfid(dfid)
                    }
                }.onFailure {
                    Log.w(TAG, "获取酷狗设备标识失败", it)
                    AppLog.warn(TAG, "获取酷狗设备标识失败", it)
                }
            }
        }
    }

    companion object {
        private const val TAG = "PlayerApp"

        lateinit var instance: PlayerApp
            private set
    }

    init {
        @Suppress("LeakingThis")
        instance = this
    }
}
