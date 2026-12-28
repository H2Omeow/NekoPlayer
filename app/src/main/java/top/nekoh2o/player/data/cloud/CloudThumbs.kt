package top.nekoh2o.player.data.cloud

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.text.TextPaint
import android.text.TextUtils
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.util.Collections
import kotlin.math.max
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.withTimeoutOrNull
import top.nekoh2o.player.diagnostics.AppLog

/** 给要存进云存储的文件做一张小图。做不出来就返回 null，界面显示类型图标。 */
internal object CloudThumbs {
    /** 服务器最多收 64 KB。 */
    const val MAX_BYTES = 60 * 1024
    private const val SIDE = 256
    /** 音频封面、压缩包里的缩略图最多读这么大。 */
    private const val MAX_PICTURE = 12 * 1024 * 1024
    private const val MAX_APK_COPY = 200L * 1024 * 1024
    private const val TIMEOUT = 20_000L

    // 系统的解码器碰上坏文件可能一直不返回，也叫不停；放在单独的地方跑，到点就不等了
    private val background = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** 只在被取消时抛错。 */
    suspend fun make(context: Context, uri: Uri, name: String): ByteArray? = withTimeoutOrNull(TIMEOUT) {
        background.async {
            try {
                draw(context, uri, name)?.let(::pack)
            } catch (e: Exception) {
                AppLog.info("cloud", "没有做出缩略图：${FileKind.of(name)} ${e.javaClass.simpleName}")
                null
            } catch (e: OutOfMemoryError) {
                null
            }
        }.await()
    }

    private val tried = Collections.synchronizedSet(mutableSetOf<String>())

    /** 旧文件没有缩略图，本机又正好有原文件的，补交一张。不会为了这个去下载。返回补了几张。 */
    suspend fun fill(context: Context, files: List<CloudFile>, tasks: List<CloudTransfer>): Int {
        var added = 0
        val local = tasks.filter { it.phase == TransferPhase.DONE && it.fileId != null && it.uri.isNotEmpty() }.associateBy { it.fileId }
        for (file in files) {
            if (added >= 20) break
            if (file.thumb.isNotEmpty() || file.savedFrom.isNotEmpty()) continue
            val task = local[file.id]?.takeIf { it.size == file.size } ?: continue
            if (!tried.add(file.id)) continue
            if (send(context, Uri.parse(task.uri), file.name, file.id)) added++
        }
        return added
    }

    /** 做一张交上去；失败了不影响文件本身，只返回 false。 */
    suspend fun send(context: Context, uri: Uri, name: String, fileId: String): Boolean {
        val bytes = make(context, uri, name) ?: return false
        return try {
            CloudApi.putThumb(fileId, bytes)
            true
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.info("cloud", "缩略图没有交上去：${e.javaClass.simpleName}")
            false
        }
    }

    private fun draw(context: Context, uri: Uri, name: String): Bitmap? = when (val kind = FileKind.of(name)) {
        FileKind.IMAGE -> picture(context, uri)
        FileKind.AUDIO -> retrieve(context, uri) { it.embeddedPicture?.takeIf { bytes -> bytes.size <= MAX_PICTURE }?.let(::decode) }
        FileKind.VIDEO -> retrieve(context, uri, ::frame)
        FileKind.APK -> if (name.endsWith(".apk", ignoreCase = true)) apk(context, uri) else zipped(context, uri) { it == "icon.png" }
        FileKind.PROGRAM -> open(context, uri, PeIcon::read)?.let(::program)
        FileKind.DOCUMENT, FileKind.SHEET, FileKind.SLIDES ->
            zipped(context, uri) { it.startsWith("docProps/thumbnail.", ignoreCase = true) || it.startsWith("Thumbnails/thumbnail.") }
        else -> if (kind.readable) context.contentResolver.openInputStream(uri)?.use { input ->
            val head = ByteArray(4096)
            var got = 0
            while (got < head.size) {
                val n = input.read(head, got, head.size - got)
                if (n < 0) break
                got += n
            }
            readableText(head.copyOf(got))?.let(::page)
        } else null
    }

