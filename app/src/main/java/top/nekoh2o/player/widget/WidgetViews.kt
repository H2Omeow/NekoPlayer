package top.nekoh2o.player.widget

import android.app.PendingIntent
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import kotlin.math.max
import top.nekoh2o.player.AppPage
import top.nekoh2o.player.AppPages
import top.nekoh2o.player.R
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.stats.StatDates
import top.nekoh2o.player.data.stats.StatsReport
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.playback.NowPlaying
import top.nekoh2o.player.playback.PlaybackService
import top.nekoh2o.player.ui.screens.stats.statTime

/** 小组件现在有多大（dp），刚放上去时可能还不知道，是 0。 */
internal data class WidgetSize(val width: Int, val height: Int) {
    /** 放得下两行：多显示歌词和进度。 */
    val tall get() = height >= 116

    /** 歌词能放几句。 */
    val lines get() = if (height >= 140) 5 else if (height >= 92 || height == 0) 3 else 1

    fun fits(width: Int) = this.width == 0 || this.width >= width
}

/** 把小组件画出来。桌面是另一个软件，只能用它认得的几种控件，按钮点了也由系统转告。 */
internal object WidgetViews {
    private const val CARD = 0xFF3A3A55.toInt()
    private val LINES = intArrayOf(R.id.line0, R.id.line1, R.id.line2, R.id.line3, R.id.line4)

    fun player(context: Context, size: WidgetSize, now: NowPlaying?, favorite: Boolean, cover: WidgetCover?, lyric: WidgetLyric): RemoteViews {
        val song = now?.song
        val playing = now?.playing == true
        val views = playerLyric(context, size, lyric)
        paint(context, views, song, cover)
        if (cover == null) views.setImageViewResource(R.id.cover, R.drawable.widget_cover) else views.setImageViewBitmap(R.id.cover, cover.picture)
        views.setTextViewText(R.id.title, song?.nm ?: "NekoPlayer")
        views.setTextViewText(R.id.artist, song?.ar ?: tr("还没有放过歌"))
        views.setInt(R.id.play_icon, "setColorFilter", cover?.color ?: CARD)
        views.setImageViewResource(R.id.play_icon, if (playing) R.drawable.ic_pause else R.drawable.ic_play)
        views.setContentDescription(R.id.play, if (playing) tr("暂停") else tr("播放"))
        views.setImageViewResource(R.id.favorite, if (favorite) R.drawable.ic_heart else R.drawable.ic_heart_outline)
        views.setContentDescription(R.id.favorite, if (favorite) tr("取消收藏") else tr("收藏"))
        views.show(R.id.favorite, song != null && (size.tall || size.fits(320)))
        views.show(R.id.previous, song != null && (size.tall || size.fits(285)))
        views.show(R.id.next, song != null)
        views.setOnClickPendingIntent(
            R.id.play, if (playing) WidgetActions.pause(context) else if (song != null) play(context, 0) else home(context, null)
        )
        views.setOnClickPendingIntent(R.id.previous, play(context, -1))
        views.setOnClickPendingIntent(R.id.next, play(context, 1))
        views.setOnClickPendingIntent(R.id.favorite, WidgetActions.favorite(context))
        return views
    }

    /** 只有歌词和进度。单行的没有地方放它们。 */
    fun playerLyric(context: Context, size: WidgetSize, lyric: WidgetLyric): RemoteViews {
        if (!size.tall) return RemoteViews(context.packageName, R.layout.widget_player)
        return RemoteViews(context.packageName, R.layout.widget_player_tall).apply {
            setTextViewText(R.id.lyric, lyric.now)
            setProgressBar(R.id.progress, 1000, lyric.progress, false)
        }
    }

    fun lyrics(context: Context, size: WidgetSize, song: Song?, cover: WidgetCover?, lyric: WidgetLyric): RemoteViews =
        lyricLines(context, size, song, lyric).also { paint(context, it, song, cover) }

