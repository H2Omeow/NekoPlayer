package top.nekoh2o.player.data.wallpaper

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.repo.PlainException
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 一张壁纸有多大、视频有多长。 */
class WallpaperFacts(
    val width: Int,
    val height: Int,
    val duration: Long = 0,
    /** 视频不放时显示的那一帧。 */
    val poster: ByteArray? = null,
    /** 列表里用的小图。 */
    val thumb: ByteArray? = null
)

/** 认文件用的，测试里换成假的。 */
interface WallpaperProbe {
    suspend fun facts(file: File, kind: WallpaperKind): WallpaperFacts

    /** 手机拍的 HEIC 别的设备打不开，原地转成 JPG。 */
    suspend fun toJpeg(file: File)
}

internal object DeviceProbe : WallpaperProbe {
    private const val THUMB_SIDE = 480
    private const val POSTER_SIDE = 1920

    override suspend fun facts(file: File, kind: WallpaperKind): WallpaperFacts = withContext(Dispatchers.IO) {
        if (kind == WallpaperKind.VIDEO) {
            runCatching { video(file) }.getOrElse { throw PlainException(tr("视频打不开，可能已经损坏或者格式不支持。")) }
        } else {
            runCatching { image(file) }.getOrElse { throw PlainException(tr("图片打不开，可能已经损坏。")) }
        }
    }

    override suspend fun toJpeg(file: File) = withContext(Dispatchers.IO) {
        val bitmap = runCatching { upright(file, 4096) }.getOrNull() ?: throw PlainException(tr("图片打不开，可能已经损坏。"))
        file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        bitmap.recycle()
    }

    private fun image(file: File): WallpaperFacts {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        check(bounds.outWidth > 0 && bounds.outHeight > 0)
        val small = upright(file, THUMB_SIDE)
        // 竖着拍的照片是横着存的，靠里面的方向标记转正
        val turned = rotation(file) % 180 != 0
        return WallpaperFacts(
            if (turned) bounds.outHeight else bounds.outWidth,
            if (turned) bounds.outWidth else bounds.outHeight,
            thumb = smallPicture(small)
        )
    }

    private fun rotation(file: File): Int = runCatching {
        when (ExifInterface(file.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
            ExifInterface.ORIENTATION_ROTATE_90, ExifInterface.ORIENTATION_TRANSPOSE -> 90
            ExifInterface.ORIENTATION_ROTATE_180 -> 180
            ExifInterface.ORIENTATION_ROTATE_270, ExifInterface.ORIENTATION_TRANSVERSE -> 270
            else -> 0
        }
    }.getOrDefault(0)

    /** 读进来，长边不超过 [side]，方向转正。 */
    private fun upright(file: File, side: Int): Bitmap {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        var sample = 1
        while (max(options.outWidth, options.outHeight) / (sample * 2) >= side) sample *= 2
        val raw = checkNotNull(BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample }))
        val scaled = shrink(raw, side)
        val degrees = rotation(file)
        if (degrees == 0) return scaled
        return Bitmap.createBitmap(scaled, 0, 0, scaled.width, scaled.height, Matrix().apply { postRotate(degrees.toFloat()) }, true)
    }

    private fun shrink(bitmap: Bitmap, side: Int): Bitmap {
        val scale = side.toFloat() / max(bitmap.width, bitmap.height)
        if (scale >= 1f) return bitmap
        return Bitmap.createScaledBitmap(
            bitmap, (bitmap.width * scale).roundToInt().coerceAtLeast(1), (bitmap.height * scale).roundToInt().coerceAtLeast(1), true
        )
    }

    /** 缩成 [MAX_WALLPAPER_THUMB] 以内的 JPG；压不下来就不要了。 */
    private fun smallPicture(bitmap: Bitmap): ByteArray? {
        for (quality in listOf(82, 65, 45, 25)) {
            val bytes = jpeg(bitmap, quality)
            if (bytes.size <= MAX_WALLPAPER_THUMB) return bytes
        }
        return null
    }

    private fun jpeg(bitmap: Bitmap, quality: Int): ByteArray =
        ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()

    private fun video(file: File): WallpaperFacts {
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(file.path)
            fun number(key: Int) = reader.extractMetadata(key)?.toLongOrNull() ?: 0L
            val width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH).toInt()
            val height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT).toInt()
            check(width > 0 && height > 0)
            val turned = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 != 0L
            val frame = checkNotNull(reader.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: reader.frameAtTime)
            return WallpaperFacts(
                if (turned) height else width, if (turned) width else height,
                duration = number(MediaMetadataRetriever.METADATA_KEY_DURATION),
                poster = jpeg(shrink(frame, POSTER_SIDE), 88),
                thumb = smallPicture(shrink(frame, THUMB_SIDE))
            )
        } finally {
            reader.release()
        }
    }
}
