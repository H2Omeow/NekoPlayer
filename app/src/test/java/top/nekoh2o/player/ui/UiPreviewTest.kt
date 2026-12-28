package top.nekoh2o.player.ui

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import android.graphics.drawable.BitmapDrawable
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.currentComposer
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import coil.Coil
import coil.ImageLoader
import coil.compose.AsyncImage
import coil.decode.DataSource
import coil.request.ImageResult
import coil.request.SuccessResult
import androidx.compose.ui.graphics.nativeCanvas
import top.nekoh2o.player.audio.SPECTRUM_BANDS
import top.nekoh2o.player.audio.SpectrumAnalyzer
import top.nekoh2o.player.audio.SpectrumMotion
import top.nekoh2o.player.data.model.SpectrumSettings
import top.nekoh2o.player.data.model.SpectrumStyle
import top.nekoh2o.player.data.model.SpectrumTheme
import top.nekoh2o.player.data.model.spectrumColors
import top.nekoh2o.player.ui.components.SpectrumPainter
import top.nekoh2o.player.ui.screens.SpectrumScreen
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import top.nekoh2o.player.data.stats.SampleStats
import top.nekoh2o.player.data.stats.StatDates
import top.nekoh2o.player.data.stats.StatItem
import top.nekoh2o.player.data.stats.StatKind
import top.nekoh2o.player.data.stats.StatRange
import top.nekoh2o.player.data.stats.StatSpan
import top.nekoh2o.player.data.stats.StatsData
import top.nekoh2o.player.data.stats.statsReport
import top.nekoh2o.player.ui.screens.stats.StatsContent
import top.nekoh2o.player.ui.screens.stats.StatsImage
import top.nekoh2o.player.ui.screens.stats.StatsOrigin
import com.google.gson.Gson
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runner.notification.RunNotifier
import org.junit.runners.model.FrameworkMethod
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowChoreographer
import top.nekoh2o.player.data.bilibili.BiliChapter
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.BiliSubtitle
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.FestivalZone
import top.nekoh2o.player.data.festival.GiftStatus
import top.nekoh2o.player.data.festival.MidnightPlan
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.festival.NetworkTime
import top.nekoh2o.player.data.festival.NewYearGifts
import top.nekoh2o.player.data.festival.NewYearLot
import top.nekoh2o.player.data.local.FakeFinder
import top.nekoh2o.player.data.local.LocalFolder
import top.nekoh2o.player.data.local.LocalLibrary
import top.nekoh2o.player.data.local.LocalLibraryState
import top.nekoh2o.player.data.local.MediaAccess
import top.nekoh2o.player.data.local.ScanProgress
import top.nekoh2o.player.data.local.sampleFile
import top.nekoh2o.player.data.model.AppSettings
import top.nekoh2o.player.data.model.FestivalTheme
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.LyricPreset
import top.nekoh2o.player.data.model.LyricStyle
import top.nekoh2o.player.data.model.LyricWord
import top.nekoh2o.player.data.model.PersonalizedItem
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.model.User
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.data.plugins.PluginStore
import top.nekoh2o.player.data.repo.LyricOrigin
import top.nekoh2o.player.data.repo.VideoDownloadChoice
import top.nekoh2o.player.data.repo.VideoDownloadPhase
import top.nekoh2o.player.data.repo.VideoDownloadRequest
import top.nekoh2o.player.data.repo.VideoDownloadTask
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.LyricDraft
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.local.DeniedDialog
import top.nekoh2o.player.ui.local.InfoDialog
import top.nekoh2o.player.ui.local.LocalMediaContent
import top.nekoh2o.player.ui.local.LocalMediaModel
import top.nekoh2o.player.ui.local.LocalMediaState
import top.nekoh2o.player.ui.local.LocalSongMenu
import top.nekoh2o.player.ui.local.MissingDialog
import top.nekoh2o.player.ui.local.PermissionDialog
import top.nekoh2o.player.ui.local.SourcesDialog
import top.nekoh2o.player.ui.screens.LyricSaveDialog
import top.nekoh2o.player.ui.screens.LyricControls
import top.nekoh2o.player.ui.screens.ProgressBar
import top.nekoh2o.player.recognize.ListenStage
import top.nekoh2o.player.recognize.ListenState
import top.nekoh2o.player.recognize.RecognizedSong
import top.nekoh2o.player.R
import top.nekoh2o.player.recognize.SoundSource
import top.nekoh2o.player.playback.NowPlaying
import top.nekoh2o.player.widget.WidgetCover
import top.nekoh2o.player.widget.WidgetLyric
import top.nekoh2o.player.widget.WidgetSize
import top.nekoh2o.player.widget.WidgetViews
import top.nekoh2o.player.widget.Widgets
import top.nekoh2o.player.ui.screens.RecognizeContent
import top.nekoh2o.player.ui.screens.video.bleed
import top.nekoh2o.player.ui.screens.video.BufferingHint
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.ui.screens.LyricEditorContent
import top.nekoh2o.player.ui.screens.LyricFooter
import top.nekoh2o.player.ui.screens.LyricLookScreen
import top.nekoh2o.player.ui.screens.LyricTuningPanel
import top.nekoh2o.player.ui.screens.VideoTaskRow
import top.nekoh2o.player.ui.screens.video.VideoDownloadDialog
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialProfile
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.data.social.SocialFeedItem
import top.nekoh2o.player.data.social.SocialListening
import top.nekoh2o.player.data.social.SocialPlay
import top.nekoh2o.player.data.social.SocialPlaylist
import top.nekoh2o.player.data.social.SocialPreferences
import top.nekoh2o.player.data.social.SocialShare
import top.nekoh2o.player.data.social.SocialAttachment
import top.nekoh2o.player.data.social.SocialDiscoverResp
import top.nekoh2o.player.data.social.SocialHotSong
import top.nekoh2o.player.data.social.SocialImage
import top.nekoh2o.player.data.social.SocialNotice
import top.nekoh2o.player.data.social.SocialNoticeAbout
import top.nekoh2o.player.data.social.SocialQuote
import top.nekoh2o.player.data.social.SocialReply
import top.nekoh2o.player.data.social.SocialReplyParent
import top.nekoh2o.player.data.storage.MemoryShelf
import top.nekoh2o.player.data.storage.STORAGE_MEGABYTE
import top.nekoh2o.player.data.storage.StorageBook
import top.nekoh2o.player.data.storage.StorageItem
import top.nekoh2o.player.data.storage.StorageKeeper
import top.nekoh2o.player.data.storage.StorageKind
import top.nekoh2o.player.data.storage.StorageOrder
import top.nekoh2o.player.data.storage.StorageRule
import top.nekoh2o.player.data.storage.StorageShelf
import top.nekoh2o.player.data.store.VideoHistoryStore
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.data.store.WatchEntry
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudWallpaper
import top.nekoh2o.player.data.cloud.NewCategoryQuota
import top.nekoh2o.player.data.cloud.SharedCloudFile
import top.nekoh2o.player.data.wallpaper.WallpaperCatalog
import top.nekoh2o.player.data.wallpaper.WallpaperCategory
import top.nekoh2o.player.data.wallpaper.WallpaperRig
import top.nekoh2o.player.data.wallpaper.site
import top.nekoh2o.player.ui.screens.wallpaper.AddWallpaperDialog
import top.nekoh2o.player.ui.screens.wallpaper.ShareWallpaperDialog
import top.nekoh2o.player.ui.screens.wallpaper.SharedWallpaperDialog
import top.nekoh2o.player.ui.screens.wallpaper.WallpaperDialog
import top.nekoh2o.player.ui.screens.wallpaper.WallpaperScreen
import androidx.compose.foundation.layout.requiredHeight
import top.nekoh2o.player.ui.components.ColorPickerDialog
import top.nekoh2o.player.ui.components.DetailPage
import top.nekoh2o.player.ui.components.LocalSongExtras
import top.nekoh2o.player.ui.components.LocalSongShareHandler
import top.nekoh2o.player.ui.components.ScreenHeader
import top.nekoh2o.player.ui.components.SongActions
import top.nekoh2o.player.ui.festival.FestivalTimeSheet
import top.nekoh2o.player.ui.festival.GiftList
import top.nekoh2o.player.ui.festival.LinePicker
import top.nekoh2o.player.ui.festival.LotCard
import top.nekoh2o.player.ui.festival.MidnightContent
import top.nekoh2o.player.ui.festival.MidnightStyle
import top.nekoh2o.player.ui.festival.NewYearCard
import top.nekoh2o.player.ui.festival.NewYearExtras
import top.nekoh2o.player.ui.festival.SealedEnvelope
import top.nekoh2o.player.ui.festival.SongPicker
import top.nekoh2o.player.ui.nav.MainLayout
import top.nekoh2o.player.ui.nav.MiniPlayer
import top.nekoh2o.player.ui.nav.Tab as NavTab
import top.nekoh2o.player.ui.screens.FestivalThemeSetting
import top.nekoh2o.player.ui.screens.FullPlayerContent
import top.nekoh2o.player.ui.screens.HomeContent
import top.nekoh2o.player.ui.screens.LibraryTab
import top.nekoh2o.player.ui.screens.MineCallbacks
import top.nekoh2o.player.ui.screens.MineContent
import top.nekoh2o.player.ui.screens.MusicCallbacks
import top.nekoh2o.player.ui.screens.MusicContent
import top.nekoh2o.player.ui.screens.SubscriptionCard
import top.nekoh2o.player.ui.screens.SourcePanel
import top.nekoh2o.player.data.repo.CitAccess
import top.nekoh2o.player.data.repo.CitSource
import top.nekoh2o.player.data.repo.CitState
import top.nekoh2o.player.ui.screens.musicSources
import top.nekoh2o.player.ui.screens.PlayerControls
import top.nekoh2o.player.ui.components.NekoTab
import top.nekoh2o.player.asr.AsrModel
import top.nekoh2o.player.asr.GenerateJob
import top.nekoh2o.player.extension.ExtensionState
import top.nekoh2o.player.ui.screens.AboutSettings
import top.nekoh2o.player.ui.screens.AsrModelRow
import top.nekoh2o.player.ui.screens.AsrModelsContent
import top.nekoh2o.player.ui.screens.GenerateProgress
import top.nekoh2o.player.ui.screens.NeedExtensionDialog
import top.nekoh2o.player.ui.screens.SettingsHome
import top.nekoh2o.player.ui.screens.TileList
import top.nekoh2o.player.ui.screens.WidgetList
import top.nekoh2o.player.ui.screens.storage.StorageActions
import top.nekoh2o.player.ui.screens.storage.StorageScreen
import top.nekoh2o.player.ui.screens.storage.kindLabel
import top.nekoh2o.player.ui.screens.video.CollapsingPlayerLayout
import top.nekoh2o.player.ui.screens.video.ContinueBar
import top.nekoh2o.player.ui.screens.video.ContinueBarHeight
import top.nekoh2o.player.ui.screens.video.DanmakuOverlay
import top.nekoh2o.player.ui.screens.video.CommentActions
import top.nekoh2o.player.ui.screens.video.CommentsState
import top.nekoh2o.player.ui.screens.video.HomeFeedState
import top.nekoh2o.player.ui.screens.video.LibraryKind
import top.nekoh2o.player.ui.screens.video.LibraryState
import top.nekoh2o.player.ui.screens.video.LocalVideoMusic
import top.nekoh2o.player.ui.screens.video.SearchPageState
import top.nekoh2o.player.ui.screens.video.SubtitleMenu
import top.nekoh2o.player.ui.screens.video.SubtitleText
import top.nekoh2o.player.ui.screens.video.chromeHeight
import top.nekoh2o.player.ui.screens.video.UpPageState
import top.nekoh2o.player.ui.screens.video.VideoLibraryScreen
import top.nekoh2o.player.ui.screens.video.VideoMusicActions
import top.nekoh2o.player.ui.screens.video.VideoProfileScreen
import top.nekoh2o.player.ui.screens.video.VideoSearchScreen
import top.nekoh2o.player.data.bilibili.LiveEvent
import top.nekoh2o.player.data.bilibili.LiveSamples
import top.nekoh2o.player.data.bilibili.SearchKind
import top.nekoh2o.player.ui.screens.video.ArticlePageState
import top.nekoh2o.player.ui.screens.video.ArticleScreen
import top.nekoh2o.player.ui.screens.video.live.LiveHome
import top.nekoh2o.player.ui.screens.video.live.LiveHomeState
import top.nekoh2o.player.ui.screens.video.live.LiveRoomContent
import top.nekoh2o.player.ui.screens.video.VideoUpScreen
import top.nekoh2o.player.ui.screens.video.commentItems
import top.nekoh2o.player.ui.nav.VideoMiniPlayer
import top.nekoh2o.player.ui.screens.UpdateDialogContent
import top.nekoh2o.player.ui.theme.NekoSpace
import top.nekoh2o.player.update.InstallState
import top.nekoh2o.player.update.ReleaseInfo
import top.nekoh2o.player.update.UpdateChecker
import top.nekoh2o.player.ui.screens.video.PlayerChrome
import top.nekoh2o.player.ui.screens.video.PlayerCollapseState
import top.nekoh2o.player.ui.screens.video.VideoDetailScreen
import top.nekoh2o.player.ui.screens.video.VideoHomeContent
import top.nekoh2o.player.ui.screens.video.VideoNow
import top.nekoh2o.player.ui.screens.video.VideoStart
import top.nekoh2o.player.ui.screens.cloud.CloudSample
import top.nekoh2o.player.ui.screens.cloud.CloudTab
import top.nekoh2o.player.ui.screens.cloud.PublicDialogSample
import top.nekoh2o.player.ui.screens.greeting
import top.nekoh2o.player.ui.social.ChatScreen
import top.nekoh2o.player.ui.social.DiscoverTab
import top.nekoh2o.player.ui.social.FeedTab
import top.nekoh2o.player.ui.social.FrameDialog
import top.nekoh2o.player.ui.social.NoticeBell
import top.nekoh2o.player.ui.social.PickedImage
import top.nekoh2o.player.ui.social.PostContent
import top.nekoh2o.player.ui.social.PostDraft
import top.nekoh2o.player.ui.social.PanelContent
import top.nekoh2o.player.ui.social.PublishState
import top.nekoh2o.player.ui.social.SocialHost
import top.nekoh2o.player.ui.social.SocialPanel
import top.nekoh2o.player.ui.social.SocialUiState
import top.nekoh2o.player.ui.social.SocialViewModel
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoTheme
import top.nekoh2o.player.ui.viewmodel.SearchResult
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import java.io.IOException
import java.io.PrintWriter
import java.io.StringWriter
import java.lang.reflect.InvocationTargetException
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI
import java.time.Duration
import java.util.concurrent.CopyOnWriteArrayList
import java.util.zip.CRC32
import java.util.zip.Deflater
import java.util.zip.DeflaterOutputStream
import kotlin.math.abs

/**
 * 把主要 Compose 页面渲染成 PNG，没有模拟器/真机时用来人工检查界面：
 *
 *   NEKO_UI_PREVIEW_DIR=/tmp/neko-preview ./gradlew \
 *     --init-script ui-preview.init.gradle :app:testDebugUnitTest --tests 'top.nekoh2o.player.ui.UiPreviewTest'
 *
 * init 脚本只做一件事：`android.testOptions.unitTests.includeAndroidResources = true`。
 * Material3 的文案、media3 的布局和内置音源 assets 都要靠它，构建文件本身不改。
 *
 * - 没设 NEKO_UI_PREVIEW_DIR 时整类跳过，不创建 Robolectric 沙箱（和 desktop_flutter 的 ui_preview_test 一样）。
 * - 不创建真正的 PlayerViewModel：页面都用无状态入口 + 本地假数据渲染；少数只有 private 入口的页面用反射调用。
 * - 不联网：图片由假的 Coil 拦截器现画，B 站接口由假的 OkHttp 拦截器返回固定 JSON；
 *   另外把默认 ProxySelector 指到 127.0.0.1:9，漏网的请求会立即失败并记进日志。
 * - 每个页面单独 try/catch，一个页面失败不影响其它页面；结果写在输出目录的 _log-*.txt。
 * - 设 NEKO_UI_PREVIEW_LANG=en（或 ja、zh-TW）可以看别的语言有没有被挤、被截断。
 */
