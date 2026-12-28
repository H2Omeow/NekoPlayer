package top.nekoh2o.player.data.social

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.drawable.BitmapDrawable
import android.net.Uri
import coil.ImageLoader
import coil.decode.BitmapFactoryDecoder
import coil.imageLoader
import coil.request.CachePolicy
import coil.request.ErrorResult
import coil.request.ImageRequest
import coil.request.SuccessResult
import coil.size.Precision
import coil.size.Scale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import top.nekoh2o.player.i18n.NekoI18n.tr
import java.io.ByteArrayOutputStream

/** 发图片之前在本机处理：转正、长边缩到 2048、透明的铺白底，存成 JPEG。 */
object PictureShrinker {
    private const val LONG_SIDE = 2048

    /** 服务器一张最多收这么大。 */
    private const val MAX_BYTES = 3 * 1024 * 1024
    private val QUALITIES = listOf(85, 70, 50)

    suspend fun shrink(context: Context, uri: Uri, loader: ImageLoader = context.imageLoader): ByteArray {
        val bitmap = decode(context, uri, loader, LONG_SIDE)
            // 内存小的旧手机一次放不下，画质差一点也比发不了好
            ?: decode(context, uri, loader, LONG_SIDE / 2)
            ?: throw SocialException(tr("这张图片太大，手机内存放不下"))
        return withContext(Dispatchers.Default) {
            val opaque = if (bitmap.hasAlpha()) onWhite(bitmap) else bitmap
            QUALITIES.firstNotNullOfOrNull { quality ->
                ByteArrayOutputStream().also { opaque.compress(Bitmap.CompressFormat.JPEG, quality, it) }
                    .toByteArray().takeIf { it.size in 1..MAX_BYTES }
            } ?: throw SocialException(tr("这张图片读不出来，换一张试试"))
        }
    }

    /**
     * Coil 解码时就按目标大小采样，也认得照片里记的拍摄方向（系统自带的读取方法 7.0 才有）。
     * 内存不够返回 null，别的原因读不出来就抛错。
     */
    private suspend fun decode(context: Context, uri: Uri, loader: ImageLoader, side: Int): Bitmap? {
        val request = ImageRequest.Builder(context)
            .data(uri)
            .size(side)
            .scale(Scale.FIT)
            .precision(Precision.INEXACT)
            .decoderFactory(BitmapFactoryDecoder.Factory())
            .bitmapConfig(Bitmap.Config.ARGB_8888)
            // 放在显存里的图不能再画到别处
            .allowHardware(false)
            .memoryCachePolicy(CachePolicy.DISABLED)
            .diskCachePolicy(CachePolicy.DISABLED)
            .build()
        return when (val result = loader.execute(request)) {
            is SuccessResult -> (result.drawable as? BitmapDrawable)?.bitmap
            is ErrorResult ->
                if (result.throwable is OutOfMemoryError) null
                else throw SocialException(tr("这张图片读不出来，换一张试试"))
        }
    }

    private fun onWhite(source: Bitmap): Bitmap =
        Bitmap.createBitmap(source.width, source.height, Bitmap.Config.ARGB_8888).also {
            Canvas(it).apply {
                drawColor(Color.WHITE)
                drawBitmap(source, 0f, 0f, null)
            }
        }
}
