package top.nekoh2o.player.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.SharedFlow
import top.nekoh2o.player.asr.AsrChoice
import top.nekoh2o.player.asr.AsrModel
import top.nekoh2o.player.asr.GenerateResult
import top.nekoh2o.player.asr.LyricGenerator
import top.nekoh2o.player.asr.asrModelFacts
import top.nekoh2o.player.asr.asrModelSummary
import top.nekoh2o.player.asr.asrModelTitle
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.extension.ExtensionState
import top.nekoh2o.player.extension.Extensions
import top.nekoh2o.player.extension.extensionSize
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.screens.storage.ChooseDialog
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoSpace

/** 「扩展功能」页：几个识别模型各自下载、删除，再选字幕和歌词用哪个。 */
@Composable
internal fun ExtensionsSettings() {
    val context = LocalContext.current
    val models = remember { Extensions.models(context) }
    val choice = remember { Extensions.choice(context) }
    val rows = models.map { (model, extension) -> AsrModelRow(model, extension.size, extension.state.collectAsState().value) }
    val chosen by choice.chosen.collectAsState()
    var asking by remember { mutableStateOf<AsrModel?>(null) }
    var deleting by remember { mutableStateOf<AsrModel?>(null) }
    var choosing by remember { mutableStateOf<Boolean?>(null) }
    val ready = Extensions.ready(rows.associate { it.model to it.state })
    fun use(video: Boolean) = AsrChoice.pick(ready, chosen, video)

    AsrModelsContent(
        rows, use(video = true), use(video = false),
        onStart = { if (Extensions.isMetered(context)) asking = it else Extensions.download(context, it, allowMetered = false) },
        onPause = { models[it]?.pause() },
        onDelete = { deleting = it },
        onChoose = { choosing = it }
    )
    asking?.let { model ->
        // 标准版要跟着一起下
        val size = rows.filter { (it.model == model || it.model == AsrModel.SENSE) && it.state != ExtensionState.Ready }.sumOf { it.size - it.received }
        MeteredDialog(size, { asking = null }) { Extensions.download(context, model, allowMetered = true) }
    }
    deleting?.let { model ->
        val others = model == AsrModel.SENSE && ready.size > 1
        NekoAlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(tr("删除「{name}」？", "name" to asrModelTitle(model))) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    Text(tr("以后要用时得重新下载。已经生成的字幕和歌词会留着。"))
                    if (others) Text(tr("别的模型要靠它确定每句的时间，删掉后它们也用不了。"))
                }
            },
            confirmButton = { TextButton({ deleting = null; models[model]?.delete() }) { Text(tr("删除")) } },
            dismissButton = { TextButton({ deleting = null }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) } }
        )
    }
    choosing?.let { video ->
        ChooseDialog(
            if (video) tr("视频字幕用") else tr("歌词用"), ready.map { it to asrModelTitle(it) }, use(video), { choosing = null }
        ) { choosing = null; choice.choose(it, video) }
    }
}

/** 页面上的一个模型。 */
internal data class AsrModelRow(val model: AsrModel, val size: Long, val state: ExtensionState) {
    val received: Long get() = when (state) {
        is ExtensionState.Downloading -> state.received
        is ExtensionState.Paused -> state.received
        else -> 0
    }
}