    /** 能随便跳着读的文件才行；有的来源只给一条流，那就算了。 */
    private fun <T> open(context: Context, uri: Uri, work: (FileBytes) -> T?): T? =
        context.contentResolver.openFileDescriptor(uri, "r")?.use { descriptor ->
            if (descriptor.statSize <= 0) null
            // 关的时候由 descriptor 来关，这里不能再关一次
            else work(FileBytes(FileInputStream(descriptor.fileDescriptor).channel))
        }

    // ---------- 各种文件 ----------

    private fun picture(context: Context, uri: Uri): Bitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        fun load() = context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        load()
        if (!sample(options)) return null
        val bitmap = load() ?: return null
        // 竖着拍的照片是横着存的，靠里面的方向标记转正
        val degrees = if (Build.VERSION.SDK_INT < 24) 0 else runCatching {
            context.contentResolver.openInputStream(uri)?.use {
                when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, 0)) {
                    ExifInterface.ORIENTATION_ROTATE_90, ExifInterface.ORIENTATION_TRANSPOSE -> 90
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180
                    ExifInterface.ORIENTATION_ROTATE_270, ExifInterface.ORIENTATION_TRANSVERSE -> 270
                    else -> 0
                }
            }
        }.getOrNull() ?: 0
        if (degrees == 0) return bitmap
        val small = shrink(bitmap, SIDE)
        return Bitmap.createBitmap(small, 0, 0, small.width, small.height, Matrix().apply { postRotate(degrees.toFloat()) }, true)
    }

    private fun sample(options: BitmapFactory.Options): Boolean {
        val side = max(options.outWidth, options.outHeight)
        if (options.outWidth <= 0 || options.outHeight <= 0) return false
        var sample = 1
        while (side / (sample * 2) >= SIDE) sample *= 2
        options.inJustDecodeBounds = false
        options.inSampleSize = sample
        return true
    }

    internal fun decode(bytes: ByteArray): Bitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        return if (sample(options)) BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) else null
    }

    private fun <T> retrieve(context: Context, uri: Uri, work: (MediaMetadataRetriever) -> T?): T? {
        val reader = MediaMetadataRetriever()
        return try {
            reader.setDataSource(context, uri)
            work(reader)
        } finally {
            reader.release()
        }
    }

    /** 开头常常是黑的，往后再取几次，都黑就用最后一次的。 */
    private fun frame(reader: MediaMetadataRetriever): Bitmap? {
        val length = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
        var last: Bitmap? = null
        for (at in listOf(0L, minOf(3000L, length / 10), length / 4, length / 2).distinct()) {
            val frame = reader.getFrameAtTime(at * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: continue
            last = shrink(frame, SIDE)
            if (!dark(last)) return last
        }
        return last
    }

    internal fun dark(bitmap: Bitmap): Boolean {
        var bright = 0
        for (y in 0 until 12) for (x in 0 until 12) {
            val color = bitmap.getPixel(x * bitmap.width / 12, y * bitmap.height / 12)
            if (max(Color.red(color), max(Color.green(color), Color.blue(color))) > 32) bright++
        }
        return bright < 8
    }

    private fun apk(context: Context, uri: Uri): Bitmap? {
        fun icon(path: String): Bitmap? {
            val manager = context.packageManager
            val info = runCatching { manager.getPackageArchiveInfo(path, 0) }.getOrNull()?.applicationInfo ?: return null
            // 不写这两项，图标会到别的地方去找
            info.sourceDir = path
            info.publicSourceDir = path
            if (info.icon == 0) return null
            val drawable = info.loadIcon(manager) ?: return null
            val bitmap = Bitmap.createBitmap(192, 192, Bitmap.Config.ARGB_8888)
            drawable.setBounds(0, 0, 192, 192)
            drawable.draw(Canvas(bitmap))
            return bitmap
        }
        if (uri.scheme == "file") return uri.path?.let(::icon)
        return context.contentResolver.openFileDescriptor(uri, "r")?.use { descriptor ->
            icon("/proc/self/fd/${descriptor.fd}") ?: run {
                // 有的系统不让这样重新打开，只好先拷一份出来
                val size = descriptor.statSize
                if (size !in 1..MAX_APK_COPY || context.cacheDir.usableSpace < size * 2) return@use null
                val copy = File.createTempFile("icon", ".apk", context.cacheDir)
                try {
                    context.contentResolver.openInputStream(uri)?.use { input -> copy.outputStream().use { input.copyTo(it) } }
                    icon(copy.path)
                } finally {
                    copy.delete()
                }
            }
        }
    }

    private fun zipped(context: Context, uri: Uri, wanted: (String) -> Boolean): Bitmap? = open(context, uri) { file ->
        val zip = ZipPeek(file)
        zip.names.firstOrNull(wanted)?.let { zip.read(it, MAX_PICTURE) }?.let(::decode)
    }

    private fun program(icon: PeIcon.Icon): Bitmap? =
        icon.png?.let(::decode) ?: icon.takeIf { it.width > 0 }?.let { Bitmap.createBitmap(it.argb, it.width, it.height, Bitmap.Config.ARGB_8888) }

    /** 看着不像文字的返回 null。 */
    internal fun readableText(head: ByteArray): String? {
        if (head.isEmpty()) return null
        fun decode(charset: Charset, skip: Int): String? {
            val out = java.nio.CharBuffer.allocate(head.size)
            val result = charset.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
                // 最后一个字可能只读到一半，所以不说已经读完了
                .decode(ByteBuffer.wrap(head, skip, head.size - skip), out, false)
            if (result.isError) return null
            out.flip()
            return out.toString()
        }
        val text = when {
            head.size >= 2 && head[0] == 0xFF.toByte() && head[1] == 0xFE.toByte() -> decode(Charsets.UTF_16LE, 2)
            head.size >= 2 && head[0] == 0xFE.toByte() && head[1] == 0xFF.toByte() -> decode(Charsets.UTF_16BE, 2)
            else -> decode(Charsets.UTF_8, 0) ?: runCatching { Charset.forName("GB18030") }.getOrNull()?.let { decode(it, 0) }
        } ?: return null
        if (text.any { it < ' ' && it != '\n' && it != '\r' && it != '\t' }) return null
        return text.removePrefix("\uFEFF").takeIf { it.isNotBlank() }
    }

    /** 开头几行画在一张白纸上。 */
    internal fun page(text: String): Bitmap {
        val bitmap = Bitmap.createBitmap(SIDE, SIDE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.rgb(250, 250, 248))
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(52, 52, 58); textSize = 22f }
        var y = 38f
        for (line in text.lineSequence().map { it.replace("\t", "  ").trimEnd() }.filter { it.isNotEmpty() }.take(8)) {
            canvas.drawText(TextUtils.ellipsize(line.take(60), paint, SIDE - 36f, TextUtils.TruncateAt.END).toString(), 18f, y, paint)
            y += 29f
        }
        return bitmap
    }

    // ---------- 收尾 ----------

    private fun shrink(bitmap: Bitmap, side: Int): Bitmap {
        val scale = side.toFloat() / max(bitmap.width, bitmap.height)
        if (scale >= 1f) return bitmap
        return Bitmap.createScaledBitmap(
            bitmap, (bitmap.width * scale).roundToInt().coerceAtLeast(8), (bitmap.height * scale).roundToInt().coerceAtLeast(8), true
        )
    }

    /** 压到 [MAX_BYTES] 以内；有透明的地方用 PNG，没有就用 JPG。 */
    internal fun pack(bitmap: Bitmap): ByteArray? {
        fun bytes(image: Bitmap, format: Bitmap.CompressFormat, quality: Int) =
            ByteArrayOutputStream().also { image.compress(format, quality, it) }.toByteArray()
        val small = shrink(bitmap, SIDE)
        // 服务器不收太小的图
        if (small.width < 8 || small.height < 8) return null
        if (small.hasAlpha() && seeThrough(small)) {
            for (side in listOf(SIDE, 160, 96)) bytes(shrink(small, side), Bitmap.CompressFormat.PNG, 100).let { if (it.size <= MAX_BYTES) return it }
            return null
        }
        for (quality in listOf(82, 65, 45)) bytes(small, Bitmap.CompressFormat.JPEG, quality).let { if (it.size <= MAX_BYTES) return it }
        return null
    }

    private fun seeThrough(bitmap: Bitmap): Boolean {
        val row = IntArray(bitmap.width)
        for (y in 0 until bitmap.height) {
            bitmap.getPixels(row, 0, bitmap.width, 0, y, bitmap.width, 1)
            if (row.any { it ushr 24 < 250 }) return true
        }
        return false
    }
}
