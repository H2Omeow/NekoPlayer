package top.nekoh2o.player.ui.screens.video

import android.content.Context
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.COMMENT_MAX_LENGTH
import top.nekoh2o.player.data.bilibili.COMMENT_MAX_PICTURES
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.UploadedPicture
import top.nekoh2o.player.data.bilibili.isAnimated
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

/** 正在写的评论：文字、图片和发送进度。 */
@Stable
internal class CommentDraft(
    private val scope: CoroutineScope,
    private val read: suspend (Uri) -> ByteArray,
    private val upload: suspend (ByteArray) -> UploadedPicture,
    private val send: suspend (text: String, root: CommentItem?, target: CommentItem?, pictures: List<UploadedPicture>) -> CommentItem?,
    private val say: (String) -> Unit,
    private val explain: (Throwable) -> String
) {
    var open by mutableStateOf(false)
        private set
    /** [root] 为空时是新的主评论。 */
    var root by mutableStateOf<CommentItem?>(null)
        private set
    var target by mutableStateOf<CommentItem?>(null)
        private set
    var text by mutableStateOf("")
    var pictures by mutableStateOf<List<PickedPicture>>(emptyList())
        private set

    /** 正在传第几张；0 是没在传。 */
    var uploading by mutableIntStateOf(0)
        private set
    var sending by mutableStateOf(false)
        private set
    var picking by mutableStateOf(false)
    private var job: Job? = null
    /** 传好的不用再传一遍：后面哪张失败了，重试时接着来。 */
    private val uploaded = HashMap<Uri, UploadedPicture>()

    fun start(root: CommentItem?, target: CommentItem?) {
        // 换了回复对象，上次没发出去的内容不该带过去
        if (target?.rpid != this.target?.rpid) clear()
        this.root = root
        this.target = target
        open = true
    }

    fun close() { if (!sending) open = false }

    private fun clear() {
        text = ""
        pictures = emptyList()
        uploaded.clear()
    }

    /** 加图片：读一遍，用不了的当场说明；动图只有大会员能发。 */
    fun add(uris: List<Uri>, vip: Boolean) {
        picking = false
        if (uris.isEmpty()) return
        val room = COMMENT_MAX_PICTURES - pictures.size
        if (uris.size > room) say(tr("一条评论最多 {count} 张图片", "count" to COMMENT_MAX_PICTURES))
        scope.launch {
            for (uri in uris.take(room)) {
                attempt { isAnimated(read(uri)) }
                    .onSuccess { animated ->
                        if (animated && !vip) say(tr("动图只有 B 站大会员能发，这张没有加进来"))
                        else if (pictures.none { it.uri == uri }) pictures = pictures + PickedPicture(uri, animated)
                    }
                    .onFailure { say(it.message.orEmpty()) }
            }
        }
    }

    fun remove(picture: PickedPicture) {
        if (sending) return
        pictures = pictures - picture
        uploaded.remove(picture.uri)
    }

    fun submit() {
        val message = text.trim()
        val chosen = pictures
        if (sending || (message.isEmpty() && chosen.isEmpty())) return
        sending = true
        job = scope.launch {
            attempt {
                val ready = chosen.mapIndexed { i, picture ->
                    uploading = i + 1
                    uploaded[picture.uri] ?: upload(read(picture.uri)).also { uploaded[picture.uri] = it }
                }
                uploading = 0
                val sent = send(message, root, target, ready)
                // 有的地方不收图片：文字发出去了，图没了，要说清楚
                if (ready.isNotEmpty() && sent != null && sent.pictures.isEmpty()) say(tr("评论已发送，但 B 站没有收下图片"))
                else say(tr("评论已发送"))
            }.onSuccess { clear(); open = false }.onFailure { say(explain(it)) }
            uploading = 0
            sending = false
        }
    }

    /** 传图片时可以取消；已经在提交评论就来不及了。 */
    fun cancel() {
        if (uploading == 0) return
        job?.cancel()
        uploading = 0
        sending = false
    }
}

@Composable
internal fun rememberCommentDraft(key: Any, create: (Context, CoroutineScope) -> CommentDraft): CommentDraft {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    return remember(key) { create(context, scope) }
}

