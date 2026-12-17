package top.nekoh2o.player.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 卡多久才建议降低音质或画质；刚点开、拖进度时的短暂缓冲不算。 */
private const val SUGGEST_AFTER_MS = 2_000L

internal fun bufferingText(bytesPerSecond: Long): String =
    tr("正在缓冲 {speed}/s", "speed" to formatBytes(bytesPerSecond, 1))

/** 连续卡了一阵子才变成 true，缓冲好就变回来。 */
@Composable
internal fun rememberStalledLong(stalled: Boolean, initially: Boolean = false): Boolean {
    var long by remember { mutableStateOf(initially) }
    LaunchedEffect(stalled) {
        if (!stalled) { long = false; return@LaunchedEffect }
        if (!long) delay(SUGGEST_AFTER_MS)
        long = true
    }
    return stalled && long
}
