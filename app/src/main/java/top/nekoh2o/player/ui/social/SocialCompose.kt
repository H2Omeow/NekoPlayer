package top.nekoh2o.player.ui.social

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.data.social.SocialVisibility
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoSpace

/** 发动态的弹窗。关掉不会丢，下次打开还在。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PostSheet(social: SocialViewModel, state: SocialUiState, current: Song?) {
    val draft = state.post?.takeIf { state.composing } ?: return
    NekoBottomSheet(
        onDismissRequest = social.community::closePost,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) { PostContent(social, state.postPictures, draft, current) }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun PostContent(social: SocialViewModel, pictures: List<PickedImage>, draft: PostDraft, current: Song?) {
    val community = social.community
    val enabled = !draft.sending
    val pick = rememberPicturePicker(community.postPictures::add)
    Column(
        Modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState())
            .padding(horizontal = NekoSpace.xl).padding(bottom = NekoSpace.xl),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
    ) {
        Text(tr("发动态"), style = MaterialTheme.typography.titleLarge)
        OutlinedTextField(
            value = draft.text,
            onValueChange = { community.writePost(it.take(SocialCommunity.POST_LENGTH)) },
            modifier = Modifier.fillMaxWidth(),
            enabled = enabled,
            placeholder = { Text(tr("写点什么…")) },
            minLines = 4,
            maxLines = 10,
            // 快写满时才提醒
            supportingText = if (draft.text.length < SocialCommunity.POST_LENGTH - 100) null else {
                { Text("${draft.text.length} / ${SocialCommunity.POST_LENGTH}") }
            },
            colors = NekoDefaults.textFieldColors()
        )
        PictureStrip(pictures, community.postPictures, enabled = enabled)
        draft.song?.let { song ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                SongLine(SocialSong.from(song), Modifier.weight(1f))
                IconButton(onClick = { community.attachSong(null) }, enabled = enabled) {
                    Icon(Icons.Filled.Close, contentDescription = tr("不带这首歌"))
                }
            }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            if (pictures.size < PictureTray.MAX) {
                OutlinedButton(onClick = pick, enabled = enabled, colors = NekoDefaults.outlinedButtonColors()) {
                    Icon(Icons.Outlined.Image, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(NekoSpace.xs))
                    Text(tr("加图片"))
                }
            }
            // 本机的歌别人放不了，不给这个按钮
            if (draft.song == null && current != null && !current.isLocal) {
                OutlinedButton(
                    onClick = { community.attachSong(current) }, enabled = enabled, colors = NekoDefaults.outlinedButtonColors()
                ) {
                    Icon(Icons.Filled.MusicNote, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(NekoSpace.xs))
                    Text(tr("带上正在播放的歌"))
                }
            }
        }
        ChoiceRow(
            tr("谁能看到"), null,
            listOf(
                SocialVisibility.EVERYONE to tr("所有人"),
                SocialVisibility.FOLLOWERS to tr("关注我的人"),
                SocialVisibility.MUTUAL to tr("互相关注")
            ),
            draft.audience, enabled, community::setAudience
        )
        draft.error?.let {
            Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
        }
        Button(
            onClick = community::submitPost,
            modifier = Modifier.fillMaxWidth(),
            enabled = enabled && (draft.text.isNotBlank() || draft.song != null || pictures.isNotEmpty())
        ) {
            if (draft.sending) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
            else Text(tr("发布"))
        }
    }
}

private fun reportReasons() = listOf(
    "spam" to tr("广告或刷屏"),
    "abuse" to tr("骂人或骚扰"),
    "porn" to tr("色情"),
    "illegal" to tr("违法"),
    "copyright" to tr("侵权"),
    "other" to tr("其他")
)

/** 选原因再举报。没交上去时说明原因，内容还在。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SocialReportDialog(social: SocialViewModel, report: ReportState) {
    var reason by rememberSaveable(report.target) { mutableStateOf("") }
    var note by rememberSaveable(report.target) { mutableStateOf("") }
    NekoAlertDialog(
        onDismissRequest = social.community::closeReport,
        title = { Text(tr("举报")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(tr("有什么问题？"))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    reportReasons().forEach { (id, label) ->
                        NekoChip(label, reason == id, { reason = id }, container = MaterialTheme.colorScheme.surfaceContainerHighest)
                    }
                }
                OutlinedTextField(
                    note, { note = it.take(300) }, Modifier.fillMaxWidth(), maxLines = 4,
                    placeholder = { Text(tr("补充说明（可选）")) }, colors = NekoDefaults.textFieldColors()
                )
                report.error?.let {
                    Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { social.community.submitReport(reason, note) }, enabled = reason.isNotEmpty() && !report.busy) {
                Text(tr("举报"))
            }
        },
        dismissButton = {
            TextButton(onClick = social.community::closeReport, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
        }
    )
}
