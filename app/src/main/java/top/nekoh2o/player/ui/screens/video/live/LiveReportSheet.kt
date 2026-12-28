package top.nekoh2o.player.ui.screens.video.live

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.screens.video.biliError
import top.nekoh2o.player.ui.theme.NekoSpace

private const val DETAIL_LENGTH = 200

/** 举报直播间：选一个理由，可以补充说明。交不上去时还能去网页上举报。 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun LiveReportSheet(session: LiveSession, onDismiss: () -> Unit, onMessage: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reasons by remember { mutableStateOf<List<String>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var reason by remember { mutableStateOf("") }
    var detail by remember { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    LaunchedEffect(session) {
        attempt { session.reportReasons() }.onSuccess { reasons = it }.onFailure { error = biliError(it) }
    }
    NekoBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = NekoSpace.lg).padding(bottom = NekoSpace.lg)
                .navigationBarsPadding().imePadding(),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
        ) {
            Text(tr("举报直播间"), style = MaterialTheme.typography.titleMedium)
            when {
                reasons != null -> FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    for (item in reasons.orEmpty()) NekoChip(item, item == reason, { reason = item })
                }
                else -> Text(error ?: tr("加载中…"), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            }
            OutlinedTextField(
                detail, { detail = it.take(DETAIL_LENGTH) }, Modifier.fillMaxWidth(),
                placeholder = { Text(tr("补充说明（可以不填）")) }, minLines = 2, maxLines = 5
            )
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(NekoSpace.sm, androidx.compose.ui.Alignment.End)) {
                TextButton(onClick = { onDismiss(); openInBrowser(context, session.room?.link ?: liveLink(session.roomId)) }) { Text(tr("去网页举报")) }
                Button(
                    enabled = reason.isNotEmpty() && !sending,
                    onClick = {
                        sending = true
                        scope.launch {
                            attempt { session.report(reason, detail.trim()) }
                                .onSuccess { onMessage(it.ifEmpty { tr("举报已提交") }); onDismiss() }
                                .onFailure { onMessage(liveActionError(tr("举报"), it)) }
                            sending = false
                        }
                    }
                ) { Text(tr("提交")) }
            }
        }
    }
}
