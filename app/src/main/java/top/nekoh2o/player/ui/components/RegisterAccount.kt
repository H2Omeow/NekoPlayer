package top.nekoh2o.player.ui.components

import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.account.openAccountPage
import top.nekoh2o.player.ui.theme.NekoSpace

/** 「注册账号」按钮：领一个几分钟内有效的注册码，再带着它打开账户中心的注册页。 */
@Composable
fun RegisterAccountButton(modifier: Modifier = Modifier) {
    var open by remember { mutableStateOf(false) }
    TextButton(onClick = { open = true }, modifier = modifier) { Text(tr("注册账号")) }
    if (open) RegisterAccountDialog(onDismiss = { open = false })
}

@Composable
fun RegisterAccountDialog(
    onDismiss: () -> Unit,
    loadCode: suspend () -> CloudApi.RegisterCode = { CloudApi.registerCode() },
) {
    val context = LocalContext.current
    var attempt by remember { mutableIntStateOf(0) }
    var code by remember { mutableStateOf<CloudApi.RegisterCode?>(null) }
    var remaining by remember { mutableIntStateOf(0) }
    var error by remember { mutableStateOf<String?>(null) }
    var opened by remember { mutableStateOf(false) }

    LaunchedEffect(attempt) {
        code = null
        error = null
        opened = false
        try {
            val loaded = loadCode()
            code = loaded
            // 按时钟算剩余时间，切到浏览器再回来也是准的
            val end = android.os.SystemClock.elapsedRealtime() + loaded.expiresIn * 1000L
            while (true) {
                remaining = ((end - android.os.SystemClock.elapsedRealtime()) / 1000).toInt().coerceAtLeast(0)
                if (remaining == 0) break
                delay(1000)
            }
        } catch (failure: CancellationException) {
            throw failure
        } catch (failure: CloudApi.CloudException) {
            error = if (failure.code == 429) tr("获取太频繁，请稍后再试。") else tr("没能获取注册码，请稍后再试。")
        } catch (_: Exception) {
            error = tr("没能获取注册码，请检查网络后重试。")
        }
    }

    val current = code
    val expired = current != null && remaining == 0
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("注册 NekoPlayer 账号")) },
        text = {
            Column(
                Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
            ) {
                when {
                    error != null -> Text(error.orEmpty(), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
                    current == null -> CircularProgressIndicator()
                    else -> {
                        SelectionContainer {
                            Text(current.code, style = MaterialTheme.typography.headlineMedium, fontFamily = FontFamily.Monospace)
                        }
                        Text(
                            if (expired) tr("注册码已过期，请重新获取。")
                            else tr("{time} 后失效，只能用一次", "time" to "%d:%02d".format(remaining / 60, remaining % 60)),
                            style = MaterialTheme.typography.bodySmall,
                            color = if (expired) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Text(
                            if (opened) tr("请在打开的网页里完成注册，注册好会自动回到这里登录。用 QQ 等第三方账号注册时，把上面的注册码填进去。")
                            else tr("注册码会自动填进注册页，不用手动输入。"),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = TextAlign.Center
                        )
                    }
                }
            }
        },
        confirmButton = {
            if (error != null || expired) {
                Button(onClick = { attempt++ }) { Text(tr("重新获取")) }
            } else {
                Button(
                    enabled = current != null,
                    onClick = {
                        try {
                            openAccountPage(context, registerUri(current!!.code))
                            opened = true
                        } catch (_: Exception) {
                            error = tr("无法打开浏览器")
                        }
                    }
                ) { Text(tr("打开注册页")) }
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("关闭")) } }
    )
}

private fun registerUri(code: String): Uri =
    Uri.parse("https://account.nekoh2o.top/register").buildUpon()
        .appendQueryParameter("redirect", "nekoplayer://auth")
        .appendQueryParameter("code", code)
        .appendQueryParameter("lang", NekoI18n.activeLanguageTag())
        .build()