@RunWith(UiPreviewTest.PreviewRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class UiPreviewTest {

    /** 没设输出目录时直接把每个用例标成跳过，连沙箱都不建。 */
    class PreviewRunner(testClass: Class<*>) : RobolectricTestRunner(testClass) {
        override fun runChild(method: FrameworkMethod, notifier: RunNotifier) {
            if (OUTPUT == null) notifier.fireTestIgnored(describeChild(method))
            else super.runChild(method, notifier)
        }
    }

    private enum class Variant(val wallpaper: Boolean) { DARK(false), WALLPAPER(true) }

    private lateinit var app: Application
    private lateinit var outDir: File
    private val log = StringBuilder()
    private val failures = mutableListOf<String>()

    @Before
    fun setUp() {
        app = RuntimeEnvironment.getApplication()
        outDir = File(OUTPUT!!).apply { mkdirs() }
        // 播放页有一直在动的加载圈；默认的 Choreographer 立即执行帧回调，主线程会永远空不下来
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        NetworkGuard.install()
        Coil.setImageLoader(ImageLoader.Builder(app).components { add(FakeImages) }.build())
    }

    @After
    fun tearDown() {
        NetworkGuard.uninstall()
    }

    @Test
    @Config(qualifiers = "zh-rCN-w411dp-h891dp-port-xhdpi")
    fun phone() = renderAll("phone", listOf(Variant.DARK, Variant.WALLPAPER))

    @Test
    @Config(qualifiers = "zh-rCN-w800dp-h1280dp-port-xhdpi")
    fun tabletPortrait() = renderAll("tablet-port", listOf(Variant.DARK))

    @Test
    @Config(qualifiers = "zh-rCN-w1280dp-h800dp-land-xhdpi")
    fun tabletLandscape() = renderAll("tablet-land", listOf(Variant.DARK))

    // ==================== 页面清单 ====================

    /** 分享用的长图。 */
    @Test
    @Config(qualifiers = "zh-rCN-w411dp-h891dp-port-xhdpi")
    fun statsShare() {
        if (ONLY.isNotEmpty() && ONLY.none { it in "stats-share" }) return
        val data = SampleStats.data(Fake.uiState().run { favorites + history })
        val report = statsReport(data, StatKind.MUSIC, StatRange.of(StatSpan.MONTH, 0, 20261218), 20261218)
        File(outDir, "stats-share.png").outputStream().use { StatsImage.draw(report, 20261218).compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
    }

    /** 听起来像一首歌的声音走了半秒多以后的样子。 */
    private fun sampleMotion() = SpectrumMotion().also { motion ->
        val analyzer = SpectrumAnalyzer(44100)
        val bands = DoubleArray(SPECTRUM_BANDS)
        val tones = doubleArrayOf(220.0, 277.0, 330.0, 554.0, 880.0, 1320.0, 2210.0, 3100.0, 4700.0, 7300.0)
        repeat(40) { frame ->
            val last = ((3.1 - (39 - frame) / 60.0) * 44100).toInt()
            val samples = ShortArray(analyzer.size) {
                val t = (last - analyzer.size + it) / 44100.0
                var value = 0.45 * kotlin.math.sin(2 * Math.PI * 58 * t) * kotlin.math.exp(-(t % 0.5) * 9) + 0.22 * kotlin.math.sin(2 * Math.PI * 110 * t)
                tones.forEachIndexed { index, hertz -> value += 0.11 / (1 + index * 0.35) * kotlin.math.sin(2 * Math.PI * hertz * t) }
                (value * 24000).toInt().toShort()
            }
            analyzer.analyze(samples, bands)
            motion.step(bands, 1 / 60.0, 0.5)
        }
    }

    private fun renderAll(size: String, variants: List<Variant>) {
        prepareSingletons()
        val state = Fake.uiState()
        val video = VideoRepository(BiliClient(FakeBili.client()))
        val history = VideoHistoryStore(app)
        val account = BiliSession.account.value

        for (variant in variants) {
            val v = variant.name.lowercase()
            val s = if (variant.wallpaper) state.copy(wallpaperUrl = Fake.WALLPAPER) else state

            shoot("$size-home-$v") {
                AppFrame(variant, NavTab.HOME, s) {
                    HomeContent(s, greeting(21), Fake.actions, {}, {}, {}, {})
                }
            }
            shoot("$size-music-$v") {
                AppFrame(variant, NavTab.MUSIC, s) {
                    MusicContent(s, musicSources(PluginStore.state.value), Fake.actions, Fake.musicCallbacks)
                }
            }
            val sources = musicSources(PluginStore.state.value)
            for ((name, access) in listOf("ok" to CitAccess.OK, "busy" to CitAccess.OK, "login" to CitAccess.LOGIN, "sponsor" to CitAccess.SPONSOR)) {
                shoot("$size-cit-$name-$v") {
                    AppFrame(variant, NavTab.MUSIC, s) {
                        MusicContent(
                            s.copy(musicSource = "cit:kg", recPlaylists = emptyList(), recSongs = CitSource.tag("cit:kg", s.recSongs)),
                            sources, Fake.actions, Fake.musicCallbacks,
                            CitState(
                                access, if (name == "busy") 50 else 18, 50,
                                if (name == "busy") System.currentTimeMillis() + 23_000 else 0,
                                "Cit 没有找到这首歌，换个来源试试".takeIf { name == "ok" }
                            )
                        )
                    }
                }
            }
            for (access in listOf(CitAccess.OK, CitAccess.CLOSED)) shoot("$size-cit-sources-${access.name.lowercase()}-$v") {
                NekoTheme {
                    androidx.compose.material3.Surface(Modifier.fillMaxSize(), color = NekoSolid.sheet) {
                        SourcePanel(sources, "cit:wy", CitState(access, 18, 50), {}, {})
                    }
                }
            }
            shoot("$size-video-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    VideoHomeContent(
                        state = remember { HomeFeedState(video, scope) }, account = account, history = history,
                        historyVersion = 0, onOpenVideo = { _, _, _ -> }, onOpenUp = {}, onOpenSearch = {},
                        onOpenProfile = {}, onLogin = {}
                    )
                }
            }
            shoot("$size-video-detail-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    CompositionLocalProvider(LocalVideoMusic provides Fake.videoMusic) { VideoDetailScreen(
                        bvid = Fake.bvid(0), start = VideoStart(), settings = VideoSettings(), repo = video,
                        account = account, onBack = {}, onOpenVideo = {}, onOpenUp = {}, onLogin = {}, onOpenDanmakuSettings = {},
                        onOpenPlayerSettings = {}, onToggleDanmaku = {}, onToggleAutoPlay = {}, onSubtitle = {}
                    ) }
                }
            }
            shoot("$size-video-comments-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    val comments = remember { CommentsState(video, scope).apply { open(1) } }
                    LazyColumn(Modifier.fillMaxSize()) {
                        commentItems(comments, CommentActions({}, { _, _ -> }, {}, {}, { _, _ -> }))
                    }
                }
            }
            shoot("$size-video-suggest-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    VideoSearchScreen(remember { SearchPageState("", video, scope).apply { type("周") } }, {}, {}, {})
                }
            }
            for ((tab, name) in listOf(0 to "up", 1 to "up-dynamics")) shoot("$size-video-$name-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    val page = remember { UpPageState(300_000L, video, scope).apply { this.tab = tab } }
                    VideoUpScreen(page, true, {}, {}, {}, {})
                }
            }
            for (kind in listOf(LibraryKind.HISTORY, LibraryKind.FAVORITES)) shoot("$size-video-${kind.name.lowercase()}-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    CompositionLocalProvider(LocalVideoMusic provides Fake.videoMusic) {
                        VideoLibraryScreen(remember { LibraryState(kind, Fake.BILI_MID, video, scope) }, {}, { _, _ -> }, {})
                    }
                }
            }
            shoot("$size-live-home-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    LiveHome(remember { LiveHomeState(video, scope) }, true, {}, {}, {}, Modifier.bleed(NekoSpace.lg)) {}
                }
            }
            for ((name, status) in listOf("room" to 1, "room-offline" to 0)) shoot("$size-live-$name-$v", rounds = 40) {
                FakeBili.liveStatus = status
                val context = androidx.compose.ui.platform.LocalContext.current
                val room = remember { VideoNow.openLive(context, 5000L + status, video) }
                androidx.compose.runtime.LaunchedEffect(room.room) {
                    if (room.room != null && status == 1) room.receive(listOf(
                        LiveEvent.Danmaku(0, "夜***", "前方高能"), LiveEvent.Danmaku(0, "橘***", "第一次来，请问这个播放器在哪里能下载到呀，想装在旧手机上试试看", guardLevel = 3),
                        LiveEvent.Gift("阿黄", "小花花", 5), LiveEvent.Danmaku(0, "纸***", "这歌好听"),
                        LiveEvent.SuperChat(8, 0, "夜猫子", "", 50, "祝直播间越办越好", 4_000_000_000L), LiveEvent.Enter("新来的朋友")
                    ))
                }
                AppFrame(variant, NavTab.VIDEO, s) {
                    LiveRoomContent(room, VideoSettings(), true, {}, {}, {}, {}, {}, {})
                }
            }
            for (kind in SearchKind.entries.drop(1).take(4)) shoot("$size-live-search-${kind.name.lowercase()}-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    VideoSearchScreen(remember { SearchPageState("猫", video, scope).apply { show(kind) } }, {}, {}, {})
                }
            }
            shoot("$size-live-article-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    val scope = rememberCoroutineScope()
                    ArticleScreen(remember { ArticlePageState(100, video, scope) }, {}, {}, {}, {}, {})
                }
            }
            shoot("$size-video-profile-$v", rounds = 40) {
                AppFrame(variant, NavTab.VIDEO, s) {
                    VideoProfileScreen(account, video, history, 0, {}, {}, {}, {}, {}, {}, {}, {}, {})
                }
            }
            shoot("$size-video-mini-$v") {
                AppFrame(variant, NavTab.HOME, s, miniPlayer = {
                    VideoMiniPlayer(Fake.videos[0].first, Fake.videos[0].second, Fake.img("cover-0"), true, { 0.4f }, {}, {}, {})
                }) { HomeContent(s, greeting(21), Fake.actions, {}, {}, {}, {}) }
            }
            for ((name, installing) in listOf(
                "ready" to InstallState.Idle, "downloading" to InstallState.Downloading("9.9.9", 21_000_000L, 48_000_000L, UpdateChecker.DIRECT)
            )) shoot("$size-update-$name-$v") {
                AppFrame(variant, NavTab.HOME, s) {
                    HomeContent(s, greeting(21), Fake.actions, {}, {}, {}, {})
                    UpdateDialogContent(
                        release = Fake.release, currentVersion = "1.6.0", state = installing,
                        sources = (listOf(UpdateChecker.DIRECT) + UpdateChecker.MIRRORS), source = Fake.release.source, onSource = {},
                        onDownload = {}, onInstall = {}, onCancel = {}, onOpenPage = {}, onDismiss = {}, onIgnore = {}
                    )
                }
            }
            shoot("$size-social-$v") {
                AppFrame(variant, NavTab.SOCIAL, s) { SocialMessages(Fake.social()) }
            }
            shoot("$size-social-feed-$v") {
                AppFrame(variant, NavTab.SOCIAL, s) { SocialFeed(Fake.socialFeed()) }
            }
            shoot("$size-social-discover-$v") {
                AppFrame(variant, NavTab.SOCIAL, s) { DiscoverTab(social(), Fake.socialFeed()) }
            }
            shoot("$size-social-chat-$v") {
                AppFrame(variant, NavTab.SOCIAL, s) {
                    val state = Fake.chat()
                    ChatScreen(social(), state, state.active!!, s.current, s.playlists)
                }
            }
            shoot("$size-social-post-$v") {
                AppFrame(variant, NavTab.SOCIAL, s) {
                    val state = Fake.socialFeed()
                    PostContent(social(), state.postPictures, state.post!!, s.current)
                }
            }
            shoot("$size-social-profile-$v") {
                AppFrame(variant, NavTab.SOCIAL, s) {
                    PanelContent(social(), Fake.socialFeed())
                }
            }
            for (panel in Fake.socialPanels()) shoot("$size-social-${panel.first}-$v") {
                AppFrame(variant, NavTab.SOCIAL, s) { PanelContent(social(), Fake.socialFeed().copy(panels = panel.second)) }
            }
            for (published in listOf(false, true)) shoot("$size-social-publish-$published-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    val list = s.playlists.first()
                    val state = Fake.socialFeed().copy(
                        published = if (published) mapOf(list.id to SocialPlaylist(description = "下雨天听的歌")) else emptyMap()
                    )
                    CallPrivate(
                        "top.nekoh2o.player.ui.social.SocialPanelsKt", "PublishContent",
                        social(), state, PublishState(list.id, ready = true), list
                    )
                }
            }
            shoot("$size-mine-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    MineContent(s, "1 项需要处理", LibraryTab.HISTORY, {}, Fake.actions, Fake.mineCallbacks)
                }
            }
            for (kind in StatKind.entries) for (span in listOf(StatSpan.WEEK, StatSpan.MONTH, StatSpan.YEAR)) {
                if (kind == StatKind.VIDEO && span != StatSpan.MONTH) continue
                shoot("$size-stats-${kind.name.lowercase()}-${span.name.lowercase()}-$v") {
                    val today = 20261218
                    val report = remember { statsReport(SampleStats.data(s.favorites + s.history), kind, StatRange.of(span, 0, today), today) }
                    AppFrame(variant, NavTab.MINE, s) {
                        StatsContent(
                            report, today, kind, span, true, StatsOrigin(1_766_800_000_000, 187, 23), {}, {}, {}, { _, _ -> }, {}, {}, {}, {}
                        )
                    }
                }
            }
            shoot("$size-stats-empty-$v") {
                val report = remember { statsReport(StatsData(), StatKind.MUSIC, StatRange.of(StatSpan.WEEK, 0, 20261218), 20261218) }
                AppFrame(variant, NavTab.MINE, s) {
                    StatsContent(report, 20261218, StatKind.MUSIC, StatSpan.WEEK, false, StatsOrigin(1_766_800_000_000), {}, {}, {}, { _, _ -> }, {}, {}, {}, {})
                }
            }
            shoot("$size-spectrum-page-$v") {
                AppFrame(variant, NavTab.MINE, s) { SpectrumScreen(SpectrumSettings(rotate = false), s.current?.pc, false, {}, {}) }
            }
            shoot("$size-spectrum-styles-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    Column {
                        SpectrumStyle.entries.forEach { style ->
                            Row {
                                listOf(SpectrumTheme.ROSE to false, SpectrumTheme.AURORA to true).forEach { (theme, peaks) ->
                                    val look = SpectrumSettings(style = style, theme = theme, peaks = peaks, rotate = false)
                                    androidx.compose.foundation.Canvas(Modifier.padding(4.dp).size(190.dp)) {
                                        val colors = spectrumColors(look, null)
                                        SpectrumPainter(sampleMotion()).draw(drawContext.canvas.nativeCanvas, this.size.width, this.size.height, look, colors.first, colors.second)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            for ((name, look) in listOf("default" to LyricPreset.ALL[0], "neon" to LyricPreset.ALL[3])) {
                shoot("$size-lyric-look-$name-$v") {
                    AppFrame(variant, NavTab.MINE, s) {
                        LyricLookScreen(s.settings.copy(floatingLyricDoubleRow = true, floatingLyricStyle = LyricStyle().withPreset(look)), {}, {}, {})
                    }
                }
            }
            shoot("$size-lyric-look-color-$v") {
                AppFrame(variant, NavTab.MINE, s) { ColorPickerDialog(tr("唱到的字"), 0xFFB388FF.toInt(), {}, {}) }
            }
            shoot("$size-settings-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    SettingsHome(
                        conflicts = 1, onOpen = {}, onBack = {},
                        languageLabel = "跟随系统", audioEffectLabel = "关闭", qualityLabel = "极高",
                        aboutLabel = "有新版本"
                    )
                }
            }
            shoot("$size-settings-search-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    SettingsHome(conflicts = 0, onOpen = {}, onBack = {}, query = "歌词")
                }
            }
            // 这一页比一屏长，分三次画，每次往下翻一段
            for ((i, up) in listOf(0, 560, 1120).withIndex()) shoot("$size-appearance-${i + 1}-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    DetailPage(title = "主题与背景", onBack = {}) {
                        Column(Modifier.offset(y = -up.dp), verticalArrangement = Arrangement.spacedBy(NekoSpace.xl)) {
                            CallPrivate(
                                "top.nekoh2o.player.ui.screens.SettingsScreenKt", "PersonalizationSettings",
                                idlePlayer, s.settings.copy(globalBgEnabled = variant.wallpaper), false, null, {}, {}
                            )
                        }
                    }
                }
            }
            shoot("$size-sources-$v") {
                val plugins = PluginStore.state.value
                AppFrame(variant, NavTab.MUSIC, s) {
                    DetailPage(title = "音源与订阅", onBack = {}) {
                        SubscriptionCard(plugins.subscriptions.first(), plugins.plugins, false, {}, { _, _ -> }, {}, {}, {})
                    }
                }
            }
            for ((name, up) in listOf("about" to 0, "about-end" to 480)) shoot("$size-$name-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    DetailPage(title = "关于", onBack = {}) {
                        Column(Modifier.offset(y = -up.dp), verticalArrangement = Arrangement.spacedBy(NekoSpace.xl)) { AboutSettings() }
                    }
                }
            }
            shoot("$size-hotfix-ask-$v") {
                AppFrame(variant, NavTab.MUSIC, s) { top.nekoh2o.player.ui.screens.HotfixAsk {} }
            }
            shoot("$size-cloud-login-$v") {
                AppFrame(variant, NavTab.MINE, s) { CloudSample(CloudTab.FILES, signedIn = false) }
            }
            shoot("$size-cloud-public-guest-$v") {
                AppFrame(variant, NavTab.MINE, s) { CloudSample(CloudTab.PUBLIC, signedIn = false) }
            }
            for (kind in listOf("publish", "newtag", "report", "pick")) shoot("$size-cloud-public-$kind-$v") {
                AppFrame(variant, NavTab.MINE, s) { CloudSample(CloudTab.PUBLIC); PublicDialogSample(kind) }
            }
            for (tab in CloudTab.entries) shoot("$size-cloud-${tab.name.lowercase()}-$v") {
                AppFrame(variant, NavTab.MINE, s) { CloudSample(tab) }
            }
            interactScenes(size, variant, s, video)
            recognizeScenes(size, variant, s)
            widgetScenes(size, variant, s)
            wallpaperScenes(size, variant, s)
            storageScenes(size, variant, s)
            festivalScenes(size, variant, s)
            localScenes(size, variant, s)
        }
        shoot("$size-festival-player") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha, festive = true) { Player(state, showLyrics = false) }
        }

        for (collapsedDp in listOf(90, 400)) shoot("$size-video-collapsed-$collapsedDp") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                val state = remember { PlayerCollapseState() }
                val density = LocalDensity.current
                Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
                    CollapsingPlayerLayout(
                        state = state, collapsible = true, fullscreen = false,
                        player = {
                            AsyncImage(Fake.img("cover-9"), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                            if (state.fraction > 0.5f) ContinueBar(false, {}, {}, Modifier.fillMaxSize())
                        },
                        tabs = { Text("标签行") },
                        details = {}
                    ) { _, padding ->
                        LazyColumn(contentPadding = padding) {
                            items(40) { Text("第 $it 行", Modifier.height(60.dp), color = Color.White) }
                        }
                    }
                }
                LaunchedEffect(Unit) {
                    withFrameNanos { }
                    state.connection.onPreScroll(Offset(0f, with(density) { -collapsedDp.dp.toPx() }), NestedScrollSource.UserInput)
                }
            }
        }
        // 手机竖着是竖屏视频，平板上再画一个手机横过来的大小
        shoot("$size-video-fullscreen") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) { FullscreenVideo(Modifier.fillMaxSize(), stacked = size == "phone") }
        }
        if (size != "phone") shoot("$size-video-phone-land") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Box(Modifier.fillMaxSize().background(Color(0xFF405060)), contentAlignment = androidx.compose.ui.Alignment.Center) {
                    Column(verticalArrangement = Arrangement.spacedBy(24.dp)) {
                        FullscreenVideo(Modifier.requiredSize(780.dp, 360.dp))
                        // 系统小窗：只有画面和字幕
                        Box(Modifier.requiredSize(240.dp, 135.dp)) {
                            AsyncImage(Fake.img("cover-9"), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                            SubtitleText({ SUBTITLE }, pip = true, lift = 0.dp)
                        }
                    }
                }
            }
        }
        shoot("$size-video-controls") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    VideoControls(fullscreen = false, Modifier.fillMaxWidth().aspectRatio(16f / 9f))
                    ContinueBar(false, {}, {}, Modifier.fillMaxWidth().height(ContinueBarHeight))
                    BoxWithConstraints(Modifier.fillMaxWidth()) {
                        VideoControls(fullscreen = true, Modifier.requiredSize(maxOf(maxWidth, 720.dp), 320.dp))
                    }
                }
            }
        }

        // 全屏播放器盖在主界面之上，背景取封面，与全局壁纸开关无关，所以只出一张
        shoot("$size-player") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) { Player(state, showLyrics = false) }
        }
        shoot("$size-player-bili") {
            val song = Song(id = 1, nm = "把家里的旧电脑改造成音乐服务器：从选硬件到无损播放", ar = "猫耳机研究所",
                pc = Fake.img("cover-0"), source = BiliMusic.SOURCE, hash = "BV1sample001", providerMediaId = "BV1sample001")
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Player(state.copy(queue = listOf(song), currentIndex = 0, lyrics = emptyList()), showLyrics = false)
            }
        }
        shoot("$size-player-lyrics") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) { Player(state, showLyrics = true) }
        }

        val bili = Song(id = 1, nm = "把家里的旧电脑改造成音乐服务器：从选硬件到无损播放", ar = "猫耳机研究所",
            pc = Fake.img("cover-0"), source = BiliMusic.SOURCE, hash = "BV1sample001", providerMediaId = "BV1sample001")
        shoot("$size-lyric-tuning") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Box(Modifier.fillMaxSize().background(Color(0xFF2A2433)), contentAlignment = androidx.compose.ui.Alignment.BottomCenter) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        LyricFooter(LyricInfo(LyricOrigin.SUBTITLE), {})
                        Column(Modifier.padding(vertical = 16.dp)) {
                            val stalled = PlaybackProgress(51_000, 245_000, 5, bufferedMs = 96_000, bufferSpeed = 86_000)
                            ProgressBar(stalled.copy(bufferSpeed = null), {}, {}, stalledLong = false)
                            ProgressBar(stalled, {}, null, stalledLong = true)
                            ProgressBar(stalled, {}, {}, stalledLong = true)
                        }
                        Box(Modifier.fillMaxWidth().height(190.dp).background(Color(0xFF405060)), contentAlignment = androidx.compose.ui.Alignment.Center) {
                            BufferingHint(1_250_000, PlaySource("u", 80, "1080P", acceptQuality = listOf(80, 64, 32), acceptLabels = listOf("1080P", "720P", "480P")), true, {}, {})
                        }
                        LyricTuningPanel(LyricInfo(LyricOrigin.SHARED, author = "猫耳", owned = true, offsetMs = -1300), true, LyricControls(), {})
                    }
                }
            }
        }
        shoot("$size-lyric-editor") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                androidx.compose.material3.Surface(Modifier.fillMaxSize()) {
                    LyricEditorContent(bili.nm, LyricDraft.of(state.lyrics), {}, 42_000, true, false, {}, {}, {}, {})
                }
            }
        }
        val generating = GenerateJob(bili, 0.35f)
        val ready = ExtensionState.Ready
        for ((name, states) in listOf(
            "missing" to listOf(ExtensionState.Missing, ExtensionState.Missing, ExtensionState.Missing),
            "busy" to listOf(
                ExtensionState.Downloading(96_000_000, 251_000_000), ExtensionState.Paused(424_000_000, 1_010_000_000),
                ExtensionState.Paused(90_000_000, 990_000_000, "没有下载成功，请检查网络后再试")
            ),
            "ready" to listOf(ready, ready, ExtensionState.Missing),
            "unsupported" to listOf(ExtensionState.Unsupported("这种处理器（32 位 x86）要安卓 7.0 以上才能用"))
        )) for (variant in variants) shoot("$size-extension-$name-${variant.name.lowercase()}") {
            AppFrame(variant, NavTab.MINE, state) {
                DetailPage(title = "扩展功能", onBack = {}) {
                    AsrModelsContent(
                        states.mapIndexed { index, each -> AsrModelRow(AsrModel.entries[index], listOf(251_000_000L, 1_010_000_000, 990_000_000)[index], each) },
                        AsrModel.SENSE, AsrModel.NANO, {}, {}, {}, {}
                    )
                }
            }
        }
        shoot("$size-extension-ask") { NekoTheme(controlAlpha = AppSettings().controlAlpha) { NeedExtensionDialog(true, true, 251_000_000) {} } }
        shoot("$size-generate-empty") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Player(state.copy(queue = listOf(bili), currentIndex = 0, lyrics = emptyList()), showLyrics = true)
            }
        }
        shoot("$size-generate-lyric") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Box(Modifier.fillMaxSize().background(Color(0xFF2A2433)), contentAlignment = androidx.compose.ui.Alignment.BottomCenter) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        GenerateProgress(generating, {})
                        GenerateProgress(generating.copy(progress = null, waitingExtension = true), {})
                        LyricFooter(LyricInfo(LyricOrigin.GENERATED), {})
                        LyricTuningPanel(LyricInfo(LyricOrigin.GENERATED), false, LyricControls(), {})
                        LyricTuningPanel(LyricInfo(LyricOrigin.GENERATED), true, LyricControls(), {})
                    }
                }
            }
        }
        shoot("$size-lyric-save") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) { LyricSaveDialog({}) {} }
        }
        shoot("$size-video-download") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                VideoDownloadDialog(bili.nm, VideoDownloadChoice(danmaku = true), listOf(80 to "1080P 高清", 64 to "720P 高清"), 80, {}, { _, _, _ -> })
            }
        }
        shoot("$size-register") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                top.nekoh2o.player.ui.components.RegisterAccountDialog(
                    onDismiss = {},
                    loadCode = { top.nekoh2o.player.data.cloud.CloudApi.RegisterCode("ABCD-2345", 600) }
                )
            }
        }
        shoot("$size-video-tasks") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
                    val task = VideoDownloadTask(1, VideoDownloadRequest("BV1", 1, 1, bili.nm, 10, 80, VideoDownloadChoice()), qualityLabel = "1080P 高清", received = 31_000_000, total = 80_000_000)
                    VideoTaskRow(task.copy(phase = VideoDownloadPhase.DOWNLOADING), {}, {})
                    VideoTaskRow(task.copy(phase = VideoDownloadPhase.DONE, files = listOf("示例 [BV1].mp4", "示例 [BV1].ass")), {}, {})
                    VideoTaskRow(task.copy(phase = VideoDownloadPhase.FAILED, error = "画面和声音没能合并，可以关掉「合并成一个文件」再下载。"), {}, {})
                }
            }
        }

        File(outDir, "_log-$size.txt").writeText(
            log.toString() + "\n网络拦截（应为空）：\n" + NetworkGuard.blocked.joinToString("\n") + "\n"
        )
        assertTrue("渲染失败的页面: $failures（详见 _log-$size.txt）", failures.isEmpty())
    }

    /** 听歌识曲：没开始、在听、认出来了、没给权限。 */
    private fun recognizeScenes(size: String, variant: Variant, s: UiState) {
        val now = System.currentTimeMillis()
        val heard = listOf(
            RecognizedSong("海边的夏天", "椰子汽水乐队", Fake.img("cover-1"), now - 60_000),
            RecognizedSong("A Very Long Song Title That Does Not Fit On One Line (Live at the Harbour)", "The Longest Band Name", "", now - 7_200_000),
            RecognizedSong("Lemon", "米津玄師", Fake.img("cover-3"), now - 3 * 86_400_000L)
        )
        for ((name, state) in listOf(
            "idle" to ListenState(history = heard),
            "listening" to ListenState(SoundSource.PHONE, ListenStage.LISTENING),
            "waiting" to ListenState(SoundSource.PHONE, ListenStage.WAITING, history = heard),
            "found" to ListenState(stage = ListenStage.FOUND, song = heard[0], history = heard),
            "refused" to ListenState(stage = ListenStage.FAILED, message = tr("要允许使用麦克风，才能听歌识曲"))
        )) shoot("$size-recognize-$name-${variant.name.lowercase()}") {
            AppFrame(variant, NavTab.MUSIC, s) {
                RecognizeContent(state, { 0.6f }, { 0.4f }, null, true, name == "refused", {}, {}, {}, {}, {}, {}, {}, {}, {}, {})
            }
        }
    }

    /** 桌面小组件真正的样子，和放它们的设置页。 */
    private fun widgetScenes(size: String, variant: Variant, s: UiState) {
        val v = variant.name.lowercase()
        shoot("$size-settings-widgets-$v") {
            AppFrame(variant, NavTab.MINE, s) {
                DetailPage(title = tr("小组件和快捷开关"), onBack = {}) {
                    WidgetList(onPin = if (variant == Variant.DARK) { {} } else null)
                    TileList(onAdd = if (variant == Variant.DARK) { { _, _, _ -> } } else null)
                }
            }
        }
        if (variant != Variant.DARK) return
        val words = NekoI18n.wrap(app)
        val song = Song(1, words.getString(R.string.widget_sample_title), words.getString(R.string.widget_sample_artist), "x")
        val lyric = WidgetLyric(
            listOf("", words.getString(R.string.widget_sample_before), words.getString(R.string.widget_sample_line), words.getString(R.string.widget_sample_after), ""), 420
        )
        val picture = Bitmap.createBitmap(240, 240, Bitmap.Config.ARGB_8888).also {
            val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
            paint.shader = android.graphics.LinearGradient(0f, 0f, 240f, 240f, 0xFF3E8FD0.toInt(), 0xFFE0A860.toInt(), android.graphics.Shader.TileMode.CLAMP)
            Canvas(it).drawRoundRect(0f, 0f, 240f, 240f, 31f, 31f, paint)
        }
        val cover = WidgetCover("x", picture, Widgets.cardColor(picture))
        val today = StatDates.of(System.currentTimeMillis())
        val heard = StatsData().apply {
            items["m:1"] = StatItem("m:1", song.nm, song.ar)
            listOf(1800, 4200, 600, 3300, 0, 5400, 5160).forEachIndexed { day, seconds -> day(StatDates.plus(today, day - 6)).add("m:1", 20, seconds, 3, 2) }
        }
        val week = statsReport(heard, StatKind.MUSIC, StatRange(StatSpan.WEEK, StatDates.plus(today, -6), today), today)
        // 安卓 11 及以前，桌面的小组件列表里要用图片：res/drawable-*-nodpi/widget_*_preview.png 就是这几张
        if (size == "phone") for ((name, area, draw) in listOf<Triple<String, WidgetSize, (WidgetSize) -> android.widget.RemoteViews>>(
            Triple("player", WidgetSize(320, 72)) { WidgetViews.player(app, it, NowPlaying(song, true, 0), true, cover, lyric) },
            Triple("lyrics", WidgetSize(320, 150)) { WidgetViews.lyrics(app, it, song, cover, lyric) },
            Triple("shortcuts", WidgetSize(160, 160)) { WidgetViews.shortcuts(app) },
            Triple("stats", WidgetSize(160, 160)) { WidgetViews.stats(app, it, week, today) }
        )) if (ONLY.isEmpty() || ONLY.any { it in "$size-widget-preview-$name" }) {
            val density = app.resources.displayMetrics.density
            val width = (area.width * density).toInt()
            val height = (area.height * density).toInt()
            val view = draw(area).apply(app, android.widget.FrameLayout(app))
            view.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
            view.layout(0, 0, width, height)
            val image = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(image))
            writePng(image, File(outDir, "$size-widget-preview-$name.png"))
        }
        shoot("$size-widgets") {
            val context = LocalContext.current
            @Composable
            fun one(width: Int, height: Int, draw: (WidgetSize) -> android.widget.RemoteViews) = androidx.compose.ui.viewinterop.AndroidView(
                factory = { draw(WidgetSize(width, height)).apply(context, android.widget.FrameLayout(context)) }, modifier = Modifier.requiredSize(width.dp, height.dp)
            )
            Column(
                Modifier.fillMaxSize().background(Color(0xFF6E8CA8)).padding(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
                horizontalAlignment = androidx.compose.ui.Alignment.CenterHorizontally
            ) {
                one(340, 72) { WidgetViews.player(context, it, NowPlaying(song, true, 0), true, cover, lyric) }
                one(260, 64) { WidgetViews.player(context, it, null, false, null, WidgetLyric()) }
                one(340, 130) { WidgetViews.player(context, it, NowPlaying(song, false, 0), false, cover, lyric) }
                one(340, 150) { WidgetViews.lyrics(context, it, song, cover, lyric) }
                one(340, 60) { WidgetViews.lyrics(context, it, song, null, lyric) }
                androidx.compose.foundation.layout.Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    one(164, 164) { WidgetViews.shortcuts(context) }
                    one(164, 164) { WidgetViews.stats(context, it, week, today) }
                }
            }
        }
    }

    /** B 站互动：私信、发评论、发弹幕、举报。 */
    private fun interactScenes(size: String, variant: Variant, s: UiState, video: VideoRepository) {
        val v = variant.name.lowercase()
        fun scene(name: String, vararg steps: Pair<String, Int>, content: @Composable () -> Unit) =
            shoot("$size-bili-$name-$v", rounds = 40, steps = steps.toList()) { AppFrame(variant, NavTab.VIDEO, s, content = content) }
        scene("messages") {
            val scope = rememberCoroutineScope()
            top.nekoh2o.player.ui.screens.video.VideoMessagesScreen(
                remember { top.nekoh2o.player.ui.screens.video.MessageListState(video, scope) }, true, {}, {}, {}
            )
        }
        scene("chat") {
            val scope = rememberCoroutineScope()
            top.nekoh2o.player.ui.screens.video.VideoChatScreen(
                remember {
                    top.nekoh2o.player.ui.screens.video.ChatState(
                        top.nekoh2o.player.data.bilibili.MessageSession(12, name = "夜航船", face = Fake.img("face-12")), video, scope, { ByteArray(0) }
                    )
                }, {}, {}, {}
            )
        }
        scene("thread") {
            val scope = rememberCoroutineScope()
            val comments = remember { CommentsState(video, scope).apply { open(1) } }
            LaunchedEffect(comments.main.items) {
                val root = comments.main.items.firstOrNull { it.rpid == 2L } ?: return@LaunchedEffect
                if (comments.thread == null) comments.openThread(root, root.replies[1])
            }
            LazyColumn(Modifier.fillMaxSize()) { commentItems(comments, CommentActions({}, { _, _ -> }, {}, {}, { _, _ -> })) }
        }
        scene("report") {
            top.nekoh2o.player.ui.screens.video.ReportCommentDialog(
                top.nekoh2o.player.data.bilibili.CommentItem(1, "吹海风的猫", "", ""), false, { _, _ -> }, {}
            )
        }
        scene("compose") {
            val scope = rememberCoroutineScope()
            val draft = remember {
                top.nekoh2o.player.ui.screens.video.CommentDraft(
                    scope, { byteArrayOf(0x47, 0x49, 0x46, 0x38) }, { throw IllegalStateException() }, { _, _, _, _ -> null }, {}, { "" }
                ).apply {
                    start(null, null)
                    text = "这张是我在阳台拍的，风噪确实小了很多"
                    add((0..4).map { android.net.Uri.parse(Fake.img("cover-$it")) }, true)
                }
            }
            top.nekoh2o.player.ui.screens.video.CommentComposer(draft, true)
        }
        scene("danmaku-style", tr("弹幕样式") to 0) {
            top.nekoh2o.player.ui.screens.video.DanmakuSendPanel(
                "前方高能", {}, top.nekoh2o.player.data.bilibili.DanmakuStyle(color = 0xFFAA02, mode = 5), {}, false, false, {}, {}, {}
            )
        }
        for (raw in listOf(false, true)) scene(if (raw) "advanced-raw" else "advanced") {
            val state = remember { top.nekoh2o.player.ui.screens.video.AdvancedEditorState("海边的夏天").apply { color = 0xFFD302; if (raw) openRaw() } }
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val player = top.nekoh2o.player.ui.screens.video.expandedPlayerSize(maxWidth, maxHeight)
                val beside = player.width < maxWidth
                Box(Modifier.requiredSize(player.width, player.height).align(androidx.compose.ui.Alignment.TopStart)) {
                    AsyncImage(Fake.img("cover-9"), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                    top.nekoh2o.player.ui.screens.video.AdvancedPreview(state, Modifier.fillMaxSize())
                }
                top.nekoh2o.player.ui.screens.video.AdvancedDanmakuEditor(
                    state, top.nekoh2o.player.data.bilibili.AdvancedPermission(2, false, false, true), null, {}, {}, false, false, {}, {},
                    if (beside) Modifier.align(androidx.compose.ui.Alignment.TopEnd).width(maxWidth - player.width).fillMaxHeight()
                    else Modifier.align(androidx.compose.ui.Alignment.BottomCenter).fillMaxWidth().height(maxHeight - player.height)
                )
            }
        }
        scene("feedback-settings") {
            Column(Modifier.background(MaterialTheme.colorScheme.background)) { top.nekoh2o.player.ui.screens.video.HiddenVideosRow() }
        }
    }

    /** 存储管理：总览、每一类和几个弹窗；[steps] 是依次点的按钮。 */
    private fun storageScenes(size: String, variant: Variant, s: UiState) {
        if (ONLY.isNotEmpty() && ONLY.none { it in "$size-storage" || "storage" in it }) return
        val folder = File(app.cacheDir, "storage-preview").apply { mkdirs() }
        repeat(6) { writePng(FakeImages.art("wallpaper-$it"), File(folder, "w$it.png")) }
        fun scene(name: String, vararg steps: Pair<String, Int>, festive: Boolean = false) {
            val book = StorageBook(app.getSharedPreferences("storage-preview", 0)).apply {
                reset()
                setRule(StorageKind.DOWNLOAD, StorageRule(5120 * STORAGE_MEGABYTE, StorageOrder.LARGEST, 90))
                keep(StorageKind.MUSIC, "m2", true)
                touch(StorageKind.MUSIC, "m1")
                recordTidy(StorageKind.MUSIC, 3, 45 * STORAGE_MEGABYTE)
            }
            val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
            val keeper = StorageKeeper(book, Fake.shelves(folder), scope)
            shoot("$size-storage-$name-${variant.name.lowercase()}", steps = steps.toList()) {
                AppFrame(variant, NavTab.MINE, s, festive = festive) { StorageScreen(keeper, StorageActions(true, {}, {}, {})) {} }
            }
            scope.cancel()
        }

        val music = tr("音乐缓存") to 0
        val limit = tr("最多占用") to 0
        scene("home")
        scene("home-festive", festive = true)
        for (kind in StorageKind.entries) scene(kind.name.lowercase(), kindLabel(kind) to 0)
        scene("limit", music, limit)
        scene("custom", music, limit, tr("自定义") to 0)
        scene("clear", music, tr("清空") to 0)
        scene("select", music, tr("多选") to 0, tr("全选") to 0)
        scene("delete", tr("下载的文件") to 0, tr("删除") to 0)
        scene("picture", tr("壁纸缓存") to 0, "海边的列车 0" to 0)
    }

    /** 元旦版：倒计时的几个阶段、选时间、头像框，还有换了配色的各个页面。 */
    private fun festivalScenes(size: String, variant: Variant, s: UiState) {
        fun scene(name: String, tab: NavTab = NavTab.HOME, content: @Composable () -> Unit) =
            shoot("$size-festival-$name-${variant.name.lowercase()}") { AppFrame(variant, tab, s, festive = true, content = content) }

        /** 离元旦零点还有 [seconds] 秒，之后跟着虚拟时钟走。 */
        fun time(seconds: Long, zone: String = FestivalZone.AUTO): FestivalTime {
            val midnight = 1_798_761_600_000 - 480 * 60_000
            return FestivalTime(NetworkTime(midnight - seconds * 1000 - SystemClock.elapsedRealtime(), 480), true, zone)
        }

        val video = MidnightVideo.Default
        @Composable
        fun Home(time: FestivalTime?, extras: NewYearExtras = NewYearExtras(video = video)) = HomeContent(
            s, if (time?.moment()?.arrived == true) "新年好" else greeting(21), Fake.actions, {}, {}, {}, {}, festive = true,
            countdown = time?.let { { NewYearCard(it, true, { true }, extras, Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) } }
        )

        val days = 3 * 86_400L + 4 * 3_600 + 5 * 60 + 9
        scene("days") { Home(remember { time(days) }) }
        scene("minute") { Home(remember { time(45) }) }
        // 拍的时候零点刚过，烟花放到一半
        scene("arrived") { Home(remember { time(0) }, NewYearExtras(video = video, envelope = true)) }

        val lastDay = 5 * 3_600L + 61
        val song = s.history.first()
        scene("lastday") { Home(remember { time(lastDay) }) }
        scene("lastday-video") { Home(remember { time(lastDay) }, NewYearExtras(MidnightPlan(2027), "23:59:34", video)) }
        scene("lastday-song") {
            Home(remember { time(lastDay) }, NewYearExtras(MidnightPlan(2027, song, 93_000, "为你弹奏肖邦的夜曲，纪念我死去的爱情"), "23:58:27", video))
        }
        scene("days-song") { Home(remember { time(days) }, NewYearExtras(MidnightPlan(2027, song, 93_000), "23:58:27", video)) }

        fun over(name: String, seconds: Long, style: MidnightStyle, below: @Composable () -> Unit) = scene(name) {
            val moment = remember { time(seconds).moment()!! }
            below()
            MidnightContent(moment, style, video, {}, {})
        }
        over("midnight-ten", 10, MidnightStyle.COVER) { Home(null) }
        over("midnight-one", 1, MidnightStyle.COVER) { Home(null) }
        over("midnight", 0, MidnightStyle.COVER) { Home(null) }
        over("midnight-video-ten", 10, MidnightStyle.OVER_VIDEO) { VideoControls(true, Modifier.fillMaxSize()) }
        over("midnight-video", 0, MidnightStyle.OVER_VIDEO) { VideoControls(true, Modifier.fillMaxSize()) }

        fun sheet(name: String, content: @Composable () -> Unit) = scene(name) {
            androidx.compose.material3.Surface(Modifier.fillMaxSize(), color = NekoSolid.sheet) { content() }
        }
        val lists = listOf(Playlist("a", "跨年", s.history.take(3).toMutableList()), Playlist("b", "写代码的时候听", s.history.takeLast(2).toMutableList()))
        sheet("pick") { SongPicker(video, song, s.favorites, lists, "", {}, false, null, {}, {}, {}) }
        sheet("pick-search") {
            SongPicker(video, null, s.favorites, lists, "夜", {}, false, SearchResult(songs = s.history.takeLast(4)), {}, {}, {})
        }
        sheet("pick-line") { LinePicker(song, s.lyrics, 0, 0, {}, {}, { _, _ -> }) }
        sheet("pick-time") { LinePicker(song, emptyList(), 62_000, 245_000, {}, {}, { _, _ -> }) }
        sheet("pick-play") { LinePicker(song, emptyList(), 0, 0, {}, {}, { _, _ -> }) }

        fun dialog(name: String, content: @Composable () -> Unit) = scene(name) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)), contentAlignment = androidx.compose.ui.Alignment.Center) {
                Box(Modifier.widthIn(max = 340.dp).padding(horizontal = 16.dp)) { content() }
            }
        }
        dialog("envelope") { SealedEnvelope(2027) {} }
        fun gifts(name: String, gifts: NewYearGifts) = dialog(name) { GiftList(2027, gifts, {}, {}, {}, {}) }
        gifts("gifts", NewYearGifts(GiftStatus.ARRIVED, GiftStatus.ARRIVED, GiftStatus.ARRIVED))
        gifts("gifts-login", NewYearGifts(GiftStatus.LOGIN, GiftStatus.LOGIN, GiftStatus.LOGIN))
        gifts("gifts-cloud", NewYearGifts(GiftStatus.ARRIVED, GiftStatus.CLOUD, GiftStatus.CLOUD))
        gifts("gifts-used", NewYearGifts(GiftStatus.ARRIVED, GiftStatus.USED, GiftStatus.MISSING))
        dialog("lot") { LotCard(NewYearLot("2027-01-01", "上上签", "宜单曲循环，忌切歌", song), {}, {}) }
        dialog("lot-empty") { LotCard(NewYearLot("2027-01-01", "小签", "耳机记得充电"), {}, {}) }
        scene("always") { Home(null) }
        for ((name, zone) in listOf("time" to FestivalZone.AUTO, "time-manual" to "-300")) scene(name) {
            val now = remember { time(days, zone) }
            Home(now)
            FestivalTimeSheet(now, true, {}, {}, {})
        }
        scene("setting", NavTab.MINE) {
            DetailPage(title = "外观", onBack = {}) { FestivalThemeSetting(FestivalTheme.AUTO) {} }
        }
        scene("mine", NavTab.MINE) {
            MineContent(s, "已同步", LibraryTab.HISTORY, {}, Fake.actions, Fake.mineCallbacks, frame = Fake.FRAME)
        }
        scene("music", NavTab.MUSIC) { MusicContent(s, musicSources(PluginStore.state.value), Fake.actions, Fake.musicCallbacks) }
        scene("messages", NavTab.SOCIAL) { SocialMessages(Fake.framed(Fake.social())) }
        scene("feed", NavTab.SOCIAL) { SocialFeed(Fake.framed(Fake.socialFeed())) }
        val panels = Fake.socialPanels().toMap()
        val mine = (panels.getValue("myprofile").single() as SocialPanel.Profile).profile!!
        scene("profile", NavTab.SOCIAL) {
            PanelContent(
                social(),
                Fake.socialFeed().copy(
                    panels = panels.getValue("myprofile"),
                    preferences = SocialPreferences(frame = Fake.FRAME, frames = listOf(Fake.FRAME))
                )
            )
        }
        scene("frames", NavTab.SOCIAL) { FrameDialog(mine.copy(frame = Fake.FRAME), listOf(Fake.FRAME), true, {}, {}) }
        scene("quota", NavTab.MINE) { CloudSample(CloudTab.QUOTA, festive = true) }
        scene("sponsor", NavTab.MINE) { CloudSample(CloudTab.SPONSOR, festive = true) }
    }

    /** 本地媒体：列表、提醒、权限说明，以及放本地歌曲时的播放器。 */
    private fun localScenes(size: String, variant: Variant, s: UiState) {
        val v = variant.name.lowercase()
        val disk = LocalFolder.DISK
        val music = listOf("夜曲", "晴天（现场录音版，名字特别特别长的一首歌）", "十一月的萧邦", "雨下一整晚", "以父之名").mapIndexed { i, name ->
            sampleFile(i, name, root = disk, cloudId = if (i == 2) "c" else "", artist = if (i == 3) "" else "周杰伦")
        }
        val videos = listOf("毕业旅行", "猫第一次看雪").mapIndexed { i, name -> sampleFile(20 + i, name, video = true, root = disk, artist = "") }
        val lost = listOf(sampleFile(30, "旧手机里的歌").song, sampleFile(31, "只在电脑上", cloudId = "c31").song)
        val folder = LocalFolder("content://tree/music", "Music", "x/primary:Music")
        val library = LocalLibraryState(loaded = true, folders = listOf(folder), wholeDisk = true, music = music, videos = videos)
        val state = LocalMediaState(library, missing = lost)
        val songs = music.take(2).map { it.song } + lost + s.history.take(1) + videos.take(1).map { it.song }

        // 菜单和「不在这台手机上」要问真的媒体库
        val finder = FakeFinder().apply { folders[disk] = music + videos }
        val index = File.createTempFile("local", ".json").apply { delete(); deleteOnExit() }
        val real = LocalLibrary(finder, index, CoroutineScope(Dispatchers.IO))
        runBlocking { real.addWholeDisk() }
        val model = LocalMediaModel(real, LocalStore(app), CoroutineScope(Dispatchers.IO), object : LocalMediaModel.Host {
            override val loggedIn = true
            override val busy = false
            override fun toast(message: String) = Unit
            override fun songsChanged() = Unit
            override fun original(uri: String) = uri
            override suspend fun beforeDownload() = Unit
        }) { error("预览里不传文件") }
        val menu = LocalSongMenu(model, state) {}

        fun scene(name: String, content: @Composable () -> Unit) = shoot("$size-local-$name-$v") {
            AppFrame(variant, NavTab.MINE, s.copy(queue = songs, currentIndex = 0)) {
                CompositionLocalProvider(LocalSongExtras provides menu, content = content)
            }
        }
        fun page(name: String, state: LocalMediaState, access: MediaAccess = MediaAccess(audio = true, video = true)) =
            scene(name) { LocalMediaContent(state, access, music[0].song, Fake.actions, {}, {}, {}, {}, {}) }
        page("music", state)
        page("empty", LocalMediaState(LocalLibraryState(loaded = true)))
        page("scanning", LocalMediaState(library.copy(progress = ScanProgress(found = 1280, done = 356, total = 1280))))
        page("finding", LocalMediaState(LocalLibraryState(loaded = true, wholeDisk = true, progress = ScanProgress(found = 350))))
        page("partial", LocalMediaState(library), MediaAccess(audio = true, video = false, someVideos = true))
        page("no-music", LocalMediaState(library.copy(music = emptyList())), MediaAccess(audio = false, video = true))
        scene("playlist") {
            CallPrivate(
                "top.nekoh2o.player.ui.screens.MineScreenKt", "PlaylistDetail",
                Playlist("p", "通勤路上", songs.toMutableList()), Fake.actions, false, state,
                { _: List<Song> -> }, { _: List<Song> -> }, {}, { _: Int, _: Song -> }, {}
            )
        }
        scene("favorites") {
            MineContent(s.copy(favorites = songs), "已同步", LibraryTab.FAVORITES, {}, Fake.actions, Fake.mineCallbacks, local = state)
        }
        scene("ask-permission") { PermissionDialog({}, {}) }
        scene("ask-permission-old") { PermissionDialog({}, {}, sdk = 28) }
        scene("ask-denied") { DeniedDialog({}, {}, {}) }
        scene("ask-missing") { MissingDialog(lost + songs, false, {}, {}, {}, {}, {}) }
        scene("ask-info") { InfoDialog(music[1].song, music[1]) {} }
        scene("ask-info-missing") { InfoDialog(lost[1], null) {} }
        scene("ask-sources") { SourcesDialog(library, {}) {} }
        for ((name, song) in listOf("song" to music[1].song, "video" to videos[0].song)) shoot("$size-local-player-$name-$v") {
            NekoTheme(controlAlpha = AppSettings().controlAlpha) {
                Player(s.copy(queue = listOf(song), currentIndex = 0, lyrics = emptyList()), showLyrics = false)
            }
        }
    }

    /** 各个单例只需本地初始化；重复调用是安全的。 */
    private fun prepareSingletons() {
        // SocialRepository / CloudFilesScreen 在构造时就要 ApiFactory 的 OkHttpClient；只建客户端，不发请求
        ApiFactory.init(app)
        System.getenv("NEKO_UI_PREVIEW_LANG")?.let { NekoI18n.setLanguage(app, it) }
        runCatching { runBlocking { PluginStore.initialize(app) } }
            .onFailure { note("PluginStore.initialize 失败（音源列表只显示网易云、酷狗、B站）: $it") }
        BiliSession.init(app)
        BiliSession.importCookie("SESSDATA=preview; bili_jct=preview; DedeUserID=${Fake.BILI_MID}")
        BiliSession.updateProfile(Fake.BILI_MID, "夜猫观察员", Fake.img("bili-face"))
        // 「继续观看」读本地历史；直接写 SharedPreferences，好控制更新时间
        app.getSharedPreferences("video_history", Context.MODE_PRIVATE).edit()
            .putString("entries", Gson().toJson(Fake.watchHistory())).commit()
    }

    @Composable
    private fun VideoControls(fullscreen: Boolean, modifier: Modifier) {
        val danmaku = listOf("终于等到更新了", "这个镜头好美", "前方高能", "哈哈哈哈哈哈", "收藏了").mapIndexed { i, text ->
            DanmakuItem(i.toLong(), 60_000L - i * 1_300L, 1, 25, if (i == 2) 0xFFD200 else 0xFFFFFF, text, 10)
        }
        Box(modifier) {
            AsyncImage(Fake.img("cover-9"), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            DanmakuOverlay(danmaku, VideoSettings().danmaku, playing = false, positionProvider = { 63_000L })
            PlayerChrome(
                title = Fake.videos[9].first, isPlaying = true, positionMs = 63_000, durationMs = 245_000,
                bufferedMs = 120_000, speed = 1f, qualityLabel = "1080P 高清", acceptQuality = listOf(112, 80, 64),
                acceptLabels = listOf("1080P+", "1080P", "720P"), onSelectQuality = {}, danmakuOn = true,
                fullscreen = fullscreen, onBack = {}, onTogglePlay = {}, onSeekPreview = {}, onSeek = {},
                onToggleDanmaku = {}, onOpenDanmakuSettings = {}, onSpeed = {}, onMenuOpen = {},
                onToggleFullscreen = {}, onOpenPlayerSettings = {}
            )
        }
    }

    /** 全屏播放，带两行长的字幕和章节。 */
    @Composable
    private fun FullscreenVideo(modifier: Modifier, stacked: Boolean = false) {
        val chapters = listOf("开场", "挑硬件：要不要上固态硬盘，内存多大才够用", "装系统", "接上音箱").mapIndexed { i, name ->
            BiliChapter(i * 60_000L, (i + 1) * 60_000L, name)
        }
        val track = BiliSubtitle("ai-zh", "中文（自动生成）", "")
        val menu = SubtitleMenu(listOf(track), track, false, {}, {})
        Box(modifier) {
            AsyncImage(Fake.img("cover-9"), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            SubtitleText({ SUBTITLE }, pip = false, lift = chromeHeight(true, stacked))
            PlayerChrome(
                title = Fake.videos[0].first, isPlaying = true, positionMs = 83_000, durationMs = 3_845_000,
                bufferedMs = 420_000, speed = 1.25f, qualityLabel = "1080P 高清", acceptQuality = listOf(112, 80, 64),
                acceptLabels = listOf("1080P+", "1080P", "720P"), onSelectQuality = {}, danmakuOn = true,
                fullscreen = true, onBack = {}, onTogglePlay = {}, onSeekPreview = {}, onSeek = {},
                onToggleDanmaku = {}, onOpenDanmakuSettings = {}, onSpeed = {}, onMenuOpen = {},
                onToggleFullscreen = {}, onOpenPlayerSettings = {}, subtitles = menu, chapters = chapters
            )
        }
    }

    // ==================== 外壳 ====================

    /** 复刻 MainActivity + MainScaffold：NekoTheme → （可选）模糊壁纸 + 遮罩 → MainLayout。 */
    @Composable
    private fun AppFrame(
        variant: Variant, tab: NavTab, state: UiState,
        miniPlayer: (@Composable () -> Unit)? = null,
        festive: Boolean = false,
        content: @Composable () -> Unit
    ) {
        val settings = state.settings
        NekoTheme(controlAlpha = settings.controlAlpha, translucent = variant.wallpaper, festive = festive) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val useRail = maxWidth >= 600.dp
                if (variant.wallpaper) {
                    AsyncImage(
                        model = Fake.WALLPAPER,
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize().blur(settings.globalBlurRadius.dp)
                    )
                    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = settings.globalMaskAlpha)))
                }
                CompositionLocalProvider(LocalSongShareHandler provides { }) {
                    MainLayout(
                        tab = tab,
                        useRail = useRail,
                        immersive = false,
                        hideBottomBars = Immersive.videoPage,
                        transparent = variant.wallpaper,
                        snackbar = remember { SnackbarHostState() },
                        socialUnread = 3,
                        onSelect = {},
                        miniPlayer = {
                            val song = state.current
                            if (miniPlayer != null) miniPlayer()
                            else if (song != null) MiniPlayer(song, state.isPlaying, remember { MutableStateFlow(Fake.progress) }, {}, {}, {})
                        },
                        content = content
                    )
                }
            }
        }
    }

    @Composable
    private fun Player(state: UiState, showLyrics: Boolean) {
        val landscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
        FullPlayerContent(
            state = state,
            progress = Fake.progress,
            isFav = true,
            landscape = landscape,
            showLyrics = showLyrics,
            onToggleLyrics = {},
            controls = PlayerControls({}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {})
        )
    }

    /** 壁纸库：本站的、我的、空的、没网，和几个弹窗。 */
    private fun wallpaperScenes(size: String, variant: Variant, s: UiState) {
        if (ONLY.isNotEmpty() && ONLY.none { it in "$size-wallpaper" || "wallpaper-" in it }) return
        val v = variant.name.lowercase()
        val wide = size == "tablet-land"
        // 竖着的平板一屏就放得下，再往上挪就什么都没了
        val fits = size == "tablet-port"
        val rig = WallpaperRig()
        val empty = WallpaperRig()
        try {
            rig.remote.catalog = WallpaperCatalog(
                listOf(WallpaperCategory(1, "甘城猫猫"), WallpaperCategory(2, "明日方舟"), WallpaperCategory(3, "风景")),
                (1..14).map { site("p$it", wide = it % 2 == 0, category = it % 4) }
            )
            val library = rig.library
            library.reshape(if (wide) 1280 else 411, if (wide) 800 else 891)
            runBlocking {
                library.start()
                library.next()
                val jpg = byteArrayOf(0xFF.toByte(), 0xD8.toByte())
                val mp4 = byteArrayOf(0, 0, 0, 24) + "ftypisom".toByteArray()
                library.importFrom("窗边的猫.jpg") { (jpg + 1).inputStream() }
                library.importFrom("雨天.mp4") { (mp4 + ByteArray(9)).inputStream() }
                library.importFrom("海.jpg") { (jpg + 2).inputStream() }
                library.upload(library.state.value.mine.first { it.name == "海" })
                library.share(library.state.value.mine.first { it.name == "海" })
                library.save("token")
            }
            val mine = library.state.value.mine
            shoot("$size-wallpaper-site-$v") { AppFrame(variant, NavTab.MINE, s) { WallpaperScreen(library, {}, {}) } }
            shoot("$size-wallpaper-mine-$v") {
                // 整页比一屏长：给它两屏高，往上挪一屏
                AppFrame(variant, NavTab.MINE, s) {
                    BoxWithConstraints {
                        val screen = maxHeight
                        Box(if (fits) Modifier else Modifier.requiredHeight(screen * 2).offset(y = -screen * 0.5f)) { WallpaperScreen(library, {}, {}, startMine = true) }
                    }
                }
            }
            shoot("$size-wallpaper-empty-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    BoxWithConstraints {
                        val screen = maxHeight
                        Box(if (fits) Modifier else Modifier.requiredHeight(screen * 2).offset(y = -screen * 0.5f)) { WallpaperScreen(empty.library, {}, {}, onPublicLibrary = {}, startMine = true) }
                    }
                }
            }
            shoot("$size-wallpaper-details-$v") {
                AppFrame(variant, NavTab.MINE, s) { WallpaperDialog(library, mine.first { it.name == "窗边的猫" }, { true }, {}, {}, {}) }
            }
            shoot("$size-wallpaper-sharing-$v") {
                AppFrame(variant, NavTab.MINE, s) { WallpaperDialog(library, mine.first { it.name == "海" }, { true }, {}, {}, {}) }
            }
            shoot("$size-wallpaper-add-$v") { AppFrame(variant, NavTab.MINE, s) { AddWallpaperDialog(3, {}, {}) } }
            shoot("$size-wallpaper-share-$v") { AppFrame(variant, NavTab.MINE, s) { ShareWallpaperDialog(true, 3_400_000, CloudApi.WallpaperLabels(listOf(1 to "甘城猫猫", 2 to "明日方舟"), NewCategoryQuota(4)), mine.first(), {}, creating = true) {} } }
            shoot("$size-wallpaper-shared-$v") {
                AppFrame(variant, NavTab.MINE, s) {
                    SharedWallpaperDialog(
                        library, SharedCloudFile("t", "朋友的猫.jpg", 3_400_000, CloudWallpaper(width = 1080, height = 1920, thumb = "/cloud/wallpapers/thumb/a.jpg")),
                        {}, onDownload = {}
                    ) {}
                }
            }
        } finally {
            rig.close()
            empty.close()
        }
    }

    /** 设置页只在点击时用到它；没走构造函数的空壳就够，不会连播放服务，也不联网。 */
    private val idlePlayer: PlayerViewModel by lazy {
        val unsafe = Class.forName("sun.misc.Unsafe").getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)!!
        unsafe.javaClass.getMethod("allocateInstance", Class::class.java)
            .invoke(unsafe, PlayerViewModel::class.java) as PlayerViewModel
    }

    /** 没登录的社区视图模型：只在点击时用到，不会发请求。 */
    @Composable
    private fun social(): SocialViewModel = remember {
        val app = RuntimeEnvironment.getApplication()
        SocialViewModel(app, LocalStore(app), object : SocialHost {
            override fun play(songs: List<Song>, index: Int, positionMs: Long) = Unit
            override fun keepPlaylist(name: String, songs: List<Song>) = Unit
        })
    }

    /** SocialScreen 需要 PlayerViewModel；这里复刻它登录后的外层，列表部分反射调用 private 的 MessagesTab。 */
    @OptIn(ExperimentalMaterial3Api::class)
    @Composable
    private fun SocialMessages(state: SocialUiState) {
        Column(Modifier.fillMaxSize()) {
            ScreenHeader("社区") { NoticeBell(4) {} }
            PrimaryTabRow(selectedTabIndex = 0, containerColor = Color.Transparent) {
                NekoTab("消息 ${state.unread}", true) {}
                NekoTab("动态", false) {}
                NekoTab("发现", false) {}
            }
            CallPrivate("top.nekoh2o.player.ui.social.SocialScreenKt", "MessagesTab", social(), state)
        }
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Composable
    private fun SocialFeed(state: SocialUiState) {
        Column(Modifier.fillMaxSize()) {
            ScreenHeader("社区")
            PrimaryTabRow(selectedTabIndex = 1, containerColor = Color.Transparent) {
                NekoTab("消息", false) {}
                NekoTab("动态", true) {}
                NekoTab("发现", false) {}
            }
            FeedTab(social(), state)
        }
    }

    // ==================== 渲染与截图 ====================

    /** [steps] 是画之前依次点的按钮：名字，和同名的里面第几个。 */
    private fun shoot(name: String, rounds: Int = 30, steps: List<Pair<String, Int>> = emptyList(), content: @Composable () -> Unit) {
        if (ONLY.isNotEmpty() && ONLY.none { it in name }) return
        var controller: ActivityController<ComponentActivity>? = null
        val screen = ScreenReader { settle(rounds) }
        try {
            screen.start()
            controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
            val activity = controller.get()
            activity.setContent { content() }
            settle(rounds)
            steps.forEach { (label, index) -> screen.click(label, index) }
            if (steps.isNotEmpty()) {
                // 点开以后才出现的图片，排好版才开始读
                screen.layOut()
                settle(rounds)
            }
            val size = capture(activity, File(outDir, "$name.png"))
            note("OK   $name  $size")
        } catch (t: Throwable) {
            val cause = (t as? InvocationTargetException)?.targetException ?: t
            failures += name
            note("FAIL $name: $cause\n" + StringWriter().also { cause.printStackTrace(PrintWriter(it)) })
        } finally {
            runCatching { controller?.pause()?.stop()?.destroy() }
            screen.stop()
            VideoNow.close()
            runCatching { settle(3) }
        }
    }

    /** 推进主线程虚拟时钟，同时给 IO 线程（假接口、协程）留出真实时间把结果投递回主线程。 */
    private fun settle(rounds: Int) {
        val looper = shadowOf(Looper.getMainLooper())
        repeat(rounds) {
            looper.idleFor(Duration.ofMillis(100))
            Thread.sleep(10)
        }
    }

    /** 按添加顺序把 Activity 窗口及其上的 Dialog / BottomSheet 窗口叠画到一张图上。 */
    private fun capture(activity: Activity, file: File): String {
        val root = activity.window.decorView
        val all = windowRoots()
        val start = all.indexOfFirst { it.first === root }
        val windows = if (start >= 0) all.drop(start) else listOf(root to activity.window.attributes)
        val bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(android.graphics.Color.BLACK)
        val described = mutableListOf<String>()
        for ((view, params) in windows) {
            if (view.width == 0 || view.height == 0 || view.visibility != View.VISIBLE) continue
            if (view !== root && params.flags and WindowManager.LayoutParams.FLAG_DIM_BEHIND != 0) {
                canvas.drawColor(android.graphics.Color.argb((params.dimAmount * 255).toInt(), 0, 0, 0))
            }
            val location = IntArray(2).also { view.getLocationOnScreen(it) }
            canvas.save()
            canvas.translate(location[0].toFloat(), location[1].toFloat())
            view.draw(canvas)
            canvas.restore()
            described += "${view.width}x${view.height}@${location[0]},${location[1]}"
        }
        writePng(bitmap, file)
        return described.joinToString(" + ")
    }

    @Suppress("UNCHECKED_CAST")
    private fun windowRoots(): List<Pair<View, WindowManager.LayoutParams>> {
        val type = Class.forName("android.view.WindowManagerGlobal")
        val global = type.getMethod("getInstance").invoke(null)
        fun <T> list(name: String) = type.getDeclaredField(name).apply { isAccessible = true }.get(global) as List<T>
        val views = list<View>("mViews").toList()
        val params = list<WindowManager.LayoutParams>("mParams").toList()
        return views.indices.map { views[it] to params[it] }
    }

    /** 自带的最小 PNG 编码（8 位 RGB，无滤波）：单元测试的编译路径上没有 java.awt / ImageIO。 */
    private fun writePng(bitmap: Bitmap, file: File) {
        val w = bitmap.width
        val h = bitmap.height
        val pixels = IntArray(w * h)
        bitmap.getPixels(pixels, 0, w, 0, 0, w, h)
        val raw = ByteArrayOutputStream()
        DeflaterOutputStream(raw, Deflater(6)).use { z ->
            val row = ByteArray(1 + w * 3)
            for (y in 0 until h) {
                var i = 1
                for (x in 0 until w) {
                    val c = pixels[y * w + x]
                    row[i++] = (c shr 16).toByte()
                    row[i++] = (c shr 8).toByte()
                    row[i++] = c.toByte()
                }
                z.write(row)
            }
        }
        DataOutputStream(file.outputStream().buffered()).use { out ->
            out.write(byteArrayOf(0x89.toByte(), 'P'.code.toByte(), 'N'.code.toByte(), 'G'.code.toByte(), 13, 10, 26, 10))
            fun chunk(type: String, data: ByteArray) {
                out.writeInt(data.size)
                val typeBytes = type.toByteArray(Charsets.US_ASCII)
                out.write(typeBytes)
                out.write(data)
                out.writeInt(CRC32().apply { update(typeBytes); update(data) }.value.toInt())
            }
            val header = ByteArrayOutputStream()
            DataOutputStream(header).apply { writeInt(w); writeInt(h); write(byteArrayOf(8, 2, 0, 0, 0)) }
            chunk("IHDR", header.toByteArray())
            chunk("IDAT", raw.toByteArray())
            chunk("IEND", ByteArray(0))
        }
    }

    private fun note(line: String) {
        log.appendLine(line)
        println("[UiPreview] $line")
    }

    // ==================== 假依赖 ====================

    /** 所有出站连接都走一个不存在的本地代理：真有漏网请求也只会立刻失败，并记下地址。 */
    private object NetworkGuard {
        val blocked = CopyOnWriteArrayList<String>()
        private var previous: ProxySelector? = null

        fun install() {
            previous = ProxySelector.getDefault()
            ProxySelector.setDefault(object : ProxySelector() {
                override fun select(uri: URI): List<Proxy> {
                    blocked += uri.toString()
                    val type = if (uri.scheme.equals("socket", ignoreCase = true)) Proxy.Type.SOCKS else Proxy.Type.HTTP
                    return listOf(Proxy(type, InetSocketAddress("127.0.0.1", 9)))
                }

                override fun connectFailed(uri: URI, sa: SocketAddress, ioe: IOException) = Unit
            })
        }

        fun uninstall() {
            ProxySelector.setDefault(previous)
        }
    }

    /** 任何网络图片都换成按 URL 现画的渐变图，同一地址每次一样。 */
    private object FakeImages : coil.intercept.Interceptor {
        override suspend fun intercept(chain: coil.intercept.Interceptor.Chain): ImageResult {
            val request = chain.request
            val key = request.data.toString().takeIf { request.data is String || request.data is android.net.Uri || request.data is File }
                ?.substringBefore('?')?.takeIf { it.isNotBlank() }
                ?: return chain.proceed(request)
            // 安装包里的图照常读；头像框的图还没放进来时画个圈代替，好看位置和大小
            if (key.startsWith("file:///android_asset/")) chain.proceed(request).let { if (it is SuccessResult) return it }
            val bitmap = when {
                key == Fake.WALLPAPER -> wallpaper()
                "/frames/" in key -> ring()
                else -> art(key)
            }
            return SuccessResult(BitmapDrawable(request.context.resources, bitmap), request, DataSource.MEMORY_CACHE)
        }

        fun art(key: String): Bitmap {
            val rnd = java.util.Random(key.hashCode().toLong())
            val size = 360
            val hue = rnd.nextFloat() * 360f
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.shader = LinearGradient(
                0f, 0f, size.toFloat(), size.toFloat(),
                hsv(hue, 0.55f, 0.92f), hsv(hue + 50f + rnd.nextFloat() * 90f, 0.7f, 0.42f), Shader.TileMode.CLAMP
            )
            canvas.drawRect(0f, 0f, size.toFloat(), size.toFloat(), paint)
            repeat(3) {
                val x = rnd.nextFloat() * size
                val y = rnd.nextFloat() * size
                val r = (0.25f + rnd.nextFloat() * 0.35f) * size
                val tint = hsv(hue + 180f * rnd.nextFloat(), 0.35f, 1f)
                paint.shader = RadialGradient(x, y, r, tint and 0x00FFFFFF or (0x88 shl 24), tint and 0x00FFFFFF, Shader.TileMode.CLAMP)
                canvas.drawCircle(x, y, r, paint)
            }
            return bitmap
        }

        private fun ring(): Bitmap {
            val bitmap = Bitmap.createBitmap(512, 512, Bitmap.Config.ARGB_8888)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 44f; color = 0xFFFFC24B.toInt() }
            Canvas(bitmap).drawCircle(256f, 256f, 256f * 0.72f + 20f, paint)
            return bitmap
        }

        /** 壁纸本身就画成柔和的色块，软件渲染没有 blur 时看起来也接近模糊后的效果。 */
        private fun wallpaper(): Bitmap {
            val w = 540
            val h = 1170
            val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), hsv(262f, 0.55f, 0.55f), hsv(205f, 0.7f, 0.35f), Shader.TileMode.CLAMP)
            canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
            listOf(Triple(0.2f, 0.18f, 330f), Triple(0.85f, 0.42f, 28f), Triple(0.35f, 0.78f, 175f)).forEach { (fx, fy, hue) ->
                val color = hsv(hue, 0.6f, 0.95f)
                paint.shader = RadialGradient(fx * w, fy * h, 0.55f * w, color and 0x00FFFFFF or (0xAA shl 24), color and 0x00FFFFFF, Shader.TileMode.CLAMP)
                canvas.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
            }
            return bitmap
        }

        private fun hsv(hue: Float, s: Float, v: Float): Int {
            val h = ((hue % 360f) + 360f) % 360f / 60f
            val c = v * s
            val x = c * (1 - abs(h % 2 - 1))
            val (r, g, b) = when (h.toInt()) {
                0 -> Triple(c, x, 0f)
                1 -> Triple(x, c, 0f)
                2 -> Triple(0f, c, x)
                3 -> Triple(0f, x, c)
                4 -> Triple(x, 0f, c)
                else -> Triple(c, 0f, x)
            }
            val m = v - c
            fun ch(value: Float) = ((value + m) * 255).toInt().coerceIn(0, 255)
            return (0xFF shl 24) or (ch(r) shl 16) or (ch(g) shl 8) or ch(b)
        }
    }

    /** B 站接口的固定回包；拦截器从不调用 chain.proceed，所以不会建立任何连接。 */
    private object FakeBili {
        var liveStatus = 1
        private val live = LiveSamples({ liveStatus }, { Fake.img(it) })

        fun client(): OkHttpClient = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            val path = request.url.encodedPath
            val sample = live.answer(request.url)
            val (code, body) = when {
                sample != null -> 200 to sample
                path.endsWith("/x/web-interface/nav") -> 200 to nav()
                path.endsWith("/x/web-interface/popular") -> 200 to ok { putJsonObject("data") { videos("list"); put("no_more", false) } }
                path.endsWith("/x/web-interface/wbi/view") -> 200 to detail()
                path.endsWith("/x/web-interface/card") -> 200 to ok {
                    putJsonObject("data") {
                        put("follower", 268_000L); put("archive_count", 143L); put("like_num", 1_930_000L)
                        putJsonObject("card") {
                            put("name", Fake.videos[0].second); put("face", Fake.img("up-0")); put("attention", 86)
                            put("sign", "在海边录歌，偶尔剪片。商务合作请发站内信。")
                            putJsonObject("level_info") { put("current_level", 6) }
                            putJsonObject("Official") { put("title", "bilibili 知名音乐 UP 主") }
                        }
                        putJsonObject("space") { put("l_img", Fake.img("banner")) }
                    }
                }
                path.endsWith("/x/web-interface/archive/related") -> 200 to ok { videos("data") }
                path.endsWith("/x/v2/reply/main") -> 200 to """{"code":0,"data":{"cursor":{"all_count":326,"is_end":true},
                    "upper":{"mid":300000},
                    "top_replies":[${reply(1, 300_000, Fake.videos[0].second, 6, "曲目单：1:23 海边的夏天，05:40 晚风。器材清单我放在动态里了，大家慢慢听[doge]", 1)}],
                    "replies":[
                        ${reply(2, 11, "吹海风的猫", 5, "03:15 这里的和声太好听了，戴耳机能听出左边有海浪声。", 0, ""","up_action":{"like":true,"reply":true},"rcount":12,"replies":[
                            ${reply(21, 300_000, Fake.videos[0].second, 6, "这是现场真收进来的，没有后期加", 0)},
                            ${reply(22, 12, "夜航船", 3, "原来如此，难怪这么自然[doge]", 0)}]""")},
                        ${reply(3, 13, "纸飞机", 2, "想问一下两支话筒是怎么摆的？我在阳台录的时候总是有风噪，换了防风罩还是不行，是不是位置太高了？\n另外混响用的是哪个插件，方便说一下吗，谢谢！", 0, pictures = 1)},
                        ${reply(4, 14, "今天也要早睡", 0, "第一！", 0)}
                    ]}}"""
                path.endsWith("/x/v2/reply/reply") -> 200 to """{"code":0,"data":{"page":{"num":1,"size":20,"count":12},"upper":{"mid":300000},"replies":[
                    ${reply(21, 300_000, Fake.videos[0].second, 6, "这是现场真收进来的，没有后期加", 0)},
                    ${reply(22, 12, "夜航船", 3, "原来如此，难怪这么自然[doge]", 0)},
                    ${reply(23, 14, "今天也要早睡", 0, "学到了，回头我也去试试", 0)}]}}"""
                path.endsWith("/session_svr/get_sessions") -> 200 to """{"code":0,"data":{"has_more":0,"session_list":[
                    ${session(12, "好呀，那下周见", 0, top = 1)},
                    ${session(300000, "谢谢支持！器材清单我整理好以后发在动态里", 3)},
                    ${session(13, "这个活动是什么时候截止来着？我看公告里没有写清楚", 120, dnd = 1)},
                    ${session(14, "[doge]", 0)}]}}"""
                path.endsWith("/session_svr/single_unread") -> 200 to """{"code":0,"data":{"follow_unread":2,"unfollow_unread":1}}"""
                path.endsWith("/account/v1/user/cards") -> 200 to """{"code":0,"data":[
                    {"mid":12,"name":"夜航船","face":"${Fake.img("face-12")}"},{"mid":300000,"name":"${Fake.videos[0].second}","face":"${Fake.img("up-0")}"},
                    {"mid":13,"name":"纸飞机","face":"${Fake.img("face-13")}"},{"mid":14,"name":"今天也要早睡","face":"${Fake.img("face-14")}"}]}"""
                path.endsWith("/svr_sync/fetch_session_msgs") -> 200 to chat()
                path.endsWith("/main/suggest") -> 200 to """{"code":0,"result":{"tag":[${
                    listOf("周杰伦", "周杰伦 晴天 现场", "周深", "周深 大鱼", "周末 歌单", "周传雄 黄昏", "周笔畅").joinToString(",") {
                        """{"value":"$it","name":"<em class=\"suggest_high_light\">周</em>${it.drop(1)}"}"""
                    }}]}}"""
                path.endsWith("/x/relation/stat") -> 200 to """{"code":0,"data":{"following":186,"follower":42}}"""
                path.endsWith("/x/space/wbi/arc/search") -> 200 to """{"code":0,"data":{"page":{"count":143},"list":{"vlist":[${
                    Fake.videos.mapIndexed { i, v ->
                        """{"bvid":"${Fake.bvid(i)}","aid":${i + 1},"title":"${v.first}","pic":"${Fake.img("cover-$i")}","author":"UP","length":"0${i % 9}:3$i","play":${4800 * (i + 3)},"video_review":${i * 31},"created":1760000000}"""
                    }.joinToString(",")}]}}}"""
                path.endsWith("/x/polymer/web-dynamic/v1/feed/space") -> 200 to dynamics()
                path.endsWith("/x/web-interface/history/cursor") -> 200 to """{"code":0,"data":{"cursor":{},"list":[${
                    Fake.videos.take(6).mapIndexed { i, v ->
                        val at = System.currentTimeMillis() / 1000 - i * 40_000L
                        """{"title":"${v.first}","cover":"${Fake.img("cover-$i")}","history":{"bvid":"${Fake.bvid(i)}","oid":${i + 1},"cid":9},"author_name":"${v.second}","author_mid":7,"author_face":"${Fake.img("up-$i")}","view_at":$at,"progress":${if (i == 2) -1 else 60 * (i + 1)},"duration":480}"""
                    }.joinToString(",")}]}}"""
                path.endsWith("/x/v3/fav/folder/created/list-all") ->
                    200 to """{"code":0,"data":{"list":[{"id":1,"title":"默认收藏夹","media_count":128},{"id":2,"title":"现场","media_count":36},{"id":3,"title":"学吉他","media_count":9}]}}"""
                path.endsWith("/x/v3/fav/resource/list") -> 200 to """{"code":0,"data":{"has_more":false,"medias":[${
                    Fake.videos.take(7).mapIndexed { i, v ->
                        """{"id":${i + 1},"type":2,"bvid":"${Fake.bvid(i)}","title":"${if (i == 3) "已失效视频" else v.first}","cover":"${Fake.img("cover-$i")}","attr":${if (i == 3) 9 else 0},"duration":300,"upper":{"mid":7,"name":"${v.second}"},"cnt_info":{"play":52000,"danmaku":310}}"""
                    }.joinToString(",")}]}}"""
                else -> 404 to """{"code":-404,"message":"preview"}"""
            }
            Response.Builder()
                .request(request)
                .protocol(Protocol.HTTP_1_1)
                .code(code)
                .message(if (code == 200) "OK" else "Not Found")
                .body(body.toResponseBody("application/json".toMediaType()))
                .build()
        }.build()

        private fun session(mid: Int, text: String, unread: Int, top: Int = 0, dnd: Int = 0) =
            """{"talker_id":$mid,"session_type":1,"top_ts":$top,"is_dnd":$dnd,"unread_count":$unread,"session_ts":${(System.currentTimeMillis() - mid * 1000L) * 1000},
                "last_msg":{"sender_uid":$mid,"msg_type":1,"msg_seqno":9,"msg_key":9,"timestamp":1,"content":"{\"content\":\"$text\"}"}}"""

        private fun chat(): String {
            val now = System.currentTimeMillis() / 1000
            fun message(seq: Int, mine: Boolean, type: Int, content: String, extra: String = "") =
                """{"msg_seqno":$seq,"msg_key":${1000 + seq},"sender_uid":${if (mine) Fake.BILI_MID else 12},"timestamp":${now - 700 + seq * 60},"msg_type":$type,"content":${kotlinx.serialization.json.JsonPrimitive(content)}$extra}"""
            return """{"code":0,"data":{"has_more":0,"min_seqno":1,"max_seqno":9,"e_infos":[{"text":"[doge]","url":"${Fake.img("emote")}"}],"messages":[
                ${message(9, true, 1, """{"content":"好呀，那下周见"}""")},
                ${message(8, false, 99, "{}")},
                ${message(7, false, 1, """{"content":"周末有空一起去录吗？我找到一个很安静的地方[doge]"}""")},
                ${message(6, true, 1, """{"content":"发错了"}""", ""","msg_status":1""")},
                ${message(5, false, 7, """{"title":"${Fake.videos[1].first}","author":"${Fake.videos[1].second}","thumb":"${Fake.img("cover-1")}","source":5,"bvid":"${Fake.bvid(1)}"}""")},
                ${message(4, true, 2, """{"url":"${Fake.img("comment-pic")}","width":1200,"height":800}""")},
                ${message(3, false, 18, """{"content":"[{\\"text\\":\\"对方还没有关注你，回复前只能发一条消息\\"}]"}""")},
                ${message(2, false, 1, """{"content":"谢谢关注，合作请发邮件"}""", ""","msg_source":8""")},
                ${message(1, true, 1, """{"content":"你好！想问一下阳台那期用的话筒"}""")}]}}"""
        }

        private fun reply(
            id: Int, mid: Int, name: String, level: Int, text: String, liked: Int, extra: String = "", pictures: Int = 0
        ) = """{"rpid":$id,"mid":$mid,"ctime":1760000000,"like":${900 / id},"action":$liked,
            "member":{"uname":"$name","avatar":"${Fake.img("face-$mid")}","level_info":{"current_level":$level}},
            "reply_control":{"location":"IP属地：浙江"},
            "content":{"message":"$text","emote":{"[doge]":{"url":"${Fake.img("emote")}"}}${
                if (pictures > 0) ""","pictures":[{"img_src":"${Fake.img("comment-pic")}","img_width":1200,"img_height":800}]""" else ""}}$extra}"""

        private fun dynamics(): String {
            fun item(id: Int, type: String, dynamic: String, extra: String = "") =
                """{"id_str":"$id","type":"$type","modules":{"module_author":{"name":"${Fake.videos[0].second}","face":"${Fake.img("up-0")}","mid":300000,"pub_time":"昨天 21:30","pub_action":"${if (type == "DYNAMIC_TYPE_AV") "投稿了视频" else ""}"},
                    "module_dynamic":$dynamic,"module_stat":{"forward":{"count":12},"comment":{"count":86},"like":{"count":2304}}}$extra}"""
            val archive = item(2, "DYNAMIC_TYPE_AV", """{"major":{"archive":{"bvid":"${Fake.bvid(1)}","title":"${Fake.videos[1].first}","cover":"${Fake.img("cover-1")}","duration_text":"12:34","stat":{"play":"18.3万","danmaku":"1204"}}}}""")
            val pictures = (1..5).joinToString(",") { """{"url":"${Fake.img("dyn-$it")}","width":1000,"height":1000}""" }
            return """{"code":0,"data":{"has_more":false,"offset":"","items":[
                ${item(1, "DYNAMIC_TYPE_DRAW", """{"major":{"opus":{"summary":{"text":"今天的海特别安静，下一期打算录一整晚的潮声。器材照放这里，需要清单的可以在评论区问。"},"pics":[$pictures]}}}""")},
                $archive,
                ${item(3, "DYNAMIC_TYPE_FORWARD", """{"desc":{"text":"这一期很多人没看到，再推荐一次"}}""", ""","orig":$archive""")}
            ]}}"""
        }

        private fun ok(data: JsonObjectBuilder.() -> Unit) = buildJsonObject {
            put("code", 0)
            put("message", "0")
            data()
        }.toString()

        private fun nav() = ok {
            putJsonObject("data") {
                put("isLogin", true)
                put("mid", Fake.BILI_MID)
                put("uname", "夜猫观察员")
                put("face", Fake.img("bili-face"))
                putJsonObject("wbi_img") {
                    put("img_url", "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png")
                    put("sub_url", "https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png")
                }
            }
        }

        private fun detail() = ok {
            putJsonObject("data") {
                put("aid", 1_000_000L)
                put("bvid", Fake.bvid(0))
                put("cid", 2_000_000L)
                put("title", Fake.videos[0].first)
                putJsonArray("pages") {
                    listOf("海边的夏天", "晚风", "灯塔与船", "返场：潮声").forEachIndexed { i, part ->
                        add(buildJsonObject { put("cid", 2_000_000L + i); put("page", i + 1); put("part", part); put("duration", 188 + i) })
                    }
                }
                putJsonObject("ugc_season") {
                    put("id", 1); put("title", "海边录音计划")
                    putJsonArray("sections") {
                        add(buildJsonObject {
                            putJsonArray("episodes") {
                                for (i in 0..5) add(buildJsonObject {
                                    put("bvid", Fake.bvid(i)); put("cid", 2_000_000L + i); put("title", "第 ${i + 1} 期 ${Fake.videos[i].first}")
                                })
                            }
                        })
                    }
                }
                put("pic", Fake.img("cover-0"))
                put("desc", "在海边录的一期现场，收音用的是两支小振膜话筒，后期只做了很轻的混响。\n曲目单和器材清单在评论区置顶，喜欢的话欢迎点赞收藏，下一期想听什么也可以留言告诉我。")
                put("tname", "音乐现场")
                put("duration", 754)
                put("pubdate", 1_760_000_000L)
                putJsonObject("owner") { put("mid", 300_000L); put("name", Fake.videos[0].second); put("face", Fake.img("up-0")) }
                putJsonObject("stat") {
                    put("view", 183_200L); put("danmaku", 1_204L); put("reply", 326L)
                    put("favorite", 8_800L); put("coin", 4_100L); put("like", 12_600L); put("share", 1_930L)
                }
            }
        }

        private fun JsonObjectBuilder.videos(name: String) = putJsonArray(name) {
            Fake.videos.forEachIndexed { i, (title, up) ->
                add(buildJsonObject {
                    put("aid", 1_000_000L + i)
                    put("bvid", Fake.bvid(i))
                    put("title", title)
                    put("pic", Fake.img("cover-$i"))
                    putJsonObject("owner") {
                        put("mid", 300_000L + i)
                        put("name", up)
                        put("face", Fake.img("up-$i"))
                    }
                    putJsonObject("stat") {
                        put("view", 3_200L + i * 48_731L % 2_400_000L)
                        put("danmaku", 18L + i * 377L % 9_000L)
                    }
                    put("duration", 95 + i * 137 % 1500)
                })
            }
        }
    }

    // ==================== 假数据 ====================

    private object Fake {
        /** 存储管理里的样例：长短不一的名字、正在用的、没下完的都有。 */
        fun shelves(folder: File): List<StorageShelf> {
            val day = 24 * 3600_000L
            fun ago(days: Int) = System.currentTimeMillis() - days * day
            fun item(kind: StorageKind, id: String, title: String, megabytes: Double, days: Int, detail: String = "", inUse: Boolean = false, path: String? = null) =
                StorageItem(kind, id, title, (megabytes * STORAGE_MEGABYTE).toLong(), detail, used = ago(days), inUse = inUse, path = path)
            fun song(id: String, name: String, singer: String, megabytes: Double, days: Int, inUse: Boolean = false) =
                item(StorageKind.MUSIC, id, name, megabytes, days, "$singer · 无损 SQ", inUse).copy(image = img(id), song = Song(id.drop(1).toLong(), name, singer))
            return listOf(
                MemoryShelf(StorageKind.MUSIC, listOf(
                    song("m1", "稻香", "周杰伦", 34.2, 0, inUse = true), song("m2", "平凡之路", "朴树", 51.7, 3),
                    song("m3", "一首名字特别特别长、长到一行放不下、只好用省略号收尾的歌（Live 版）", "好几位歌手 / 还有乐队 / 还有合唱团", 88.4, 45)
                ) + (4..11).map { song("m$it", "起风了 $it", "买辣椒也用券", 60.0 - it * 4, it * 20) }),
                MemoryShelf(StorageKind.WALLPAPER, List(6) {
                    item(
                        StorageKind.WALLPAPER, "w$it", if (it % 2 == 0) "海边的列车 $it" else "12 月 $it 日的壁纸", 9.5 - it, it * 9,
                        inUse = it == 1, path = File(folder, "w$it.png").path
                    )
                }),
                MemoryShelf(StorageKind.DOWNLOAD, listOf(
                    item(StorageKind.DOWNLOAD, "file:1", "【4K】跨年晚会全程回放 [BV1xx411c7mD].mp4", 1890.0, 12, path = "content://1"),
                    item(StorageKind.DOWNLOAD, "song:2", "晴天", 41.0, 30, "周杰伦 · 无损 SQ", path = "content://2").copy(image = img("d2"), song = Song(2, "晴天", "周杰伦")),
                    item(StorageKind.DOWNLOAD, "video:3", "正在下的视频", 230.0, 0, inUse = true),
                    item(StorageKind.DOWNLOAD, "file:4", "旅行照片.zip", 77.0, 80, path = "content://4")
                )),
                MemoryShelf(StorageKind.OTHER, listOf(
                    item(StorageKind.OTHER, "covers", tr("封面和图片"), 128.0, 0, tr("再看到时会重新下载")),
                    item(StorageKind.OTHER, "updates", tr("更新安装包"), 48.0, 12, tr("装好以后就没用了")),
                    item(StorageKind.OTHER, "web", tr("网页缓存"), 21.0, 1, tr("删了会自动重新生成")),
                    item(StorageKind.OTHER, "logs", tr("运行日志"), 1.2, 0, tr("反馈问题时用得到")),
                    item(StorageKind.OTHER, "leftovers", tr("没存完的临时文件"), 6.0, 3)
                )),
                MemoryShelf(StorageKind.ACCOUNT, listOf(
                    StorageItem(StorageKind.ACCOUNT, "site", tr("NekoPlayer 账号"), 812, "小猫"),
                    StorageItem(StorageKind.ACCOUNT, "netease", tr("网易云音乐"), 1400, "听歌的猫"),
                    StorageItem(StorageKind.ACCOUNT, "bili", tr("哔哩哔哩"), 960)
                )),
                MemoryShelf(StorageKind.APP, listOf(
                    StorageItem(StorageKind.APP, "program", tr("软件本体"), 96 * STORAGE_MEGABYTE, tr("卸载软件才会删掉")),
                    StorageItem(StorageKind.APP, "data", tr("收藏、歌单和设置"), 345_000, tr("都是你存的内容，这里不删"))
                ))
            )
        }

        val videoMusic = object : VideoMusicActions {
            override fun listen(songs: List<Song>, index: Int, positionMs: Long) = Unit
            override fun openAsMusic(songs: List<Song>, index: Int, positionMs: Long) = Unit
            override fun enqueue(songs: List<Song>) = Unit
            override fun addToPlaylist(song: Song) = Unit
            override fun toggleFavorite(song: Song) = Unit
            override fun isFavorite(song: Song) = false
        }
        val release = ReleaseInfo(
            version = "9.9.9", title = "v9.9.9", notes = "- 评论区可以点赞和回复\n- 视频能当音乐播放，加进歌单\n- 更新直接在软件里下载安装",
            pageUrl = "https://github.com/", publishedAt = "2026-12-20T07:04:52Z", apkUrl = "https://github.com/a.apk", apkSize = 48_000_000L
        )

        const val BILI_MID = 20240601L
        const val FRAME = "newyear2027"
        const val WALLPAPER = "https://preview.invalid/wallpaper.jpg"

        fun img(name: String) = "https://p1.music.126.net/preview/$name.jpg"
        fun bvid(i: Int) = "BV1Pv4y1N7a$i"

        private val tracks = listOf(
            "晴天" to "周杰伦", "后来" to "刘若英", "光年之外" to "G.E.M.邓紫棋", "平凡之路" to "朴树",
            "小幸运" to "田馥甄", "起风了" to "买辣椒也用券", "稻香" to "周杰伦", "夜曲" to "周杰伦",
            "演员" to "薛之谦", "年少有为" to "李荣浩", "红豆" to "王菲", "漠河舞厅" to "柳爽",
            "孤勇者" to "陈奕迅", "如愿" to "王菲", "海阔天空" to "Beyond", "倔强" to "五月天",
            "七里香" to "周杰伦", "那些年" to "胡夏", "匆匆那年" to "王菲", "温柔" to "五月天"
        )
        val songs = tracks.mapIndexed { i, (name, artist) -> Song(id = 186_000L + i, nm = name, ar = artist, pc = img("song-$i")) }

        /** 正在播放的是虚构的歌，歌词也是为预览随手写的。 */
        val current = Song(id = 1_901_371_647L, nm = "海边的夏天", ar = "椰子汽水乐队", pc = img("now-playing"))

        private val lyricText = listOf(
            "风把傍晚吹成橘色" to "The wind paints the evening orange",
            "海浪在脚边写下名字" to "Waves write our names by our feet",
            "我们数着远处的灯塔" to "We count the lighthouses far away",
            "一闪一闪像没说完的话" to "Blinking like words left unsaid",
            "把夏天装进玻璃瓶" to "Put the summer in a glass bottle",
            "寄给明年的自己" to "And mail it to next year's me",
            "如果你也在听这首歌" to "If you are listening to this song too",
            "就当我们又见了一面" to "Let's call it meeting once again",
            "晚风还在吹" to "The evening breeze keeps blowing",
            "我们还在这里" to "And we are still here"
        )
        val lyrics = lyricText.mapIndexed { i, (text, translation) ->
            val start = 12.0 + i * 7.5
            LyricLine(
                time = start,
                text = text,
                words = text.mapIndexed { j, ch -> LyricWord(ch.toString(), start + j * 0.45, 0.45) },
                translation = translation
            )
        }
        val progress = PlaybackProgress(positionMs = 51_000, durationMs = 245_000, lyricIndex = 5)

        val videos = listOf(
            "【4K】在京都的雨天，用一整天慢慢散步" to "旅行的猫",
            "用 30 天自学钢琴，弹给奶奶听的那首歌" to "钢琴小白日记",
            "【翻唱】深夜的一首歌，送给还没睡的你" to "夜听电台",
            "我把家里的旧阳台改造成了小花园" to "周末木工房",
            "【科普】为什么猫咪总喜欢待在纸箱里？" to "猫咪研究所",
            "一口气看完中国古代建筑的屋顶演变" to "建筑漫游指南",
            "第一次做红烧肉就成功的秘诀" to "家常菜研究室",
            "【吉他】十分钟学会一段民谣前奏" to "吉他教室",
            "城市夜景延时摄影：上海的 24 小时" to "延时摄影师",
            "【原创动画】一只猫的平凡一天" to "小小动画工作室",
            "骑行川藏线的第 18 天，终于看到了雪山" to "骑车去远方",
            "把 1000 张照片拼成一幅画是什么体验" to "手作实验室",
            "【合集】适合下雨天听的 20 首歌" to "歌单搬运工",
            "从零开始搭一台安静的桌面电脑" to "数码小课堂",
            "跟着纪录片去敦煌看壁画" to "文博探访",
            "冬天一定要吃一次的铜锅涮肉" to "胡同里的吃货",
            "【舞蹈】青春有你，一镜到底" to "舞蹈社日常",
            "用乐高还原童年的小卖部" to "积木小镇",
            "我在东北看了一整晚的极光" to "追光的人",
            "一个人的露营：雨夜、篝火和泡面" to "山野小记"
        )

        val actions = object : SongActions {
            override fun play(song: Song) = Unit
            override fun playAll(songs: List<Song>) = Unit
            override fun queue(song: Song) = Unit
            override fun toggleFav(song: Song) = Unit
            override fun isFav(song: Song) = song.id % 3L == 0L
            override fun addToPlaylist(song: Song) = Unit
        }

        val musicCallbacks = MusicCallbacks({}, {}, {}, {}, {}, {}, {}, {}, {}, {})
        val mineCallbacks = MineCallbacks({}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {})

        fun uiState(): UiState {
            val now = System.currentTimeMillis()
            return UiState(
                recPlaylists = listOf(
                    "华语经典｜那些年我们一起听过的歌", "深夜治愈｜写给失眠的你", "通勤必备｜元气满满的早晨",
                    "古风雅韵｜一曲诗词一场梦", "民谣时光｜吉他与远方", "电子律动｜夜跑专属"
                ).mapIndexed { i, name -> PersonalizedItem(id = 7_100_000L + i, name = name, picUrl = img("playlist-$i")) },
                recSongs = songs.drop(4).take(10),
                queue = listOf(current) + songs.take(12),
                currentIndex = 0,
                isPlaying = true,
                positionMs = progress.positionMs,
                durationMs = progress.durationMs,
                lyrics = lyrics,
                lyricIndex = progress.lyricIndex,
                history = listOf(current) + songs.take(14),
                favorites = songs.filter { it.id % 3L == 0L },
                playlists = listOf(
                    Playlist("p1", "通勤路上", songs.take(12).toMutableList()),
                    Playlist("p2", "深夜循环", songs.drop(5).take(8).toMutableList()),
                    Playlist("p3", "周末午后", songs.drop(2).take(15).toMutableList()),
                    Playlist("p4", "学习专注", songs.toMutableList())
                ),
                user = User(id = "10086", username = "nekofan", nickname = "喵喵不吃鱼", avatar = img("avatar")),
                loggedIn = true,
                ncAccount = NcAccountState(userId = 3_221_001L, nickname = "云村喵喵", avatarUrl = img("nc-avatar"), vipType = 11, vipExpireTime = now + 86_400_000L * 120, isValid = true),
                kgAccount = KgAccountState(userId = 88_001L, nickname = "酷狗喵", avatar = img("kg-avatar"), vipType = 1, isValid = true, platform = 1)
            )
        }

        fun social(): SocialUiState {
            val now = System.currentTimeMillis()
            fun peer(id: String, name: String, avatar: Boolean = true) =
                SocialProfile(id = id, username = "user$id", nickname = name, avatar = if (avatar) img("social-$id") else "")
            fun text(peer: SocialProfile, text: String) = SocialMessage(id = "m-${peer.id}", senderId = peer.id, text = text)
            val conversations = listOf(
                SocialConversation("c1", peer("1", "小鱼干"), "1", text(peer("1", "小鱼干"), "今晚一起听歌吗？我新建了一个歌单"), unread = 2, updatedAt = now - 6 * 60_000L),
                SocialConversation("c2", peer("2", "阿橘"), "2", SocialMessage(id = "m-2", senderId = "2", kind = "song", song = SocialSong(id = 186_000, nm = "晴天", ar = "周杰伦")), unread = 1, updatedAt = now - 47 * 60_000L),
                SocialConversation("c3", peer("3", "夏天的风"), "3", text(peer("3", "夏天的风"), "谢谢你的推荐，这首真的好好听"), updatedAt = now - 3 * 3_600_000L),
                SocialConversation("c4", peer("4", "Momo", avatar = false), "4", text(peer("4", "Momo"), "哈哈哈哈好的"), updatedAt = now - 26 * 3_600_000L),
                SocialConversation("c5", peer("5", "猫猫观察员"), "5", SocialMessage(id = "m-5", senderId = "5", deleted = true), updatedAt = now - 3 * 86_400_000L),
                SocialConversation("c6", peer("6", "深夜电台主播"), "6", text(peer("6", "深夜电台主播"), "下周的节目想放你分享的那首"), updatedAt = now - 6 * 86_400_000L)
            )
            return SocialUiState(started = true, conversations = conversations, unread = 3, online = setOf("1", "3"), sseConnected = true)
        }

        /** 关注动态和别人的主页：正在听、收藏、评论、分享，听歌记录。 */
        fun socialFeed(): SocialUiState {
            val now = System.currentTimeMillis()
            fun peer(id: String, name: String) =
                SocialProfile(id = id, username = "user$id", nickname = name, avatar = img("social-$id"))
            fun song(id: Long, name: String, artist: String) = SocialSong(id = id, nm = name, ar = artist, pc = img("cover-$id"))
            val fish = peer("1", "小鱼干")
            val orange = peer("2", "阿橘")
            val night = song(1, "夜曲", "周杰伦")
            val sunny = song(2, "晴天", "周杰伦")
            val playlist = SocialPlaylist(
                id = "list-1", owner = fish, name = "下雨天听的歌", description = "写作业的时候放", cover = img("cover-2"),
                count = 26, createdAt = now - 3_600_000L, updatedAt = now - 600_000L
            )
            val listening = listOf(
                SocialListening(fish, night, "网易云音乐", 80_000, 226_000, now - 600_000, now - 30_000),
                SocialListening(orange, song(3, "后来", "刘若英"), "酷狗音乐", 12_000, 341_000, now - 60_000, now - 10_000)
            )
            val pictures = (1..4).map { SocialImage("k$it", img("cover-$it"), 800, 600) }
            val feed = listOf(
                SocialFeedItem(
                    "post", "t1", fish, song = night, text = "昨晚下雨，在阳台上把这首循环了一晚上。\n有没有人也喜欢雨天听慢歌？",
                    images = pictures, audience = "mutual", createdAt = now - 8 * 60_000L, likes = 12, replies = 2, liked = true, owned = true
                ),
                SocialFeedItem(
                    "post", "t2", orange, text = "新买的耳机到了", images = pictures.take(1),
                    createdAt = now - 15 * 60_000L, likes = 0, replies = 0
                ),
                SocialFeedItem("comment", "a1", orange, likes = 3, song = sunny, text = "高中每天放学都在听，现在听还是会想起那个夏天", createdAt = now - 20 * 60_000L),
                SocialFeedItem("playlist", "p1", orange, playlist = playlist.copy(owner = orange), createdAt = now - 3_600_000L),
                SocialFeedItem("favorite", "a2", fish, song = song(4, "稻香", "周杰伦"), createdAt = now - 2 * 3_600_000L),
                SocialFeedItem(
                    "share", "s1", fish,
                    share = SocialShare(token = "t1", platform = "网易云音乐", song = song(5, "七里香", "周杰伦"), message = "这首前奏一响就是夏天", sharer = fish, createdAt = now - 5 * 3_600_000L),
                    createdAt = now - 5 * 3_600_000L
                )
            )
            val profile = fish.copy(
                bio = "白天上班，晚上听歌", followers = 12, following = 8, isFollowing = true, followsYou = true,
                listening = listening[0],
                recentSongs = listOf(SocialPlay(night, "网易云音乐", 3, now - 60_000), SocialPlay(song(4, "稻香", "周杰伦"), "网易云音乐", 1, now - 3_600_000)),
                topSongs = listOf(SocialPlay(sunny, "网易云音乐", 27, now - 86_400_000), SocialPlay(night, "网易云音乐", 3, now - 60_000)),
                posts = feed.take(1),
                activities = feed.drop(2).take(2).map { it.copy(user = fish) },
                playlists = listOf(playlist)
            )
            return SocialUiState(
                started = true, feed = feed, listening = listening, noticeUnread = 4,
                discover = SocialDiscoverResp(
                    songs = listOf(SocialHotSong(sunny, "网易云音乐", 12, 40), SocialHotSong(night, "酷狗音乐", 3, 5)),
                    playlists = listOf(playlist.copy(likes = 8)),
                    people = listOf(orange.copy(recent = sunny), peer("3", "夏天的风").copy(bio = "爱听老歌", isFollowing = true))
                ),
                post = PostDraft("今天的晚霞好看", audience = "followers"),
                postPictures = listOf(
                    PickedImage(1, android.net.Uri.parse(img("cover-1")), image = pictures[0]),
                    PickedImage(2, android.net.Uri.parse(img("cover-2"))),
                    PickedImage(3, android.net.Uri.parse(img("cover-3")), error = "网络连接失败")
                ),
                panels = listOf(SocialPanel.Profile(1, "1", profile)),
                preferences = SocialPreferences(favorites = "none", comments = "followers", playlists = "everyone", discoverable = true)
            )
        }

        /** 一段有图片、歌单和引用的私信。 */
        fun chat(): SocialUiState {
            val base = social()
            val conversation = base.conversations.first()
            val now = System.currentTimeMillis()
            fun message(seq: Long, owned: Boolean, text: String = "", attachment: SocialAttachment? = null, quote: SocialQuote? = null) = SocialMessage(
                id = "m$seq", seq = seq, conversationId = "c1", sender = conversation.peer, senderId = if (owned) "me" else "1",
                text = text, attachment = attachment, quote = quote, createdAt = now - (10 - seq) * 60_000L, owned = owned
            )
            val pictures = (1..3).map { SocialImage("k$it", img("cover-$it"), 800, 600) }
            val list = SocialPlaylist(id = "x", name = "下雨天听的歌", cover = img("cover-2"), count = 26)
            val messages = listOf(
                message(1, false, "今晚一起听歌吗？"),
                message(2, true, attachment = SocialAttachment("playlist", "这个歌单给你", playlist = list)),
                message(3, false, attachment = SocialAttachment("images", "刚拍的", images = pictures)),
                message(4, true, "真好看", quote = SocialQuote("m3", 3, "1", "小鱼干", "images", "刚拍的")),
                message(5, false, "哈哈哈", quote = SocialQuote("m2", 2, "me", "我", "text", deleted = true))
            )
            return base.copy(active = conversation, messages = messages, quoting = messages[2])
        }

        /** 有几个人戴着头像框。 */
        fun framed(state: SocialUiState): SocialUiState {
            fun SocialProfile.wear() = if (id == "1" || id == "3") copy(frame = FRAME) else this
            return state.copy(
                conversations = state.conversations.map { it.copy(peer = it.peer?.wear()) },
                feed = state.feed.map { it.copy(user = it.user?.wear()) },
                listening = state.listening.map { it.copy(user = it.user?.wear()) }
            )
        }

        /** 主页弹窗里的其余几层。 */
        fun socialPanels(): List<Pair<String, List<SocialPanel>>> {
            val home = socialFeed().panels.single() as SocialPanel.Profile
            val fish = home.profile!!
            val people = listOf("阿橘", "夏天的风", "Momo", "猫猫观察员", "一个名字特别特别特别长的深夜电台主播").mapIndexed { i, name ->
                SocialProfile(
                    id = "9$i", username = "user9$i", nickname = name, avatar = if (i == 2) "" else img("social-$i"),
                    bio = if (i % 2 == 0) "白天上班，晚上听歌" else "", isFollowing = i % 3 == 0
                )
            } + fish.copy(id = "me", nickname = "我", isSelf = true)
            val songs = listOf("晴天" to "周杰伦", "后来" to "刘若英", "稻香" to "周杰伦", "夜曲" to "周杰伦", "七里香" to "周杰伦", "海阔天空" to "Beyond")
                .mapIndexed { i, (name, artist) -> SocialSong(id = i + 1L, nm = name, ar = artist, pc = img("cover-$i")) }
            val list = fish.playlists.single().copy(songs = songs)
            val post = socialFeed().feed.first()
            val now = System.currentTimeMillis()
            val replies = listOf(
                SocialReply("r1", "t1", people[0], "我也喜欢！雨天最适合听这首", createdAt = now - 6 * 60_000L),
                SocialReply("r2", "t1", fish, "握手", SocialReplyParent("r1", people[0], "我也喜欢！雨天最适合听这首"), now - 5 * 60_000L, owned = true),
                SocialReply("r3", "t1", people[4], "晚安", SocialReplyParent("r0", people[1], ""), now - 2 * 60_000L)
            )
            val about = SocialNoticeAbout("post", "昨晚下雨，在阳台上把这首循环了一晚上。", image = img("cover-1"))
            val notices = listOf(
                SocialNotice(9, SocialNotice.REPLY, people[0], "t1", "r1", "我也喜欢！雨天最适合听这首", about, now - 6 * 60_000L),
                SocialNotice(8, SocialNotice.LIKE, people[1], "t1", about = about, createdAt = now - 7 * 60_000L),
                SocialNotice(7, SocialNotice.FOLLOW, people[4], createdAt = now - 3_600_000L, read = true),
                SocialNotice(6, SocialNotice.COMMENT_LIKE, people[2], "c1", about = SocialNoticeAbout("comment", "想起那个夏天", songs[0]), createdAt = now - 7_200_000L, read = true),
                SocialNotice(5, SocialNotice.MUTED, ref = (now + 86_400_000L).toString(), text = "刷屏", createdAt = now - 86_400_000L, read = true),
                SocialNotice(4, SocialNotice.REMOVED, text = "加我看更多\n广告或刷屏", createdAt = now - 86_400_000L, read = true)
            )
            return listOf(
                "item" to listOf(SocialPanel.Item(8, post.id, post, replies, more = false, replyTo = replies[0])),
                "notices" to listOf(SocialPanel.Notices(9, notices, more = false)),
                "likers" to listOf(home, SocialPanel.Likers(10, post.id, people)),
                "people" to listOf(home, SocialPanel.People(2, fish, true, people, 30, more = false)),
                "playlist" to listOf(home, SocialPanel.Playlist(3, list.id, list)),
                "myplaylist" to listOf(home, SocialPanel.Playlist(4, list.id, list.copy(owned = true, localId = "1"))),
                "privacy" to listOf(home, SocialPanel.Privacy(5)),
                "myprofile" to listOf(SocialPanel.Profile(6, "1", fish.copy(isSelf = true, playlists = emptyList()))),
                "failed" to listOf(home, SocialPanel.Playlist(7, "x", error = "歌单不存在或没有公开"))
            )
        }

        fun watchHistory(): List<WatchEntry> {
            val now = System.currentTimeMillis()
            return videos.take(6).mapIndexed { i, (title, up) ->
                val duration = 300 + i * 211
                WatchEntry(
                    bvid = bvid(i), aid = 1_000_000L + i, cid = 5_000_000L + i, title = title,
                    cover = img("cover-$i"), upName = up, durationSec = duration,
                    positionMs = duration * 1000L * (15 + i * 13) / 100, updatedAt = now - i * 3_600_000L
                )
            }
        }
    }

    // ==================== 反射调用 private 的 @Composable ====================

    /** Compose 编译后的签名是 (参数..., Composer, changed)；private 函数没有空值检查，用不到的 vm 可以传 null。 */
    @Composable
    private fun CallPrivate(owner: String, name: String, vararg args: Any?) {
        val method = remember(owner, name) {
            Class.forName(owner).declaredMethods.single { it.name == name }.apply { isAccessible = true }
        }
        method.invoke(null, *args, currentComposer, 0)
    }

    companion object {
        const val SUBTITLE = "其实旧电脑拿来做音乐服务器绰绰有余，真正要花心思的是硬盘和电源，这两样坏了最麻烦"
        val OUTPUT: String? = System.getenv("NEKO_UI_PREVIEW_DIR")?.takeIf { it.isNotBlank() }
        /** 只画名字里含这些字的页面，逗号分开；不设就全画。 */
        val ONLY: List<String> = System.getenv("NEKO_UI_PREVIEW_ONLY").orEmpty().split(',').filter { it.isNotBlank() }
    }
}
