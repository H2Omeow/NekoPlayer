package top.nekoh2o.player.playback

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.os.Build
import android.os.IBinder
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.model.AppSettings
import top.nekoh2o.player.data.model.LyricAlign
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.ui.theme.CustomFont

/**
 * 悬浮窗歌词服务：开一个能拖动的悬浮窗，内容由 [LyricOverlayView] 画。
 * 外观在设置里改了马上生效，拖到哪里会记住。
 *
 * 权限：SYSTEM_ALERT_WINDOW；UI 层在开启前已向用户说明原因。
 */
class FloatingLyricService : Service() {

    private lateinit var windowManager: WindowManager
    private lateinit var store: SettingsStore
    private lateinit var view: LyricOverlayView
    private lateinit var params: WindowManager.LayoutParams
    private var added = false

    private var settings = AppSettings()
    private var font: Pair<String, Typeface?> = "" to null

    private val scope = CoroutineScope(
        SupervisorJob() + Dispatchers.Main + CoroutineExceptionHandler { _, error ->
            Log.e("FloatingLyricService", "更新悬浮歌词失败", error)
        }
    )

    // 拖动状态
    private var initialX = 0
    private var initialY = 0
    private var touchX = 0f
    private var touchY = 0f

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        store = SettingsStore(this)
        settings = store.load()
        addOverlay()
        startCollecting()
        FloatingLyricState.setEnabled(true)
    }

    private fun addOverlay() {
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else
            @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
        params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT
        )
        val place = store.floatingLyricPosition ?: DEFAULT_POSITION
        params.x = place.first
        params.y = place.second
        view = LyricOverlayView(this)
        view.setOnTouchListener { _, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    initialX = params.x
                    initialY = params.y
                    touchX = event.rawX
                    touchY = event.rawY
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val moved = (event.rawX - touchX).toInt()
                    // 靠右时 x 是离右边多远，方向反过来
                    params.x = initialX + if (settings.floatingLyricStyle.align == LyricAlign.RIGHT) -moved else moved
                    params.y = initialY + (event.rawY - touchY).toInt()
                    update()
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    keepInside()
                    update()
                    store.floatingLyricPosition = params.x to params.y
                    true
                }
                else -> false
            }
        }
        applyLook()
        showFrame(FloatingLyricState.frame.value)
        keepInside()
        added = runCatching { windowManager.addView(view, params) }.isSuccess
    }

    private fun update() {
        if (added) runCatching { windowManager.updateViewLayout(view, params) }
    }

    /** 屏幕转过来、或者上次停在边上，都要留在看得到、抓得住的地方。 */
    private fun keepInside() {
        val metrics = resources.displayMetrics
        val reach = if (settings.floatingLyricStyle.align == LyricAlign.CENTER) metrics.widthPixels / 2 else metrics.widthPixels * 3 / 4
        params.x = params.x.coerceIn(if (settings.floatingLyricStyle.align == LyricAlign.CENTER) -reach else 0, reach)
        params.y = params.y.coerceIn(0, (metrics.heightPixels - (48 * metrics.density).toInt()).coerceAtLeast(0))
    }

    private fun applyLook() {
        val style = settings.floatingLyricStyle
        if (font.first != settings.customFontPath) {
            font = settings.customFontPath to CustomFont.loadTypeface(settings.customFontPath)
        }
        // 靠哪边对齐就从哪边量，句子有长有短时那一边不会跟着动
        params.gravity = Gravity.TOP or when (style.align) {
            LyricAlign.LEFT -> Gravity.LEFT
            LyricAlign.CENTER -> Gravity.CENTER_HORIZONTAL
            LyricAlign.RIGHT -> Gravity.RIGHT
        }
        params.alpha = style.opacity
        view.setLook(style, font.second, (resources.displayMetrics.widthPixels * style.width).toInt())
    }

    private fun showFrame(frame: FloatingLyricFrame) {
        // 第二行优先放翻译，没有翻译就用下一句
        val second = frame.translation.takeIf { settings.floatingLyricShowTranslation && it.isNotBlank() } ?: frame.next
        view.setLine(frame.line.ifBlank { "♪" }, if (settings.floatingLyricDoubleRow) second else "", frame.progress)
    }

    private fun startCollecting() {
        scope.launch { FloatingLyricState.frame.collect(::showFrame) }
        scope.launch {
            store.changes().collect { next ->
                // 换了对齐的一边，原来的横向位置就没有意义了
                if (next.floatingLyricStyle.align != settings.floatingLyricStyle.align) params.x = 0
                settings = next
                applyLook()
                showFrame(FloatingLyricState.frame.value)
                update()
            }
        }
        scope.launch {
            FloatingLyricState.resetPosition.collect {
                params.x = DEFAULT_POSITION.first
                params.y = DEFAULT_POSITION.second
                update()
            }
        }
        scope.launch { feedWithoutUi() }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        applyLook()
        keepInside()
        update()
    }

    /** 软件被划掉后音乐还在放，这时没有界面送歌词过来，按正在放的歌自己取。 */
    private suspend fun feedWithoutUi() {
        val follower = LyricFollower(this, scope)
        while (true) {
            delay(100)
            val now = PlaybackService.current()?.takeIf { it.playing } ?: continue
            val lines = follower.linesOf(now.song)
            if (FloatingLyricState.feeder == null) FloatingLyricState.show(lines, now.positionMs)
        }
    }

    // 进程被系统杀掉后不单独拉起来：没有歌在放，只剩一个空的悬浮窗
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_NOT_STICKY

    /** 软件被划掉时没有在放歌，悬浮窗也一起收走。 */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (PlaybackService.current()?.playing != true) stopSelf()
    }

    override fun onDestroy() {
        scope.cancel()
        if (added) runCatching { windowManager.removeView(view) }
        FloatingLyricState.setEnabled(false)
        super.onDestroy()
    }

    companion object {
        private val DEFAULT_POSITION = 0 to 200

        /** 开关悬浮歌词，设置里也记下来。能不能盖在别的软件上，调用的地方先看过。 */
        fun switch(context: Context, on: Boolean) {
            val store = SettingsStore(context)
            store.save(store.load().copy(floatingLyricEnabled = on))
            FloatingLyricState.switched.tryEmit(on)
            val service = Intent(context, FloatingLyricService::class.java)
            if (on) context.startService(service) else context.stopService(service)
        }
    }
}