    fun lyricLines(context: Context, size: WidgetSize, song: Song?, lyric: WidgetLyric): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_lyrics)
        val title = song?.nm ?: "NekoPlayer"
        // 没有歌词就写歌名和歌手，还没唱到第一句也先写歌名
        val lines = if (lyric.lines.all { it.isEmpty() }) listOf("", "", title, song?.ar.orEmpty(), "")
        else lyric.lines.toMutableList().also { if (it[2].isEmpty()) it[2] = title }
        val around = size.lines / 2
        LINES.forEachIndexed { index, id ->
            views.setTextViewText(id, lines[index])
            // 空的也占着位置，正在唱的那句才不会上下跳
            views.show(id, index in 2 - around..2 + around)
        }
        return views
    }

    fun shortcuts(context: Context) = RemoteViews(context.packageName, R.layout.widget_shortcuts).apply {
        for ((id, text, page) in listOf(
            Triple(R.id.daily, R.id.daily_text to tr("每日推荐"), AppPage.DAILY),
            Triple(R.id.favorites, R.id.favorites_text to tr("我的收藏"), AppPage.FAVORITES),
            Triple(R.id.search, R.id.search_text to tr("搜索"), AppPage.SEARCH),
            Triple(R.id.recognize, R.id.recognize_text to tr("听歌识曲"), AppPage.LISTEN)
        )) {
            setTextViewText(text.first, text.second)
            setOnClickPendingIntent(id, AppPages.pending(context, page))
        }
    }

    fun stats(context: Context, size: WidgetSize, week: StatsReport, today: Int) = RemoteViews(context.packageName, R.layout.widget_stats).apply {
        setOnClickPendingIntent(android.R.id.background, AppPages.pending(context, AppPage.STATS))
        val seconds = (0..6).map { back -> StatDates.plus(today, back - 6).let { day -> week.bars.find { it.date == day }?.seconds ?: 0 } }
        setTextViewText(R.id.label, tr("今天听了"))
        setTextViewText(R.id.time, statTime(seconds.last()))
        setTextViewText(R.id.top, week.topItems.firstOrNull()?.let { tr("最近听得最多：{title}", "title" to it.name) } ?: tr("最近 7 天还没听过歌"))
        val density = context.resources.displayMetrics.density
        setImageViewBitmap(R.id.bars, bars(seconds, ((max(size.width, 110) - 28) * density).toInt(), ((max(size.height, 110) - 92).coerceIn(18, 160) * density).toInt()))
    }

    /** 最近 7 天每天听了多久，今天的那根最亮。 */
    private fun bars(seconds: List<Int>, width: Int, height: Int): Bitmap {
        val picture = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(picture)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val gap = width * 0.03f
        val bar = (width - gap * (seconds.size - 1)) / seconds.size
        val round = bar * 0.16f
        val most = max(1, seconds.max())
        seconds.forEachIndexed { index, value ->
            // 一点没听的那天也留一条短的，看得出是哪天
            val tall = max(height * 0.05f, height * value.toFloat() / most)
            paint.color = if (index == seconds.lastIndex) 0xFFFFFFFF.toInt() else 0x66FFFFFF
            val left = index * (bar + gap)
            canvas.drawRoundRect(RectF(left, height - tall, left + bar, height.toFloat()), round, round, paint)
        }
        return picture
    }

    private fun paint(context: Context, views: RemoteViews, song: Song?, cover: WidgetCover?) {
        views.setInt(R.id.card, "setColorFilter", cover?.color ?: CARD)
        views.setOnClickPendingIntent(android.R.id.background, home(context, song))
    }

    /** 点空白的地方：有歌就打开播放器，没有就去找歌听。 */
    private fun home(context: Context, song: Song?) = AppPages.pending(context, if (song != null) AppPage.PLAYER else AppPage.DAILY)

    private fun RemoteViews.show(id: Int, visible: Boolean) = setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)

    /** 接着放，[step] 是往后几首。 */
    private fun play(context: Context, step: Int): PendingIntent {
        val intent = PlaybackService.playIntent(context, step)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) PendingIntent.getForegroundService(context, 4300 + step, intent, flags)
        else PendingIntent.getService(context, 4300 + step, intent, flags)
    }
}
