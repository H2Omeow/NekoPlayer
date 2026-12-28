package top.nekoh2o.player.ui.screens

import top.nekoh2o.player.i18n.NekoI18n.tr

/** 设置首页的一个入口。 */
internal class SettingsEntry(
    val title: String,
    val subtitle: String,
    val icon: androidx.compose.ui.graphics.vector.ImageVector,
    val destination: SettingsDestination,
    val value: String? = null
)

/** 搜到的一项：[title] 在 [destination] 这一页里。 */
internal data class SettingsHit(val title: String, val destination: SettingsDestination)

internal object SettingsSearch {
    /** 各个子页里有哪些设置。名字要和子页里显示的一字不差，`SettingsSearchTest` 会核对。 */
    fun inside(): Map<SettingsDestination, List<String>> = mapOf(
        SettingsDestination.PERSONALIZATION to listOf(
            tr("语言"), tr("节日主题"), tr("横屏模式"), tr("界面缩放"), tr("界面字体"), tr("壁纸背景"), tr("控件不透明度"), tr("全屏播放器")
        ),
        SettingsDestination.WALLPAPERS to listOf(tr("壁纸库"), tr("播放视频壁纸"), tr("自动更换")),
        SettingsDestination.AUDIO_EFFECTS to listOf(tr("音效引擎"), tr("均衡器"), tr("预设"), tr("重置所有音效参数")),
        SettingsDestination.PLAYBACK to listOf(
            tr("默认播放音质"), tr("启用淡入淡出"), tr("淡入淡出时长"), tr("记录听歌和看视频"), tr("悬浮歌词"), tr("双行显示"), tr("显示翻译")
        ),
        SettingsDestination.SPECTRUM to listOf(tr("环形频谱")),
        SettingsDestination.LYRIC_LOOK to listOf(tr("歌词外观"), tr("描边颜色"), tr("阴影颜色"), tr("背景颜色"), tr("回到默认位置")),
        SettingsDestination.STORAGE to listOf(tr("下载目录"), tr("下载视频时一起下载字幕")),
        SettingsDestination.DOWNLOADS to listOf(tr("下载管理")),
        SettingsDestination.MANAGE to listOf(tr("存储管理")),
        SettingsDestination.ACCOUNT to listOf(tr("网易云音乐 Cookie"), tr("酷狗音乐 Cookie")),
        SettingsDestination.ADVANCED to listOf(tr("后台社区提醒"), tr("申请电池优化豁免")),
        SettingsDestination.BACKUP to listOf(tr("导出诊断信息"), tr("复制最近崩溃日志"), tr("导出应用数据")),
        SettingsDestination.WIDGETS to listOf(tr("桌面小组件"), tr("控制中心开关")),
        SettingsDestination.EXTENSIONS to listOf(tr("生成字幕和歌词")),
        SettingsDestination.ABOUT to listOf(
            tr("检查更新"), tr("自动检查更新"), tr("热更新"), tr("更新源"), tr("项目主页"), tr("历史版本"), tr("问题反馈"), tr("许可证")
        )
    )

    /** 每个词都要出现，先后不限；空的什么都不算。 */
    fun matches(query: String, text: String): Boolean {
        val words = query.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        return words.isNotEmpty() && words.all { text.contains(it, ignoreCase = true) }
    }

    fun find(query: String): List<SettingsHit> = inside().flatMap { (destination, names) ->
        names.filter { matches(query, it) }.map { SettingsHit(it, destination) }
    }
}
