package top.nekoh2o.player.ui.screens

import top.nekoh2o.player.ui.components.NekoAlertDialog

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import top.nekoh2o.player.ui.PlayerViewModel

@Composable
fun QrLoginDialog(vm: PlayerViewModel, onDismiss: () -> Unit) {
    var qrBase64 by remember { mutableStateOf<String?>(null) }
    var message by remember { mutableStateOf(tr("正在获取二维码...")) }
    /** 没取到或者已经过期，要重新取一张。 */
    var stale by remember { mutableStateOf(false) }
    var round by remember { mutableIntStateOf(0) }

    LaunchedEffect(round) {
        stale = false
        qrBase64 = null
        message = tr("正在获取二维码...")
        val key = vm.qrKeyOnce()
        val img = key?.let { vm.qrCreateOnce(it) }
        if (key == null || img == null) {
            message = tr("获取二维码失败")
            stale = true
            return@LaunchedEffect
        }
        qrBase64 = img
        message = tr("请使用网易云音乐 App 扫码")
        while (true) {
            delay(2000)
            when (vm.qrCheckOnce(key)) {
                803 -> {
                    message = tr("登录成功")
                    delay(800)
                    onDismiss()
                    return@LaunchedEffect
                }
                802 -> message = tr("已扫码，请在手机确认")
                800 -> {
                    message = tr("二维码已失效")
                    stale = true
                    return@LaunchedEffect
                }
            }
        }
    }

    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("网易云扫码登录")) },
        text = {
            Column(
                Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                val bmp = remember(qrBase64) { qrBase64?.let { decodeBase64Image(it) } }
                if (stale) {
                    Box(Modifier.size(200.dp), Alignment.Center) {
                        TextButton(onClick = { round++ }) { Text(tr("重新获取")) }
                    }
                } else if (bmp != null) {
                    // 二维码需要白底才能被扫描
                    Surface(color = androidx.compose.ui.graphics.Color.White, shape = MaterialTheme.shapes.medium) {
                        androidx.compose.foundation.Image(
                            bitmap = bmp.asImageBitmap(),
                            contentDescription = tr("二维码"),
                            modifier = Modifier.padding(12.dp).size(200.dp)
                        )
                    }
                } else {
                    Box(Modifier.size(200.dp), Alignment.Center) { CircularProgressIndicator() }
                }
                Spacer(Modifier.height(12.dp))
                Text(message, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(tr("关闭")) } }
    )
}

// data URI 里的 base64 图片解码
private fun decodeBase64Image(dataUri: String): android.graphics.Bitmap? {
    return runCatching {
        val base64 = dataUri.substringAfter(",", dataUri)
        val bytes = android.util.Base64.decode(base64, android.util.Base64.DEFAULT)
        android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
    }.getOrNull()
}
