package top.nekoh2o.player.ui.screens

import android.content.Context
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.asr.GenerateJob
import top.nekoh2o.player.asr.LyricGenerator
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.screens.video.SubtitleGenerate
import top.nekoh2o.player.ui.theme.NekoSpace

/** 没有歌词时的「生成歌词」，正在生成时换成进度。 */
@Composable
internal fun GenerateLyric(song: Song, controls: LyricControls) {
    val jobs by LyricGenerator.jobs.collectAsState()
    val job = LyricGenerator.jobOf(jobs, song)
    if (job != null) GenerateProgress(job, controls.onCancelGenerate, Modifier.widthIn(max = 320.dp).padding(top = NekoSpace.md))
    else if (LyricGenerator.offered(song)) {
        TextButton(controls.onGenerate, colors = ButtonDefaults.textButtonColors(contentColor = Color.White)) { Text(tr("生成歌词（实验）")) }
        Text(
            tr("唱歌比说话难认，错字会比较多，可以自己改"), Modifier.widthIn(max = 320.dp), color = Color.White.copy(alpha = 0.6f),
            style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center
        )
    }
}

@Composable
internal fun GenerateProgress(job: GenerateJob, onCancel: () -> Unit, modifier: Modifier = Modifier) = Column(modifier) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(generateLabel(job), Modifier.weight(1f), color = Color.White.copy(alpha = 0.7f), style = MaterialTheme.typography.bodySmall)
        TextButton(onCancel, colors = ButtonDefaults.textButtonColors(contentColor = Color.White)) { Text(tr("取消")) }
    }
    job.progress?.let {
        LinearProgressIndicator({ it }, Modifier.fillMaxWidth(), color = Color.White, trackColor = Color.White.copy(alpha = 0.2f))
    }
}

internal fun generateLabel(job: GenerateJob): String = when {
    job.progress != null -> tr("正在生成 {percent}%", "percent" to (job.progress * 100).toInt())
    job.waitingExtension -> tr("扩展下载完就开始生成")
    else -> tr("排队中，前面的做完就开始")
}

/** 视频字幕菜单里的那一项。 */
internal fun subtitleGenerate(context: Context, song: Song, jobs: List<GenerateJob>): SubtitleGenerate? {
    val job = LyricGenerator.jobOf(jobs, song)
    return when {
        job != null -> SubtitleGenerate(tr("{state}（点一下取消）", "state" to generateLabel(job))) { LyricGenerator.cancel(song) }
        LyricGenerator.offered(song) -> SubtitleGenerate(tr("生成字幕")) { LyricGenerator.request(context, song) }
        else -> null
    }
}
