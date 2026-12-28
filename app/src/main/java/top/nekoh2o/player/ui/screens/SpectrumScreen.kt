package top.nekoh2o.player.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.model.SpectrumSettings
import top.nekoh2o.player.data.model.SpectrumStyle
import top.nekoh2o.player.data.model.SpectrumTheme
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.ColorTile
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.components.SettingsControlTile
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsSliderTile
import top.nekoh2o.player.ui.components.SettingsSwitchTile
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.components.SpectrumRing
import top.nekoh2o.player.ui.components.spectrumBlocked
import top.nekoh2o.player.ui.theme.NekoSpace

/** 环形频谱的设置，上面一直看得到效果。 */
@Composable
fun SpectrumScreen(
    settings: SpectrumSettings, coverUrl: String?, playing: Boolean, onChange: (SpectrumSettings) -> Unit, onBack: () -> Unit
) {
    val blocked = spectrumBlocked()
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(tr("环形频谱"), onBack)
        Box(Modifier.fillMaxWidth().padding(vertical = NekoSpace.sm), contentAlignment = Alignment.Center) {
            if (settings.enabled && !blocked) SpectrumRing(settings, playing, coverUrl, Modifier.size(210.dp), demo = true) {
                Artwork(coverUrl, it, size = null, shape = CircleShape, thumbnail = 600)
            } else Box(Modifier.size(210.dp), contentAlignment = Alignment.Center) {
                Artwork(coverUrl, size = 150.dp, shape = CircleShape, thumbnail = 600)
            }
        }
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(PageContentPadding),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.xl)
        ) {
            SettingsSection(
                description = if (blocked) tr("系统开了省电，或者关掉了动画，频谱现在不会显示。") else tr("在播放页的封面周围，跟着音乐跳动。")
            ) {
                SettingsSwitchTile(tr("显示环形频谱"), settings.enabled, { onChange(settings.copy(enabled = it)) })
            }
            if (settings.enabled) SpectrumDetails(settings, onChange)
        }
    }
}

@Composable
private fun SpectrumDetails(settings: SpectrumSettings, onChange: (SpectrumSettings) -> Unit) {
    val flush = PaddingValues(0.dp)
    SettingsSection(title = tr("样子")) {
        SettingsControlTile(tr("样式")) {
            ChipRow(SpectrumStyle.entries, settings.style, ::styleName, { onChange(settings.copy(style = it)) }, contentPadding = flush)
        }
        SettingsControlTile(tr("颜色")) {
            ChipRow(SpectrumTheme.entries, settings.theme, ::themeName, { onChange(settings.copy(theme = it)) }, contentPadding = flush)
        }
        if (settings.theme == SpectrumTheme.CUSTOM) {
            ColorTile(tr("低音的颜色"), settings.color, { onChange(settings.copy(color = it)) })
            ColorTile(tr("高音的颜色"), settings.colorEnd, { onChange(settings.copy(colorEnd = it)) })
        }
        SettingsSliderTile(
            tr("条数"), settings.bars.toFloat(), { onChange(settings.copy(bars = Math.round(it))) }, "${settings.bars * 2}",
            valueRange = SpectrumSettings.MIN_BARS.toFloat()..SpectrumSettings.MAX_BARS.toFloat(), steps = 21
        )
        SettingsSwitchTile(tr("柔光"), settings.glow, { onChange(settings.copy(glow = it)) })
        SettingsSwitchTile(
            tr("最高点"), settings.peaks, { onChange(settings.copy(peaks = it)) }, subtitle = tr("在刚才跳到的最高处停一下再落下")
        )
    }
    SettingsSection(title = tr("动作")) {
        SettingsSliderTile(
            tr("幅度"), settings.height, { onChange(settings.copy(height = it)) }, "${Math.round(settings.height * 100)}%",
            valueRange = SpectrumSettings.MIN_HEIGHT..SpectrumSettings.MAX_HEIGHT
        )
        SettingsSliderTile(
            tr("柔和程度"), settings.smooth, { onChange(settings.copy(smooth = it)) }, "${Math.round(settings.smooth * 100)}%",
            subtitle = tr("越小越灵敏，越大落得越慢")
        )
        SettingsSwitchTile(tr("鼓点"), settings.beat, { onChange(settings.copy(beat = it)) }, subtitle = tr("鼓点来时整圈一起跳一下"))
        SettingsSwitchTile(tr("慢慢旋转"), settings.rotate, { onChange(settings.copy(rotate = it)) })
    }
    SettingsSection {
        SettingsTile(tr("恢复默认"), onClick = { onChange(SpectrumSettings()) })
    }
}

private fun styleName(style: SpectrumStyle) = when (style) {
    SpectrumStyle.BARS -> tr("条形")
    SpectrumStyle.WAVE -> tr("波浪")
    SpectrumStyle.DOTS -> tr("圆点")
}

private fun themeName(theme: SpectrumTheme) = when (theme) {
    SpectrumTheme.COVER -> tr("跟随封面")
    SpectrumTheme.ROSE -> tr("玫瑰")
    SpectrumTheme.CYBER -> tr("赛博")
    SpectrumTheme.GOLD -> tr("鎏金")
    SpectrumTheme.AURORA -> tr("极光")
    SpectrumTheme.CUSTOM -> tr("自定义")
}