@Composable
internal fun AsrModelsContent(
    rows: List<AsrModelRow>, video: AsrModel, lyric: AsrModel,
    onStart: (AsrModel) -> Unit, onPause: (AsrModel) -> Unit, onDelete: (AsrModel) -> Unit, onChoose: (video: Boolean) -> Unit
) {
    val base = rows.first { it.model == AsrModel.SENSE }.state
    val ready = Extensions.ready(rows.associate { it.model to it.state })
    SettingsSection(
        title = tr("生成字幕和歌词"),
        description = tr("视频没有字幕、歌曲没有歌词时，在本机听声音生成，不上传声音。模型不用了可以删掉腾出空间，已经生成的字幕和歌词会留着。")
    ) {
        rows.forEach { row ->
            AsrModelCard(row, needsBase = row.model != AsrModel.SENSE && base != ExtensionState.Ready, { onStart(row.model) }, { onPause(row.model) }, { onDelete(row.model) })
        }
    }
    if (ready.isNotEmpty() && rows.size > 1) SettingsSection(
        title = tr("用哪个模型"),
        description = if (ready.size > 1) null else tr("下载了别的模型以后，可以在这里换。")
    ) {
        for (forVideo in listOf(true, false)) SettingsTile(
            title = if (forVideo) tr("视频字幕用") else tr("歌词用"),
            value = asrModelTitle(if (forVideo) video else lyric),
            onClick = if (ready.size > 1) ({ onChoose(forVideo) }) else null
        )
    }
    Text(
        tr("语音识别使用 SenseVoice（FunAudioLLM / 阿里巴巴通义实验室，FunASR 模型许可协议 1.1）、Fun-ASR-Nano（FunAudioLLM / 阿里巴巴通义实验室，Apache-2.0）、Qwen3-ASR（阿里云，Apache-2.0）、sherpa-onnx（Apache-2.0）、ONNX Runtime（MIT）、Silero VAD（MIT）。"),
        Modifier.padding(horizontal = NekoSpace.xs),
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AsrModelCard(row: AsrModelRow, needsBase: Boolean, onStart: () -> Unit, onPause: () -> Unit, onDelete: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val state = row.state
    Column(Modifier.fillMaxWidth().padding(NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
        Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(asrModelTitle(row.model), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                Text(extensionLabel(state), style = MaterialTheme.typography.labelLarge, color = if (state == ExtensionState.Ready) colors.primary else colors.onSurfaceVariant)
            }
            Text(asrModelSummary(row.model), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        }
        Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            asrModelFacts(row.model).forEach { (label, value) ->
                Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    Text(label, Modifier.width(72.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    Text(value, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
        if (needsBase) Text(tr("需要同时下载标准版，用来确定每句的时间。"), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        val received = row.received
        val busy = state is ExtensionState.Downloading || state is ExtensionState.Paused && received > 0
        if (busy) LinearProgressIndicator({ if (row.size > 0) received.toFloat() / row.size else 0f }, Modifier.fillMaxWidth())
        when {
            state is ExtensionState.Unsupported -> Text(state.reason, style = MaterialTheme.typography.bodyMedium, color = colors.error)
            busy -> Text("${megabytes(received)} / ${megabytes(row.size)}", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            else -> Text(tr("大小约 {size}", "size" to extensionSize(row.size)), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        if (state is ExtensionState.Paused && state.reason.isNotEmpty()) {
            Text(state.reason, style = MaterialTheme.typography.bodySmall, color = colors.error)
        }
        if (state !is ExtensionState.Unsupported) FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            when (state) {
                ExtensionState.Missing -> Button(onStart) { Text(tr("下载")) }
                is ExtensionState.Downloading -> OutlinedButton(onPause, colors = NekoDefaults.outlinedButtonColors()) { Text(tr("暂停")) }
                is ExtensionState.Paused -> Button(onStart) { Text(if (received > 0) tr("继续") else tr("下载")) }
                else -> Unit
            }
            if (state == ExtensionState.Ready || busy) {
                TextButton(onDelete, colors = NekoDefaults.textButtonColors()) { Text(tr("删除")) }
            }
        }
    }
}

internal fun extensionLabel(state: ExtensionState): String = when (state) {
    is ExtensionState.Unsupported -> tr("用不了")
    ExtensionState.Missing -> tr("未下载")
    is ExtensionState.Downloading -> tr("正在下载")
    is ExtensionState.Paused -> if (state.reason.isEmpty()) tr("已暂停") else tr("没下完")
    ExtensionState.Ready -> tr("可以使用")
}

private fun megabytes(bytes: Long) = "${bytes / 1_000_000} MB"

@Composable
private fun MeteredDialog(size: Long, onDismiss: () -> Unit, onConfirm: () -> Unit) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(tr("用流量下载？")) },
    text = { Text(tr("现在没有连 Wi-Fi，下载要用掉约 {size} 流量。", "size" to extensionSize(size))) },
    confirmButton = { TextButton({ onDismiss(); onConfirm() }) { Text(tr("下载")) } },
    dismissButton = { TextButton(onDismiss, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) } }
)

/** 主界面挂一个：没装扩展时问要不要下载，生成完说一声。 */
@Composable
fun LyricGeneratorHost(onMessage: (String) -> Unit, results: SharedFlow<GenerateResult> = LyricGenerator.results) {
    val context = LocalContext.current
    LaunchedEffect(results) { results.collect { onMessage(it.message) } }
    val song by LyricGenerator.asking.collectAsState()
    song?.let {
        val metered = remember(it) { Extensions.isMetered(context) }
        NeedExtensionDialog(BiliMusic.isBili(it), metered, Extensions.asr(context).size) { yes -> LyricGenerator.answer(context, yes) }
    }
}

@Composable
internal fun NeedExtensionDialog(video: Boolean, metered: Boolean, size: Long, onAnswer: (Boolean) -> Unit) = NekoAlertDialog(
    onDismissRequest = { onAnswer(false) },
    title = { Text(tr("需要下载扩展")) },
    text = {
        Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            val about = "size" to extensionSize(size)
            Text(if (video) tr("生成字幕要先下载扩展，约 {size}。下载完会自动开始生成。", about) else tr("生成歌词要先下载扩展，约 {size}。下载完会自动开始生成。", about))
            if (!video) Text(tr("唱歌比说话难认，错字会比较多，可以自己改"))
            if (metered) Text(tr("现在没有连 Wi-Fi，下载会用流量。"), color = MaterialTheme.colorScheme.error)
        }
    },
    confirmButton = { TextButton({ onAnswer(true) }) { Text(tr("下载")) } },
    dismissButton = { TextButton({ onAnswer(false) }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) } }
)
