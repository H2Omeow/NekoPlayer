package top.nekoh2o.player

import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.Manifest
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import top.nekoh2o.player.background.TransferService
import top.nekoh2o.player.data.repo.StorageAccess
import top.nekoh2o.player.hotfix.Hotfix
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.ui.screens.video.VideoPages
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.account.openAccountPage
import top.nekoh2o.player.ui.festival.MidnightLayer
import top.nekoh2o.player.ui.festival.MidnightStyle
import top.nekoh2o.player.ui.festival.rememberFestival
import top.nekoh2o.player.ui.festival.watchFromStart
import top.nekoh2o.player.ui.local.LocalAsk
import top.nekoh2o.player.ui.local.LocalMediaHost
import top.nekoh2o.player.ui.local.LocalVideoScreen
import top.nekoh2o.player.ui.nav.MainScaffold
import top.nekoh2o.player.ui.social.ShareSongSheet
import top.nekoh2o.player.ui.theme.CustomFont
import top.nekoh2o.player.ui.theme.NekoTheme
import top.nekoh2o.player.social.SocialPush
import top.nekoh2o.player.update.UpdateChecker
import top.nekoh2o.player.widget.Widgets

class MainActivity : ComponentActivity() {

    private val vm: PlayerViewModel by viewModels()

    private val notifPermission =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    private var storageAnswer: CompletableDeferred<Boolean>? = null
    private val storagePermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        storageAnswer?.complete(granted)
        storageAnswer = null
    }

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(NekoI18n.wrap(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        )
        super.onCreate(savedInstanceState)
        if (SystemCompat.wrongPackage) return askForNormalPackage()
        // 主题里已经声明过；有的手机系统只认窗口上的这个开关
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) window.decorView.isForceDarkAllowed = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            notifPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                for (answer in StorageAccess.requests) {
                    storageAnswer = answer
                    storagePermission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                }
            }
        }
        // 转屏之类的重建不算重新打开
        if (savedInstanceState == null) VideoPages.onAppOpened()
        // 冷启动时若由深链拉起（浏览器登录完成回跳），处理携带的 token
        handleAuthDeepLink(intent)
        SocialDeepLinks.handle(intent)
        AppPages.handle(intent)
        setContent {
            val state by vm.ui.collectAsState()

            LaunchedEffect(state.loggedIn, state.settings.socialPushEnabled) {
                SocialPush.update(applicationContext, state.loggedIn && state.settings.socialPushEnabled)
            }

            // 屏幕方向只在这里设：开了「横屏模式」就一直横着，否则听全屏视频的
            val orientation = if (state.settings.landscapeMode) ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
            else Immersive.orientation ?: ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            LaunchedEffect(orientation) { requestedOrientation = orientation }

            // 壁纸开启且已拿到图时才让控件透明，否则白字会落到纯色底上
            val translucent = state.settings.globalBgEnabled && state.wallpaperUrl != null
            val customFont = remember(state.settings.customFontPath) {
                CustomFont.load(state.settings.customFontPath)
            }
            val festival = rememberFestival(vm.festivalClock, state.settings)

            NekoTheme(
                controlAlpha = state.settings.controlAlpha,
                translucent = translucent,
                uiScale = state.settings.uiScale,
                customFont = customFont,
                festive = festival.themed
            ) {
                var fullPlayer by remember { mutableStateOf(false) }
                val snackbar = remember { SnackbarHostState() }
                LaunchedEffect(Unit) { vm.closePlayer.collect { fullPlayer = false } }
                // 从播放器的评论里点开用户主页再发私信，要让出播放器才看得到聊天
                LaunchedEffect(Unit) { vm.socialVm.chatOpened.collect { fullPlayer = false } }
                LaunchedEffect(fullPlayer) { vm.socialVm.setCovered(fullPlayer) }
                // 零点那一刻盖着整个屏幕
                var midnight by remember { mutableStateOf(false) }
                val watching by vm.localMedia.watching.collectAsState()

                // 全屏播放器打开时，把主界面整棵子树从无障碍树中移除，
                // 否则 TalkBack 仍会朗读被遮住的主界面内容，需多次切换才能到达全屏播放器。
                Box(
                    Modifier.then(
                        if (fullPlayer || midnight || watching != null) Modifier.clearAndSetSemantics { } else Modifier
                    )
                ) {
                    MainScaffold(
                        vm = vm,
                        snackbar = snackbar,
                        festival = festival,
                        covered = fullPlayer || midnight || watching != null,
                        onOpenFullPlayer = { fullPlayer = true },
                        onStartSsoLogin = { startSsoLogin() }
                    )
                }

                AnimatedVisibility(
                    visible = fullPlayer && !Immersive.pip,
                    enter = slideInVertically { it },
                    exit = slideOutVertically { it }
                ) {
                    top.nekoh2o.player.ui.screens.FullPlayerScreen(
                        vm = vm,
                        onClose = { fullPlayer = false }
                    )
                }
                watching?.takeUnless { Immersive.pip }?.let { watch ->
                    LocalVideoScreen(
                        watch,
                        onListen = { vm.listenToLocal(watch.song, it); fullPlayer = true },
                        onInfo = { vm.localMedia.ask(LocalAsk.Info(watch.song)) },
                        onClose = vm.localMedia::closeVideo
                    )
                }
                if (fullPlayer && watching == null) BackHandler { fullPlayer = false }
                if (fullPlayer || watching != null) {
                    // 主界面的提示条被挡住了，在最上面再显示一份
                    if (!Immersive.pip) Box(Modifier.fillMaxSize().safeDrawingPadding(), Alignment.BottomCenter) {
                        SnackbarHost(snackbar)
                    }
                }

                if (!Immersive.pip) {
                    // 分享弹窗放在最上层，歌曲列表、聊天和全屏播放器共用
                    ShareSongSheet(vm)
                    LocalMediaHost(vm.localMedia, vm::toast)
                    // 用户主页和公开歌单同理：社区、评论区、「我的」都能打开
                    top.nekoh2o.player.ui.social.SocialPanelHost(vm.socialVm)
                    top.nekoh2o.player.ui.social.PublishPlaylistSheet(vm)

                    // 启动后按设置自动检查更新，有新版本时弹窗
                    top.nekoh2o.player.ui.screens.UpdatePrompt(vm::toast)
                    top.nekoh2o.player.ui.screens.LyricGeneratorHost(vm::toast)

                    festival.time?.let { time ->
                        val showing by vm.midnight.showing.collectAsState()
                        val plan by vm.midnight.plan.collectAsState()
                        MidnightLayer(
                            time = time,
                            style = when {
                                showing && plan?.song == null && (Immersive.videoPage || Immersive.active) -> MidnightStyle.OVER_VIDEO
                                Immersive.active || watching != null -> MidnightStyle.TOAST
                                else -> MidnightStyle.COVER
                            },
                            video = festival.video.takeIf { plan == null },
                            onArrived = { vm.celebrate(it) },
                            onWatch = {
                                vm.uncover()
                                festival.video?.let { watchFromStart(it.bvid) }
                            },
                            onCover = { midnight = it }
                        )
                    }
                }
            }
        }
    }

    // 回到前台时检查云同步（同步层自带 60 秒节流，未登录则忽略）
    override fun onStart() {
        super.onStart()
        AppVisibility.onStart()
        Hotfix.onReturned(this)
        vm.onAppForeground()
        SocialPush.refresh(applicationContext)
    }

    override fun onStop() {
        AppVisibility.onStop()
        vm.onAppBackground()
        // 转屏时也会走到这里，马上又回来
        if (!isChangingConfigurations) {
            SocialPush.refresh(applicationContext)
            TransferService.startIfNeeded(applicationContext)
            // 回到桌面就看得到，听了多久也是新的
            Widgets.refresh()
            Hotfix.onLeft(this)
        }
        super.onStop()
    }

    override fun onDestroy() {
        // 授权框还开着界面就没了：当作没允许，下载那边不用一直等
        storageAnswer?.complete(false)
        // 真正退出才停视频；转屏重建时播放器接着用
        if (isFinishing) top.nekoh2o.player.ui.screens.video.VideoNow.close()
        super.onDestroy()
    }

    // 已在栈顶（singleTop）时，回跳深链通过 onNewIntent 送达
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleAuthDeepLink(intent)
        SocialDeepLinks.handle(intent)
        AppPages.handle(intent)
    }

    // 打开账户中心登录（一般是系统浏览器），登录完成后账户中心 302 回跳 nekoplayer://auth?token=<JWT>
    private fun startSsoLogin() {
        val redirect = Uri.encode("$AUTH_SCHEME://$AUTH_HOST")
        val loginUrl = "$ACCOUNT_CENTER/login?redirect=$redirect&lang=${NekoI18n.activeLanguageTag()}"
        try {
            openAccountPage(this, Uri.parse(loginUrl))
        } catch (e: Exception) {
            Toast.makeText(this, tr("无法打开浏览器"), Toast.LENGTH_SHORT).show()
        }
    }

    /** 4.4 专用包装到了新系统上：说清楚该换哪个，不往下走。 */
    private fun askForNormalPackage() {
        AlertDialog.Builder(this)
            .setMessage(tr("这个安装包是给安卓 4.4 用的，在你的系统上会出错。请换成普通版，直接安装就行，数据都还在。"))
            .setPositiveButton(tr("去下载")) { _, _ ->
                runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("${UpdateChecker.RELEASES_URL}/latest"))) }
            }
            .setNegativeButton(tr("关闭"), null)
            .setOnDismissListener { finish() }
            .show()
    }

    // 解析回跳深链，取出 JWT 交给 ViewModel 完成登录
    private fun handleAuthDeepLink(intent: Intent?) {
        val data = intent?.data ?: return
        if (data.scheme != AUTH_SCHEME || data.host != AUTH_HOST) return
        val token = data.getQueryParameter("token")
        if (!token.isNullOrEmpty()) {
            vm.onSsoTokenReceived(token)
            Toast.makeText(this, tr("登录成功"), Toast.LENGTH_SHORT).show()
        }
    }

    companion object {
        private const val ACCOUNT_CENTER = "https://account.nekoh2o.top"
        private const val AUTH_SCHEME = "nekoplayer"
        private const val AUTH_HOST = "auth"
    }
}
