package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import top.nekoh2o.player.i18n.NekoI18n.tr
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** 单张图片的大小上限。 */
const val PICTURE_MAX_BYTES = 10 * 1024 * 1024

/** 一条评论最多几张图。 */
const val COMMENT_MAX_PICTURES = 9

/** 图片格式，按文件开头的内容认，不看扩展名。 */
enum class PictureKind(val mime: String, val extension: String) {
    JPEG("image/jpeg", "jpg"), PNG("image/png", "png"), GIF("image/gif", "gif"), WEBP("image/webp", "webp")
}

fun pictureKind(bytes: ByteArray): PictureKind? {
    fun starts(vararg head: Int, at: Int = 0) = bytes.size >= at + head.size && head.indices.all { bytes[at + it].toInt() and 0xFF == head[it] }
    return when {
        starts(0xFF, 0xD8, 0xFF) -> PictureKind.JPEG
        starts(0x89, 0x50, 0x4E, 0x47) -> PictureKind.PNG
        starts(0x47, 0x49, 0x46, 0x38) -> PictureKind.GIF
        starts(0x52, 0x49, 0x46, 0x46) && starts(0x57, 0x45, 0x42, 0x50, at = 8) -> PictureKind.WEBP
        else -> null
    }
}

/** 会不会动：GIF 数到第二帧，WebP 看文件头的标记。 */
fun isAnimated(bytes: ByteArray): Boolean = when (pictureKind(bytes)) {
    PictureKind.GIF -> gifHasFrames(bytes)
    // VP8X 块的第 2 位是「有动画」
    PictureKind.WEBP -> bytes.size > 20 && bytes.copyOfRange(12, 16).toString(Charsets.US_ASCII) == "VP8X" && bytes[20].toInt() and 0x02 != 0
    else -> false
}

private fun gifHasFrames(b: ByteArray): Boolean {
    if (b.size < 13) return false
    fun table(flags: Int) = if (flags and 0x80 != 0) 3 * (1 shl ((flags and 7) + 1)) else 0
    var at = 13 + table(b[10].toInt())
    var frames = 0
    fun skipBlocks() {
        while (at < b.size) {
            val size = b[at++].toInt() and 0xFF
            if (size == 0) return
            at += size
        }
    }
    while (at < b.size) when (b[at++].toInt() and 0xFF) {
        0x21 -> { at++; skipBlocks() }
        0x2C -> {
            if (++frames > 1) return true
            if (at + 9 > b.size) return false
            at += 9 + table(b[at + 8].toInt()) + 1
            skipBlocks()
        }
        else -> return false
    }
    return false
}

/** 传到 B 站图床以后的图片。 */
data class UploadedPicture(val url: String, val width: Int, val height: Int, val sizeKb: Double)

/** 上传一张图片；协程取消时请求也跟着断开。[purpose] 是用途：评论用 new_dyn，私信用 im。 */
suspend fun BiliClient.uploadPicture(bytes: ByteArray, purpose: String = "new_dyn"): UploadedPicture {
    val kind = pictureKind(bytes)
    if (kind == null || kind == PictureKind.WEBP) throw BiliHttpException(-1, tr("只能发 JPG、PNG、GIF 图片"))
    if (bytes.size > PICTURE_MAX_BYTES) throw BiliHttpException(-1, tr("图片太大了，一张最多 {size} MB", "size" to PICTURE_MAX_BYTES / 1024 / 1024))
    val text = submitBody("https://api.bilibili.com/x/dynamic/feed/draw/upload_bfs") { csrf ->
        MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("file_up", "image.${kind.extension}", bytes.toRequestBody(kind.mime.toMediaType()))
            .addFormDataPart("category", "daily")
            .addFormDataPart("biz", purpose)
            .addFormDataPart("csrf", csrf)
            .build()
    }
    val data = json.parseToJsonElement(text).at("data")
    val url = BiliClient.normalizeUrl(data.text("image_url"))
    if (url.isEmpty()) throw BiliHttpException(-1, tr("图片没有传上去，请再试一次"))
    return UploadedPicture(
        url, data.int("image_width"), data.int("image_height"),
        data.text("img_size").toDoubleOrNull()?.takeIf { it > 0 } ?: (bytes.size / 1024.0)
    )
}

/** 可以取消的请求。 */
internal suspend fun Call.await(): Response = suspendCancellableCoroutine { waiting ->
    waiting.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) { if (!waiting.isCancelled) waiting.resumeWithException(e) }
        override fun onResponse(call: Call, response: Response) {
            if (waiting.isActive) waiting.resume(response) else response.close()
        }
    })
}

internal typealias BodyWithToken = (csrf: String) -> RequestBody
