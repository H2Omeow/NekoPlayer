package top.nekoh2o.player.ui.screens.video

import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.AdvancedDanmaku
import top.nekoh2o.player.data.bilibili.AdvancedPermission
import top.nekoh2o.player.data.bilibili.DANMAKU_MAX_LENGTH
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.DanmakuStyle
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoLocalStore
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 一个视频页的发弹幕：输入到一半的内容、发送和高级弹幕编辑都在这里。 */
@Stable
internal class DanmakuSender(
    private val context: Context,
    private val scope: CoroutineScope,
    private val repo: VideoRepository,
    private val session: VideoSession
) {
    var composing by mutableStateOf(false)
    var draft by mutableStateOf("")
    var sending by mutableStateOf(false)
        private set
    var editor by mutableStateOf<AdvancedEditorState?>(null)
        private set
    val store = VideoLocalStore.get(context)

    fun send(aid: Long, style: DanmakuStyle) {
        val text = draft.trim()
        if (text.isNotEmpty()) post(aid, text, style, style.mode) { draft = ""; composing = false }
    }

    fun sendAdvanced(aid: Long) {
        val state = editor ?: return
        post(aid, state.content, DanmakuStyle(color = state.color, size = state.size), AdvancedDanmaku.MODE) { editor = null }
    }

    private fun post(aid: Long, content: String, style: DanmakuStyle, mode: Int, onSent: () -> Unit) {
        if (sending) return
        sending = true
        val at = session.core.currentPosition()
        scope.launch {
            attempt { repo.sendDanmaku(session.cid, aid, content, at, style, mode) }
                .onSuccess { id ->
                    session.danmaku = session.danmaku + DanmakuItem(
                        id = id.takeIf { it != 0L } ?: System.currentTimeMillis(), progressMs = at, mode = mode,
                        fontSize = style.size, color = style.color, content = content, weight = 10, colorful = style.gradient
                    )
                    onSent()
                    toast(tr("弹幕已发送"))
                }
                // 没发出去就把内容留在输入框里，不用重打
                .onFailure { toast(it.message?.ifBlank { null } ?: tr("发送失败")) }
            sending = false
        }
    }

    /** 编辑时停在这一帧，发出去也是这个时间点。 */
    fun openEditor() {
        session.core.pause()
        editor = AdvancedEditorState(draft.trim())
        composing = false
    }

    fun closeEditor() { editor = null }

    private fun toast(message: String) = Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
}

@Composable
internal fun rememberDanmakuSender(repo: VideoRepository, session: VideoSession): DanmakuSender {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    return remember(session) { DanmakuSender(context, scope, repo, session) }
}

/** 输入栏和编辑页。[filled] 时播放器占满屏幕，只有输入栏能用。 */
@Composable
internal fun DanmakuSendHost(sender: DanmakuSender, repo: VideoRepository, session: VideoSession, aid: Long, vip: Boolean, filled: Boolean, onExitFullscreen: () -> Unit) {
    if (sender.composing) {
        val style by sender.store.danmakuStyle.collectAsState()
        // 换过账号、大会员过期后，记住的渐变色就不能用了
        val usable = if (vip) style else style.copy(gradient = false)
        DanmakuSendPanel(
            text = sender.draft,
            onTextChange = { sender.draft = it.take(DANMAKU_MAX_LENGTH) },
            style = usable,
            onStyle = sender.store::saveDanmakuStyle,
            vip = vip,
            sending = sender.sending,
            onSend = { sender.send(aid, usable) },
            onAdvanced = { onExitFullscreen(); sender.openEditor() },
            onDismiss = { sender.composing = false }
        )
    }
    val editor = sender.editor ?: return
    if (filled) return
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var permission by remember(session.cid) { mutableStateOf<AdvancedPermission?>(null) }
    var problem by remember(session.cid) { mutableStateOf<String?>(null) }
    var attempts by remember { mutableIntStateOf(0) }
    var requesting by remember { mutableStateOf(false) }
    LaunchedEffect(session.cid, attempts) {
        problem = null
        attempt { repo.advancedPermission(session.cid) }
            .onSuccess { permission = it }
            .onFailure { problem = tr("没查到能不能发高级弹幕：{reason}", "reason" to (it.message?.ifBlank { null } ?: tr("网络不通"))) }
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val player = expandedPlayerSize(maxWidth, maxHeight)
        val beside = player.width < maxWidth
        AdvancedDanmakuEditor(
            editor, permission, problem, { attempts++ },
            onRequest = {
                requesting = true
                scope.launch {
                    attempt { repo.requestAdvancedPermission(session.cid) }
                        .onSuccess { Toast.makeText(context, tr("已经申请，等 UP 主同意"), Toast.LENGTH_SHORT).show(); attempts++ }
                        .onFailure { Toast.makeText(context, tr("申请没成功：{reason}", "reason" to it.message.orEmpty()), Toast.LENGTH_LONG).show() }
                    requesting = false
                }
            },
            requesting = requesting,
            sending = sender.sending,
            onSend = { sender.sendAdvanced(aid) },
            onClose = sender::closeEditor,
            modifier = Modifier
                .align(if (beside) Alignment.TopEnd else Alignment.BottomCenter)
                .then(if (beside) Modifier.width(maxWidth - player.width).fillMaxHeight() else Modifier.fillMaxWidth().height(maxHeight - player.height))
                .pointerInput(Unit) {}
        )
    }
}
