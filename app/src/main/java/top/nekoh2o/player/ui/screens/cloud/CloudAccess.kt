package top.nekoh2o.player.ui.screens.cloud

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.jsonPrimitive
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.RegisterAccountButton
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

@Composable
internal fun LoginGate(onLogin: (() -> Unit)?, modifier: Modifier = Modifier) {
    Box(modifier, contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(NekoSpace.xl)) {
            Icon(Icons.Outlined.CloudOff, contentDescription = null, modifier = Modifier.size(40.dp))
            Spacer(Modifier.height(NekoSpace.md))
            Text(tr("登录后使用云存储"), style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(NekoSpace.sm))
            Text(
                if (onLogin == null) tr("请先在「我的」页登录 NekoPlayer 账号。")
                else tr("上传文件、生成分享链接，在设备之间取用。"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center
            )
            if (onLogin != null) {
                Spacer(Modifier.height(NekoSpace.lg))
                Button(onClick = onLogin) { Text(tr("登录 NekoPlayer 账号")) }
                RegisterAccountButton()
            }
        }
    }
}

@Composable
internal fun SklandGate(onBind: () -> Unit, modifier: Modifier = Modifier) {
    Box(modifier, contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(NekoSpace.xl)) {
            Icon(Icons.Outlined.Info, contentDescription = null, modifier = Modifier.size(40.dp))
            Spacer(Modifier.height(NekoSpace.md))
            Text(tr("云存储需要绑定森空岛账号"), style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(NekoSpace.sm))
            Text(
                tr("绑定后用于确认账号归属，不会读取你的游戏数据。"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Spacer(Modifier.height(NekoSpace.lg))
            Button(onClick = onBind) { Text(tr("去绑定")) }
        }
    }
}

/** 二维码用不了了，要重新生成。 */
private val QR_STOPPED = setOf("expired", "error", "login_required")

@Composable
internal fun SklandBindDialog(onDismiss: () -> Unit, onBound: () -> Unit) {
    var mode by remember { mutableStateOf("scan") }
    var sid by remember { mutableStateOf<String?>(null) }
    var url by remember { mutableStateOf<String?>(null) }
    var state by remember { mutableStateOf("loading") }
    var message by remember { mutableStateOf("") }

    var phone by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var showWeb by remember { mutableStateOf(false) }
    var countdown by remember { mutableStateOf(0) }
    var hint by remember { mutableStateOf("") }
    var failed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun startScan() {
        state = "loading"
        sid = null
        url = null
        scope.launch {
            attempt { CloudApi.sklandStart() }
                .onSuccess {
                    sid = it["sid"]?.jsonPrimitive?.content
                    url = it["url"]?.jsonPrimitive?.content
                    state = if (sid == null || url == null) "error" else "waiting"
                }
                .onFailure { state = "error"; message = it.message ?: "" }
        }
    }

    LaunchedEffect(mode) { if (mode == "scan" && sid == null) startScan() }

    LaunchedEffect(countdown) {
        if (countdown > 0) {
            delay(1000)
            countdown -= 1
        }
    }

    LaunchedEffect(sid) {
        val key = sid ?: return@LaunchedEffect
        while (true) {
            delay(2000)
            val res = attempt { CloudApi.sklandPoll(key) }.getOrNull() ?: continue
            when (res["state"]?.jsonPrimitive?.content) {
                "waiting" -> state = "waiting"
                "scanned" -> state = "scanned"
                "ok" -> { state = "ok"; onBound(); return@LaunchedEffect }
                "expired" -> { state = "expired"; return@LaunchedEffect }
                "login_required" -> { state = "login_required"; return@LaunchedEffect }
            }
        }
    }

    fun requirePhone(): Boolean {
        if (phone.length != 11) {
            failed = true
            hint = tr("请输入 11 位手机号")
            return false
        }
        return true
    }

    NekoAlertDialog(
        onDismissRequest = onDismiss,
        containerColor = NekoSolid.dialog,
        title = { Text(tr("绑定森空岛")) },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    FilterChipLike(selected = mode == "scan", label = tr("扫码"), modifier = Modifier.weight(1f)) { mode = "scan" }
                    FilterChipLike(selected = mode == "sms", label = tr("验证码"), modifier = Modifier.weight(1f)) { mode = "sms" }
                    FilterChipLike(selected = mode == "password", label = tr("密码"), modifier = Modifier.weight(1f)) { mode = "password" }
                }

                when (mode) {
                    "scan" -> {
                        var bitmap by remember(url) { mutableStateOf<Bitmap?>(null) }
                        LaunchedEffect(url) {
                            bitmap = url?.let {
                                withContext(kotlinx.coroutines.Dispatchers.Default) { qrBitmap(it) }
                            }
                        }
                        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                            val qr = bitmap
                            if (state in QR_STOPPED) {
                                Box(Modifier.size(190.dp), Alignment.Center) {
                                    TextButton(onClick = { startScan() }) { Text(tr("重新生成")) }
                                }
                            } else if (qr != null) {
                                Image(
                                    qr.asImageBitmap(),
                                    contentDescription = tr("二维码"),
                                    modifier = Modifier.size(190.dp),
                                    contentScale = ContentScale.Fit
                                )
                            } else {
                                CircularProgressIndicator(Modifier.size(36.dp))
                            }
                        }
                        Text(
                            when (state) {
                                "scanned" -> tr("已扫码，请在手机上确认")
                                "expired" -> tr("二维码已失效")
                                "login_required" -> tr("请先在账户中心登录")
                                "error" -> message.ifBlank { tr("森空岛暂时不可用") }
                                else -> tr("打开森空岛 App 扫码")
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    else -> {
                        OutlinedTextField(
                            value = phone,
                            onValueChange = { phone = it.filter { ch -> ch.isDigit() }.take(11) },
                            label = { Text(tr("手机号")) },
                            singleLine = true,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone),
                            modifier = Modifier.fillMaxWidth()
                        )
                        if (mode == "sms") {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp)
                            ) {
                                OutlinedTextField(
                                    value = code,
                                    onValueChange = { code = it.filter { ch -> ch.isDigit() }.take(6) },
                                    label = { Text(tr("验证码")) },
                                    singleLine = true,
                                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                    modifier = Modifier.weight(1f)
                                )
                                TextButton(
                                    enabled = !busy && countdown == 0,
                                    onClick = {
                                        if (!requirePhone()) return@TextButton
                                        busy = true
                                        failed = false
                                        scope.launch {
                                            attempt { CloudApi.sklandSmsSend(phone) }
                                                .onSuccess {
                                                    hint = tr("验证码已发送")
                                                    countdown = 60
                                                }
                                                .onFailure {
                                                    failed = true
                                                    hint = it.message ?: tr("发送失败")
                                                }
                                            busy = false
                                        }
                                    }
                                ) { Text(if (countdown > 0) "$countdown s" else tr("发送")) }
                            }
                        } else {
                            OutlinedTextField(
                                value = password,
                                onValueChange = { password = it },
                                label = { Text(tr("密码")) },
                                singleLine = true,
                                visualTransformation = PasswordVisualTransformation(),
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                                modifier = Modifier.fillMaxWidth()
                            )
                        }
                        Text(
                            hint.ifBlank {
                                if (mode == "sms") tr("验证码会发送到该手机号，只用于换取凭证。")
                                else tr("密码只在内存中使用一次，服务器不会保存。")
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = if (failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant
                        )
                        Button(
                            enabled = !busy,
                            onClick = {
                                if (!requirePhone()) return@Button
                                busy = true
                                failed = false
                                scope.launch {
                                    val result = if (mode == "password") {
                                        attempt { CloudApi.sklandPasswordVerify(phone, password) }
                                    } else {
                                        if (code.length < 4) {
                                            failed = true
                                            hint = tr("请输入验证码")
                                            busy = false
                                            return@launch
                                        }
                                        attempt { CloudApi.sklandSmsVerify(phone, code) }
                                    }
                                    result.onSuccess { state = "ok"; onBound() }
                                        .onFailure {
                                            failed = true
                                            hint = it.message ?: tr("绑定失败")
                                        }
                                    busy = false
                                }
                            },
                            modifier = Modifier.fillMaxWidth()
                        ) { Text(tr("绑定")) }
                    }
                }
            }
        },
        confirmButton = {
            Row {
                TextButton(onClick = { showWeb = true }) { Text(tr("网页登录")) }
                TextButton(onClick = onDismiss) { Text(tr("关闭")) }
            }
        }
    )

    if (showWeb) {
        SklandWebLoginDialog(
            onDismiss = { showWeb = false },
            onBound = { showWeb = false; onBound() }
        )
    }
}

@Composable
private fun FilterChipLike(
    selected: Boolean,
    label: String,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    NekoChip(label = label, selected = selected, onClick = onClick, modifier = modifier)
}

private fun qrBitmap(content: String, size: Int = 512): Bitmap {
    val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, size, size)
    val pixels = IntArray(size * size)
    for (y in 0 until size) {
        for (x in 0 until size) {
            pixels[y * size + x] = if (matrix[x, y]) 0xFF000000.toInt() else 0xFFFFFFFF.toInt()
        }
    }
    return Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).apply { setPixels(pixels, 0, size, 0, 0, size, size) }
}
