package top.nekoh2o.player.data.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.floatOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

enum class SpectrumStyle { BARS, WAVE, DOTS }

enum class SpectrumTheme { COVER, ROSE, CYBER, GOLD, AURORA, CUSTOM }

/** 播放页封面周围那圈频谱的设置。桌面端的 spectrum_settings.dart 是同样的项目和默认值。 */
data class SpectrumSettings(
    val enabled: Boolean = true,
    val style: SpectrumStyle = SpectrumStyle.BARS,
    val theme: SpectrumTheme = SpectrumTheme.COVER,
    /** 「自定义」用的两个颜色，低音到高音。 */
    val color: Int = 0xFFF0546E.toInt(),
    val colorEnd: Int = 0xFF4CA3FF.toInt(),
    val height: Float = 1f,
    val smooth: Float = 0.5f,
    /** 半圈多少条，另外半圈是对称的。 */
    val bars: Int = 72,
    val rotate: Boolean = true,
    /** 鼓点来时整圈一起跳一下。 */
    val beat: Boolean = true,
    val peaks: Boolean = false,
    val glow: Boolean = true
) {
    fun toJson(): String = buildJsonObject {
        put("enabled", enabled)
        put("style", style.name)
        put("theme", theme.name)
        put("color", color)
        put("colorEnd", colorEnd)
        put("height", height)
        put("smooth", smooth)
        put("bars", bars)
        put("rotate", rotate)
        put("beat", beat)
        put("peaks", peaks)
        put("glow", glow)
    }.toString()

    companion object {
        const val MIN_HEIGHT = 0.4f
        const val MAX_HEIGHT = 1.8f
        const val MIN_BARS = 32
        const val MAX_BARS = 120

        /** 认不出的项用默认值。 */
        fun fromJson(text: String?): SpectrumSettings {
            val base = SpectrumSettings()
            val json = text?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() } ?: return base
            fun value(key: String) = json[key] as? JsonPrimitive
            fun flag(key: String, fallback: Boolean) = value(key)?.booleanOrNull ?: fallback
            fun color(key: String, fallback: Int) = value(key)?.longOrNull?.toInt()?.or(0xFF000000.toInt()) ?: fallback
            fun number(key: String, fallback: Float, min: Float, max: Float) =
                (value(key)?.floatOrNull?.takeIf { !it.isNaN() } ?: fallback).coerceIn(min, max)
            return SpectrumSettings(
                enabled = flag("enabled", base.enabled),
                style = SpectrumStyle.entries.firstOrNull { it.name == value("style")?.contentOrNull } ?: base.style,
                theme = SpectrumTheme.entries.firstOrNull { it.name == value("theme")?.contentOrNull } ?: base.theme,
                color = color("color", base.color),
                colorEnd = color("colorEnd", base.colorEnd),
                height = number("height", base.height, MIN_HEIGHT, MAX_HEIGHT),
                smooth = number("smooth", base.smooth, 0f, 1f),
                bars = number("bars", base.bars.toFloat(), MIN_BARS.toFloat(), MAX_BARS.toFloat()).toInt(),
                rotate = flag("rotate", base.rotate),
                beat = flag("beat", base.beat),
                peaks = flag("peaks", base.peaks),
                glow = flag("glow", base.glow)
            )
        }
    }
}

/** 从低音到高音的两个颜色。[cover] 是封面里取出来的，还没取到就先用玫瑰色。 */
fun spectrumColors(settings: SpectrumSettings, cover: Pair<Int, Int>?): Pair<Int, Int> = when (settings.theme) {
    SpectrumTheme.COVER -> cover ?: spectrumColors(settings.copy(theme = SpectrumTheme.ROSE), null)
    SpectrumTheme.ROSE -> 0xFFF7547E.toInt() to 0xFF45A8F5.toInt()
    SpectrumTheme.CYBER -> 0xFFA64DFF.toInt() to 0xFFFF4DB8.toInt()
    SpectrumTheme.GOLD -> 0xFFF0A63C.toInt() to 0xFFFFE9A8.toInt()
    SpectrumTheme.AURORA -> 0xFF2BE38E.toInt() to 0xFF2FA9FF.toInt()
    SpectrumTheme.CUSTOM -> settings.color to settings.colorEnd
}

/**
 * 从封面的像素（ARGB）里挑两个颜色：最抢眼的一个，和跟它差得远的另一个；黑白封面用浅灰。
 * 桌面端的 coverColors 是同一套算法。
 */
fun coverColors(pixels: IntArray): Pair<Int, Int> {
    val buckets = 24
    val weight = DoubleArray(buckets)
    val hues = DoubleArray(buckets)
    val vivid = DoubleArray(buckets)
    for (pixel in pixels) {
        val r = (pixel shr 16 and 0xFF) / 255.0
        val g = (pixel shr 8 and 0xFF) / 255.0
        val b = (pixel and 0xFF) / 255.0
        val high = max(r, max(g, b))
        val span = high - min(r, min(g, b))
        if (span < 0.12 || high < 0.15) continue
        val sixth = when (high) {
            r -> (g - b) / span
            g -> (b - r) / span + 2
            else -> (r - g) / span + 4
        }
        val hue = (sixth * 60 + 360) % 360
        val saturation = span / high
        // 又鲜艳又亮的才抢眼
        val score = saturation * saturation * high
        val bucket = (hue / (360 / buckets)).toInt() % buckets
        weight[bucket] += score
        hues[bucket] += hue * score
        vivid[bucket] += saturation * score
    }
    // 太暗太淡的颜色画在封面周围看不见，提一提
    fun saturation(bucket: Int) = (vivid[bucket] / weight[bucket]).coerceIn(0.45, 0.8)
    fun hue(bucket: Int) = hues[bucket] / weight[bucket]
    var first = 0
    for (bucket in 1 until buckets) if (weight[bucket] > weight[first]) first = bucket
    if (weight[first] <= 0 || weight[first] * 200 < pixels.size) return 0xFFE8E6EE.toInt() to 0xFFA9A6B8.toInt()
    var second = -1
    for (bucket in 0 until buckets) {
        val gap = abs(bucket - first)
        if (min(gap, buckets - gap) < 3 || weight[bucket] < weight[first] * 0.12) continue
        if (second < 0 || weight[bucket] > weight[second]) second = bucket
    }
    val main = bright(hue(first), saturation(first))
    // 只有一种颜色的封面：另一头用挨着的颜色
    return main to if (second >= 0) bright(hue(second), saturation(second)) else bright((hue(first) + 45) % 360, saturation(first))
}

/** 最亮的这种颜色。 */
private fun bright(hue: Double, saturation: Double): Int {
    fun part(shift: Int): Int {
        val k = (shift + hue / 60) % 6
        return Math.round((1 - saturation * max(0.0, min(min(k, 4 - k), 1.0))) * 255).toInt()
    }
    return 0xFF000000.toInt() or (part(5) shl 16) or (part(3) shl 8) or part(1)
}
