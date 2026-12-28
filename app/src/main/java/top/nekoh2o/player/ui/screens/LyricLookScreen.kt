package top.nekoh2o.player.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import top.nekoh2o.player.data.model.AppSettings
import top.nekoh2o.player.data.model.LyricAlign
import top.nekoh2o.player.data.model.LyricFont
import top.nekoh2o.player.data.model.LyricPreset
import top.nekoh2o.player.data.model.LyricStyle
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.playback.LyricOverlayView
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.ColorTile
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.components.SettingsControlTile
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsSliderTile
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.theme.CustomFont
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace
import java.util.Locale

/** 悬浮歌词的外观：上面一直看得到效果，下面随便调，开着悬浮歌词时也马上跟着变。 */
@Composable
fun LyricLookScreen(settings: AppSettings, onChange: (LyricStyle) -> Unit, onResetPosition: () -> Unit, onBack: () -> Unit) {
    val style = settings.floatingLyricStyle
    // 自己动过颜色和形状就不再算某一套配色了
    fun look(next: LyricStyle) = onChange(next.copy(preset = ""))
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(tr("悬浮歌词外观"), onBack)
        LyricLookPreview(settings, Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm))
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(PageContentPadding),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.xl)
        ) {
            SettingsSection(title = tr("现成配色")) {
                LazyRow(
                    contentPadding = PaddingValues(NekoSpace.lg),
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
                ) {
                    items(LyricPreset.ALL, key = { it.id }) { preset ->
                        PresetCard(preset, preset.id == style.preset) { onChange(style.withPreset(preset)) }
                    }
                }
            }
            SettingsSection(title = tr("颜色")) {
                ColorTile(
                    tr("唱到的字"), style.sung, { look(style.copy(sung = it)) },
                    end = style.sungEnd, onEnd = { look(style.copy(sungEnd = it)) }
                )
                ColorTile(
                    tr("没唱到的字"), style.idle, { look(style.copy(idle = it)) }, subtitle = tr("第二行也用这个颜色"),
                    end = style.idleEnd, onEnd = { look(style.copy(idleEnd = it)) }
                )
                Amount(tr("描边粗细"), style.strokeWidth, LyricStyle.MAX_STROKE, 11) { look(style.copy(strokeWidth = it)) }
                if (style.strokeWidth > 0f) ColorTile(tr("描边颜色"), style.stroke, { look(style.copy(stroke = it)) })
                Amount(tr("阴影"), style.shadow, LyricStyle.MAX_SHADOW, 15) { look(style.copy(shadow = it)) }
                if (style.shadow > 0f) ColorTile(tr("阴影颜色"), style.shadowColor, { look(style.copy(shadowColor = it)) })
            }
            SettingsSection(title = tr("背景")) {
                ColorTile(tr("背景颜色"), style.background, { look(style.copy(background = it)) })
                SettingsSliderTile(
                    tr("背景浓度"), style.backgroundAlpha, { look(style.copy(backgroundAlpha = it)) },
                    if (style.backgroundAlpha <= 0f) tr("没有") else percentLabel(style.backgroundAlpha), steps = 19
                )
                SettingsSliderTile(
                    tr("圆角"), style.radius, { look(style.copy(radius = it)) }, short(style.radius),
                    valueRange = 0f..LyricStyle.MAX_RADIUS, steps = 19
                )
            }
            SettingsSection(title = tr("文字")) {
                SettingsSliderTile(
                    tr("字号"), style.size, { onChange(style.copy(size = it)) }, short(style.size),
                    valueRange = LyricStyle.MIN_SIZE..LyricStyle.MAX_SIZE, steps = 35
                )
                SettingsSliderTile(
                    tr("字体粗细"), style.weight / 100f, { onChange(style.copy(weight = Math.round(it) * 100)) }, "${style.weight}",
                    valueRange = 3f..9f, steps = 5, subtitle = tr("能分多细要看字体和系统版本")
                )
                SettingsControlTile(tr("字体")) {
                    ChipRow(LyricFont.entries, style.font, ::fontLabel, { onChange(style.copy(font = it)) }, contentPadding = PaddingValues(0.dp))
                }
                SettingsControlTile(tr("对齐")) {
                    ChipRow(LyricAlign.entries, style.align, ::alignLabel, { onChange(style.copy(align = it)) }, contentPadding = PaddingValues(0.dp))
                }
            }
            SettingsSection(title = tr("窗口")) {
                SettingsSliderTile(
                    tr("最大宽度"), style.width, { onChange(style.copy(width = it)) }, percentLabel(style.width),
                    valueRange = LyricStyle.MIN_WIDTH..1f, subtitle = tr("更长的歌词会换行")
                )
                SettingsSliderTile(
                    tr("整体不透明度"), style.opacity, { onChange(style.copy(opacity = it)) }, percentLabel(style.opacity),
                    valueRange = LyricStyle.MIN_OPACITY..1f
                )
                SettingsTile(tr("回到默认位置"), subtitle = tr("歌词窗口找不到了，点这里放回来"), onClick = onResetPosition)
                SettingsTile(tr("恢复默认外观"), onClick = { onChange(LyricStyle()) })
            }
        }
    }
}