/** 贴着键盘的评论输入栏。点别处、按返回会关掉，写到一半的内容会留着。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CommentComposer(draft: CommentDraft, vip: Boolean) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    BackHandler { if (draft.uploading > 0) draft.cancel() else draft.close() }
    val imeVisible = WindowInsets.isImeVisible
    var imeShown by remember { mutableStateOf(false) }
    // 收起键盘就是不写了；选图片时键盘也会收起，加了图以后要留着看
    LaunchedEffect(imeVisible) {
        if (imeVisible) imeShown = true
        else if (imeShown && !draft.picking && draft.pictures.isEmpty() && !draft.sending) draft.close()
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { draft.add(it, vip) }

    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { draft.close() } })
        Surface(color = NekoSolid.sheet, modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().imePadding()) {
            Column(
                Modifier.pointerInput(Unit) { detectTapGestures { } }.padding(horizontal = NekoSpace.md, vertical = NekoSpace.sm)
            ) {
                if (draft.pictures.isNotEmpty()) {
                    PickedStrip(draft.pictures, enabled = !draft.sending, onRemove = draft::remove)
                    Spacer(Modifier.height(NekoSpace.sm))
                }
                Row(verticalAlignment = Alignment.Bottom) {
                    IconButton(
                        enabled = !draft.sending && draft.pictures.size < COMMENT_MAX_PICTURES,
                        onClick = {
                            draft.picking = true
                            runCatching { picker.launch(arrayOf("image/*")) }.onFailure {
                                draft.picking = false
                                Toast.makeText(context, tr("这台设备上没有能选图片的软件"), Toast.LENGTH_SHORT).show()
                            }
                        }
                    ) { Icon(Icons.Outlined.Image, tr("加图片")) }
                    Box(
                        Modifier.weight(1f).heightIn(min = 40.dp).clip(RoundedCornerShape(20.dp))
                            .background(colors.surfaceContainerHighest).padding(horizontal = 14.dp, vertical = 10.dp),
                        contentAlignment = Alignment.CenterStart
                    ) {
                        if (draft.text.isEmpty()) Text(
                            draft.target?.let { tr("回复 {name}", "name" to it.uname) } ?: tr("发一条友善的评论"),
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                            maxLines = 1, overflow = TextOverflow.Ellipsis
                        )
                        BasicTextField(
                            value = draft.text, onValueChange = { draft.text = it.take(COMMENT_MAX_LENGTH) }, enabled = !draft.sending,
                            textStyle = MaterialTheme.typography.bodySmall.copy(color = colors.onSurface),
                            maxLines = 5, cursorBrush = SolidColor(colors.primary),
                            modifier = Modifier.fillMaxWidth().focusRequester(focus)
                        )
                    }
                    if (draft.uploading > 0) TextButton(onClick = draft::cancel) { Text(tr("取消")) }
                    else TextButton(
                        onClick = draft::submit, enabled = !draft.sending && (draft.text.isNotBlank() || draft.pictures.isNotEmpty())
                    ) { Text(if (draft.sending) tr("发送中…") else tr("发送")) }
                }
                if (draft.uploading > 0) {
                    LinearProgressIndicator(
                        progress = { (draft.uploading - 1f) / draft.pictures.size.coerceAtLeast(1) },
                        modifier = Modifier.fillMaxWidth().padding(vertical = NekoSpace.xs)
                    )
                    Text(
                        tr("正在上传图片 {index}/{count}", "index" to draft.uploading, "count" to draft.pictures.size),
                        style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant
                    )
                }
            }
        }
    }
}

/** 选好的图片，点右上角的叉去掉。 */
@Composable
internal fun PickedStrip(pictures: List<PickedPicture>, enabled: Boolean, onRemove: (PickedPicture) -> Unit) {
    val shape = RoundedCornerShape(8.dp)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        for (picture in pictures) Box(Modifier.size(72.dp)) {
            AsyncImage(
                picture.uri, null, contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHighest)
            )
            if (picture.animated) DurationBadge(tr("动图"), Modifier.align(Alignment.BottomStart).padding(3.dp))
            // 圆点看着小，能按的地方大一圈
            if (enabled) Box(
                Modifier.align(Alignment.TopEnd).size(36.dp).clickable(role = Role.Button, onClickLabel = tr("去掉这张图片")) { onRemove(picture) }
                    .padding(4.dp),
                contentAlignment = Alignment.TopEnd
            ) {
                Icon(
                    Icons.Filled.Close, tr("去掉这张图片"), tint = Color.White,
                    modifier = Modifier.size(20.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.65f)).padding(3.dp)
                )
            }
        }
    }
}
