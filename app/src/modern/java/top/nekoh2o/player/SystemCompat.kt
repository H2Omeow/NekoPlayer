package top.nekoh2o.player

import android.app.Application

/** 普通安装包不用做什么。安卓 4.4 专用包用的是 src/kitkat 里的同名文件。 */
internal object SystemCompat {
    const val wrongPackage = false

    fun install(@Suppress("UNUSED_PARAMETER") app: Application) = Unit
}