private fun percentLabel(value: Float) = "${Math.round(value * 100)}%"

private fun short(value: Float) = if (value == Math.round(value).toFloat()) "${Math.round(value)}" else String.format(Locale.US, "%.1f", value)

@Composable
private fun Amount(title: String, value: Float, max: Float, steps: Int, onChange: (Float) -> Unit) =
    SettingsSliderTile(title, value, onChange, if (value <= 0f) tr("没有") else short(value), valueRange = 0f..max, steps = steps)

private fun fontLabel(font: LyricFont) = when (font) {
    LyricFont.APP -> tr("跟随软件")
    LyricFont.SANS -> tr("黑体")
    LyricFont.SERIF -> tr("宋体")
}

private fun alignLabel(align: LyricAlign) = when (align) {
    LyricAlign.LEFT -> tr("靠左")
    LyricAlign.CENTER -> tr("居中")
    LyricAlign.RIGHT -> tr("靠右")
}

/** 和悬浮窗用同一个 View，垫一张半明半暗的底，深色浅色背景上都看得出效果。 */
@Composable
private fun LyricLookPreview(settings: AppSettings, modifier: Modifier) {
    val style = settings.floatingLyricStyle
    val typeface = remember(settings.customFontPath) { CustomFont.loadTypeface(settings.customFontPath) }
    val second = if (settings.floatingLyricShowTranslation) tr("这里是翻译或者下一句") else tr("这里是下一句")
    val line = tr("这一句") + tr("正好唱到这里")
    BoxWithConstraints(
        modifier.fillMaxWidth().height(150.dp).clip(RoundedCornerShape(NekoRadius.card)).background(
            Brush.linearGradient(listOf(Color(0xFFE9EEF6), Color(0xFF9DB4D6), Color(0xFF39456B), Color(0xFF14172A)))
        ),
        contentAlignment = when (style.align) {
            LyricAlign.LEFT -> Alignment.CenterStart
            LyricAlign.CENTER -> Alignment.Center
            LyricAlign.RIGHT -> Alignment.CenterEnd
        }
    ) {
        val limit = with(LocalDensity.current) { (maxWidth * style.width).roundToPx() }
        AndroidView(
            factory = { LyricOverlayView(it) },
            update = {
                it.setLook(style, typeface, limit)
                it.setLine(line, if (settings.floatingLyricDoubleRow) second else "", 0.55f)
            },
            modifier = Modifier.alpha(style.opacity)
        )
    }
}

@Composable
private fun PresetCard(preset: LyricPreset, chosen: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(12.dp)
    Column(
        Modifier.width(120.dp).clip(shape)
            .border(if (chosen) 2.dp else 1.dp, if (chosen) colors.primary else colors.outlineVariant, shape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { selected = chosen }
            .padding(NekoSpace.sm),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)
    ) {
        Box(
            Modifier.fillMaxWidth().height(60.dp).clip(RoundedCornerShape(6.dp))
                .background(Brush.horizontalGradient(listOf(Color(0xFF8FA6CC), Color(0xFF4A5680)))),
            contentAlignment = Alignment.Center
        ) {
            val limit = with(LocalDensity.current) { 104.dp.roundToPx() }
            val text = tr("唱到") + tr("这里")
            AndroidView(factory = { LyricOverlayView(it) }, update = {
                it.setLook(preset.style.copy(size = 15f, weight = 700), null, limit)
                it.setLine(text, "", 0.5f)
            })
        }
        Text(preset.name, style = MaterialTheme.typography.labelMedium, maxLines = 1)
    }
}
