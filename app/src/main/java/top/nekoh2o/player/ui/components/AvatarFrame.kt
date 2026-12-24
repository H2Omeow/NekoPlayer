package top.nekoh2o.player.ui.components

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage

/** 认识的头像框和它的叫法；图在安装包的 frames 目录里。 */
private fun frameNames() = mapOf("newyear2027" to tr("2027 元旦"))

/** 不认识的框（以后的新版本才有）返回 null，不画也不给选。 */
fun avatarFrameName(frame: String): String? = frameNames()[frame]

/** 图里头像的位置占中间这么多。 */
private const val AVATAR_PART = 0.72f

/**
 * 盖在头像上的框，放在和头像一样大、居中对齐的 Box 里。比头像大一圈，不占布局位置；头像太小就不画。
 */
@Composable
fun AvatarFrame(frame: String?, avatarSize: Dp) {
    if (frame.isNullOrEmpty() || avatarSize < 28.dp || avatarFrameName(frame) == null) return
    AsyncImage(
        model = "file:///android_asset/frames/$frame.webp",
        contentDescription = null,
        modifier = Modifier.requiredSize(avatarSize / AVATAR_PART)
    )
}
