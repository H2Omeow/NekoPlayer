package top.nekoh2o.player.data.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.floatOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import top.nekoh2o.player.i18n.NekoI18n.tr

enum class LyricAlign { LEFT, CENTER, RIGHT }

/** 悬浮歌词的字体。[APP] 跟着软件用的字体走。 */
enum class LyricFont { APP, SANS, SERIF }

/** 悬浮歌词长什么样。颜色都是不透明的 ARGB；要不要两行、要不要翻译是另外的开关。 */
data class LyricStyle(
    /** 用的是哪套现成配色；自己改过颜色后是空的。 */
    val preset: String = "violet",
    /** 已经唱到的字；[sungEnd] 不为空就从左到右渐变过去。 */
    val sung: Int = 0xFFB388FF.toInt(),
    val sungEnd: Int? = 0xFF82B1FF.toInt(),
    /** 还没唱到的字，第二行也用它。 */
    val idle: Int = 0xFFF1EDF8.toInt(),
    val idleEnd: Int? = null,
    val stroke: Int = BLACK,
    val strokeWidth: Float = 0f,
    val shadowColor: Int = BLACK,
    val shadow: Float = 4f,
    val background: Int = BLACK,
    val backgroundAlpha: Float = 0.4f,
    val radius: Float = 12f,
    val weight: Int = 500,
    val font: LyricFont = LyricFont.APP,
    val align: LyricAlign = LyricAlign.CENTER,
    /** 占屏幕宽度的多少。 */
    val width: Float = 0.92f,
    val size: Float = 20f,
    val opacity: Float = 1f
) {
    /** 换一套配色，字体、字号、对齐、宽度和不透明度不动。 */
    fun withPreset(preset: LyricPreset): LyricStyle = preset.style.copy(
        preset = preset.id, weight = weight, font = font, align = align, width = width, size = size, opacity = opacity
    )

    fun toJson(): String = buildJsonObject {
        put("preset", preset)
        put("sung", sung)
        sungEnd?.let { put("sungEnd", it) }
        put("idle", idle)
        idleEnd?.let { put("idleEnd", it) }
        put("stroke", stroke)
        put("strokeWidth", strokeWidth)
        put("shadowColor", shadowColor)
        put("shadow", shadow)
        put("background", background)
        put("backgroundAlpha", backgroundAlpha)
        put("radius", radius)
        put("weight", weight)
        put("font", font.name)
        put("align", align.name)
        put("width", width)
        put("size", size)
        put("opacity", opacity)
    }.toString()

    companion object {
        private const val BLACK = 0xFF000000.toInt()
        const val MAX_STROKE = 6f
        const val MAX_SHADOW = 16f
        const val MAX_RADIUS = 40f
        const val MIN_WIDTH = 0.4f
        const val MIN_SIZE = 12f
        const val MAX_SIZE = 48f
        const val MIN_OPACITY = 0.2f

        /** 认不出的项用默认值，不会因为一项坏了整套都丢。 */
        fun fromJson(text: String?): LyricStyle {
            val base = LyricStyle()
            val json = text?.let { runCatching { Json.parseToJsonElement(it) as? JsonObject }.getOrNull() } ?: return base
            fun value(key: String) = json[key] as? JsonPrimitive
            fun color(key: String) = value(key)?.longOrNull?.toInt()?.or(BLACK)
            fun number(key: String, fallback: Float, min: Float, max: Float) =
                (value(key)?.floatOrNull?.takeIf { !it.isNaN() } ?: fallback).coerceIn(min, max)
            return LyricStyle(
                preset = value("preset")?.contentOrNull.orEmpty(),
                sung = color("sung") ?: base.sung,
                sungEnd = color("sungEnd"),
                idle = color("idle") ?: base.idle,
                idleEnd = color("idleEnd"),
                stroke = color("stroke") ?: base.stroke,
                strokeWidth = number("strokeWidth", base.strokeWidth, 0f, MAX_STROKE),
                shadowColor = color("shadowColor") ?: base.shadowColor,
                shadow = number("shadow", base.shadow, 0f, MAX_SHADOW),
                background = color("background") ?: base.background,
                backgroundAlpha = number("backgroundAlpha", base.backgroundAlpha, 0f, 1f),
                radius = number("radius", base.radius, 0f, MAX_RADIUS),
                weight = number("weight", base.weight.toFloat(), 300f, 900f).toInt() / 100 * 100,
                font = LyricFont.entries.firstOrNull { it.name == value("font")?.contentOrNull } ?: base.font,
                align = LyricAlign.entries.firstOrNull { it.name == value("align")?.contentOrNull } ?: base.align,
                width = number("width", base.width, MIN_WIDTH, 1f),
                size = number("size", base.size, MIN_SIZE, MAX_SIZE),
                opacity = number("opacity", base.opacity, MIN_OPACITY, 1f)
            )
        }
    }
}

/** 一套现成的配色。桌面端的 overlay_style.dart 里是同样几套，改一边要一起改。 */
class LyricPreset(val id: String, private val rawName: String, val style: LyricStyle) {
    val name: String get() = tr(rawName)

    companion object {
        private fun argb(value: Long) = value.toInt()

        val ALL = listOf(
            LyricPreset("violet", "紫蓝", LyricStyle()),
            LyricPreset(
                "neko", "樱粉", LyricStyle(
                    sung = argb(0xFFFF8C96), sungEnd = null, idle = argb(0xFFCAC2DC), shadow = 0f,
                    background = argb(0xFF111116), backgroundAlpha = 1f
                )
            ),
            LyricPreset(
                "clear", "白字描边", LyricStyle(
                    sung = argb(0xFFFFFFFF), sungEnd = null, idle = argb(0xFFC9CED6), strokeWidth = 3f, shadow = 3f,
                    backgroundAlpha = 0f
                )
            ),
            LyricPreset(
                "neon", "霓虹", LyricStyle(
                    sung = argb(0xFF39E8FF), sungEnd = argb(0xFFFF5FD2), idle = argb(0xFFE8E4FF),
                    stroke = argb(0xFF1B1238), strokeWidth = 2f, shadowColor = argb(0xFF7A5CFF), shadow = 10f,
                    background = argb(0xFF120A2A), backgroundAlpha = 0.55f, radius = 20f
                )
            ),
            LyricPreset(
                "gold", "鎏金", LyricStyle(
                    sung = argb(0xFFFFE08A), sungEnd = argb(0xFFF0A63C), idle = argb(0xFFF6EBD4),
                    stroke = argb(0xFF3A2208), strokeWidth = 1.5f, shadow = 5f,
                    background = argb(0xFF1D140A), backgroundAlpha = 0.6f, radius = 16f
                )
            ),
            LyricPreset(
                "mint", "薄荷", LyricStyle(
                    sung = argb(0xFF5EF0C0), sungEnd = argb(0xFF4CC3FF), idle = argb(0xFFE3F5F0),
                    background = argb(0xFF08201D), backgroundAlpha = 0.55f, radius = 24f
                )
            ),
            LyricPreset(
                "paper", "浅色", LyricStyle(
                    sung = argb(0xFFD93A5B), sungEnd = null, idle = argb(0xFF4A4550), shadow = 0f,
                    background = argb(0xFFFFFFFF), backgroundAlpha = 0.88f, radius = 16f
                )
            )
        )
    }
}
