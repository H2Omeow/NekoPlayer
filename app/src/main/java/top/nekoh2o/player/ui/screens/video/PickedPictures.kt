package top.nekoh2o.player.ui.screens.video

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.bilibili.PICTURE_MAX_BYTES
import top.nekoh2o.player.data.bilibili.PictureKind
import top.nekoh2o.player.data.bilibili.isAnimated
import top.nekoh2o.player.data.bilibili.pictureKind
import top.nekoh2o.player.i18n.NekoI18n.tr
import java.io.ByteArrayOutputStream

/** 选好还没传的图片。只留地址，传的时候再读，免得九张大图一起占着内存。 */
data class PickedPicture(val uri: Uri, val animated: Boolean = false)

/** 图片用不了的原因，直接给人看。 */
class PictureProblem(override val message: String) : Exception(message)

/** 换格式之前原图最多读这么大。 */
private const val SOURCE_MAX_BYTES = 60 * 1024 * 1024

/**
 * 读出可以直接上传的内容。手机照片常见的 HEIC、WebP，还有超过大小上限的照片，会转成 JPG；
 * 动图转了就不动了，所以不转，直接说明。
 */
internal suspend fun readPicture(context: Context, uri: Uri): ByteArray = withContext(Dispatchers.IO) {
    val bytes = try {
        context.contentResolver.openInputStream(uri)?.use { it.readAtMost(SOURCE_MAX_BYTES) }
    } catch (e: PictureProblem) {
        throw e
    } catch (_: Exception) {
        null
    } ?: throw PictureProblem(tr("这张图片读不出来，换一张试试"))
    uploadable(bytes) { asJpeg(bytes) }
}

/** [convert] 把别的格式转成 JPG，转不了时返回 null。 */
internal fun uploadable(bytes: ByteArray, convert: () -> ByteArray?): ByteArray {
    val kind = pictureKind(bytes)
    val limit = PICTURE_MAX_BYTES / 1024 / 1024
    if (isAnimated(bytes)) {
        if (kind != PictureKind.GIF) throw PictureProblem(tr("动图只能发 GIF 格式的"))
        if (bytes.size > PICTURE_MAX_BYTES) throw PictureProblem(tr("动图太大了，最多 {size} MB", "size" to limit))
        return bytes
    }
    if (kind != null && kind != PictureKind.WEBP && bytes.size <= PICTURE_MAX_BYTES) return bytes
    val converted = convert() ?: throw PictureProblem(tr("这个文件不是图片，或者格式不支持"))
    if (converted.size > PICTURE_MAX_BYTES) throw PictureProblem(tr("图片太大了，一张最多 {size} MB", "size" to limit))
    return converted
}

private fun java.io.InputStream.readAtMost(limit: Int): ByteArray {
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(64 * 1024)
    while (true) {
        val count = read(buffer)
        if (count < 0) return out.toByteArray()
        if (out.size() + count > limit) throw PictureProblem(tr("图片太大了，一张最多 {size} MB", "size" to PICTURE_MAX_BYTES / 1024 / 1024))
        out.write(buffer, 0, count)
    }
}

private fun asJpeg(bytes: ByteArray): ByteArray? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    val options = BitmapFactory.Options()
    // 一亿像素的照片整张解开要几百 MB
    var sample = 1
    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 6000) sample *= 2
    options.inSampleSize = sample
    val bitmap = try {
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    } catch (_: OutOfMemoryError) {
        null
    } ?: return null
    return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it); bitmap.recycle() }.toByteArray()
}
