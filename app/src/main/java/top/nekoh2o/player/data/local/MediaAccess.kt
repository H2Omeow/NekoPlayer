package top.nekoh2o.player.data.local

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat

/** 系统允许读哪些文件；自己选的文件夹不受它限制。 */
data class MediaAccess(
    val audio: Boolean,
    val video: Boolean,
    /** 安卓 14 起可以只让软件看到选中的几个视频。 */
    val someVideos: Boolean = false
) {
    val any: Boolean get() = audio || video || someVideos

    companion object {
        /** 全盘扫描要问的权限；安卓 13 起音乐和视频分开给，以前是一个读存储的权限。 */
        fun permissions(sdk: Int = Build.VERSION.SDK_INT): List<String> = buildList {
            if (sdk >= Build.VERSION_CODES.TIRAMISU) {
                add(Manifest.permission.READ_MEDIA_AUDIO)
                add(Manifest.permission.READ_MEDIA_VIDEO)
                if (sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) add(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            } else add(Manifest.permission.READ_EXTERNAL_STORAGE)
            // 没有它，系统会把视频里的拍摄地点抹成空白再给出来，内容变了就和别的设备上的对不上
            if (sdk >= Build.VERSION_CODES.Q) add(Manifest.permission.ACCESS_MEDIA_LOCATION)
        }

        fun of(context: Context, sdk: Int = Build.VERSION.SDK_INT): MediaAccess {
            fun has(permission: String) =
                ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
            if (sdk < Build.VERSION_CODES.TIRAMISU) {
                val all = has(Manifest.permission.READ_EXTERNAL_STORAGE)
                return MediaAccess(audio = all, video = all)
            }
            val video = has(Manifest.permission.READ_MEDIA_VIDEO)
            return MediaAccess(
                audio = has(Manifest.permission.READ_MEDIA_AUDIO),
                video = video,
                someVideos = !video && sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
                    has(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            )
        }
    }
}
