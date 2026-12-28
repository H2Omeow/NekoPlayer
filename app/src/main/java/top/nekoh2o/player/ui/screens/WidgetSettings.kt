package top.nekoh2o.player.ui.screens

import android.app.StatusBarManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.graphics.drawable.Icon
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Bedtime
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.Subtitles
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import top.nekoh2o.player.R
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.widget.LyricsTile
import top.nekoh2o.player.widget.LyricsWidget
import top.nekoh2o.player.widget.NekoTile
import top.nekoh2o.player.widget.NekoWidget
import top.nekoh2o.player.widget.PlayTile
import top.nekoh2o.player.widget.PlayerWidget
import top.nekoh2o.player.widget.RecognizeTile
import top.nekoh2o.player.widget.ShortcutsWidget
import top.nekoh2o.player.widget.SleepTile
import top.nekoh2o.player.widget.StatsWidget

/** 桌面小组件和控制中心里的开关：系统让直接放的，点一下就放上去，不让的说明怎么放。 */
@Composable
internal fun WidgetSettings(onMessage: (String) -> Unit) {
    val context = LocalContext.current
    val canPin = remember {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && AppWidgetManager.getInstance(context)?.isRequestPinAppWidgetSupported == true
    }
    WidgetList(
        onPin = if (canPin) { kind -> pin(context, kind) } else null
    )
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) TileList(
        onAdd = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            { kind, label, icon -> addTile(context, kind, label, icon, onMessage) }
        } else null
    )
}

/** [onPin] 是 null 就是桌面不让直接放，要自己从桌面上加。 */
@Composable
internal fun WidgetList(onPin: ((Class<out NekoWidget>) -> Unit)?) = SettingsSection(
    title = tr("桌面小组件"),
    description = if (onPin != null) tr("放到桌面后，长按可以拉大或缩小。") else tr("长按桌面空白处，在小组件里找到 NekoPlayer，拖到桌面上。")
) {
    @Composable
    fun row(icon: ImageVector, name: Int, text: Int, kind: Class<out NekoWidget>) = SettingsTile(
        title = stringResource(name), icon = icon, subtitle = stringResource(text), trailing = onPin?.let { pin -> { AddButton { pin(kind) } } }
    )
    row(Icons.Outlined.PlayCircle, R.string.widget_player, R.string.widget_player_description, PlayerWidget::class.java)
    row(Icons.Outlined.Subtitles, R.string.widget_lyrics, R.string.widget_lyrics_description, LyricsWidget::class.java)
    row(Icons.Outlined.Apps, R.string.widget_shortcuts, R.string.widget_shortcuts_description, ShortcutsWidget::class.java)
    row(Icons.Outlined.BarChart, R.string.widget_stats, R.string.widget_stats_description, StatsWidget::class.java)
}

/** [onAdd] 是 null 就是系统不让直接加（安卓 13 起才行）。 */
@RequiresApi(Build.VERSION_CODES.N)
@Composable
internal fun TileList(onAdd: ((Class<out NekoTile>, String, Int) -> Unit)?) = SettingsSection(
    title = tr("控制中心开关"),
    description = if (onAdd != null) null else tr("下拉通知栏，点编辑（铅笔），把下面的开关拖进去。")
) {
    @Composable
    fun row(icon: ImageVector, name: Int, picture: Int, text: String, kind: Class<out NekoTile>) {
        val label = stringResource(name)
        SettingsTile(title = label, icon = icon, subtitle = text, trailing = onAdd?.let { add -> { AddButton { add(kind, label, picture) } } })
    }
    row(Icons.Outlined.PlayCircle, R.string.tile_play, R.drawable.ic_play, tr("软件没开着，也能接着上次的放"), PlayTile::class.java)
    row(Icons.Outlined.Subtitles, R.string.tile_lyrics, R.drawable.ic_lyrics, tr("开关盖在别的软件上的歌词"), LyricsTile::class.java)
    row(Icons.Outlined.Bedtime, R.string.tile_sleep, R.drawable.ic_sleep, tr("选几分钟后停止播放"), SleepTile::class.java)
    row(Icons.Outlined.GraphicEq, R.string.widget_recognize, R.drawable.ic_recognize, tr("打开软件，马上开始听"), RecognizeTile::class.java)
}

@Composable
private fun AddButton(onClick: () -> Unit) = TextButton(onClick = onClick) { Text(tr("添加")) }

@RequiresApi(Build.VERSION_CODES.O)
private fun pin(context: Context, kind: Class<out NekoWidget>) {
    AppWidgetManager.getInstance(context)?.requestPinAppWidget(ComponentName(context, kind), null, null)
}

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private fun addTile(context: Context, kind: Class<out NekoTile>, label: String, icon: Int, onMessage: (String) -> Unit) {
    context.getSystemService(StatusBarManager::class.java)?.requestAddTileService(
        ComponentName(context, kind), label, Icon.createWithResource(context, icon), context.mainExecutor
    ) { result -> if (result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED) onMessage(tr("已经在控制中心里了")) }
}
