package top.nekoh2o.player.extension

import android.content.Context
import android.os.Build
import java.io.File
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 识别库能在哪些设备上用。 */
internal object AsrSupport {
    /** 不能用的原因，能用就是 null。 */
    fun blocked(sdk: Int, abi: String): String? = when {
        sdk < 21 -> tr("安卓 5.0 以上才能用")
        // 官方的 x86 库用到了 7.0 才有的系统接口，更旧的系统加载不了
        abi == "x86" && sdk < 24 -> tr("这种处理器（32 位 x86）要安卓 7.0 以上才能用")
        abi !in ABIS -> tr("这台设备的处理器用不了")
        else -> null
    }

    /** 大模型占的内存太多，32 位的程序放不下。 */
    fun big(abi: String): Boolean = abi == "arm64-v8a" || abi == "x86_64"

    /** 软件自己是按哪种处理器跑的。64 位手机上也可能装着 32 位的包，库要和它一致。 */
    fun abi(context: Context): String {
        val folder = context.applicationInfo.nativeLibraryDir?.let { File(it).name }
        return FOLDERS[folder] ?: if (Build.VERSION.SDK_INT >= 21) Build.SUPPORTED_ABIS.firstOrNull().orEmpty() else ""
    }

    private val ABIS = setOf("arm64-v8a", "armeabi-v7a", "x86", "x86_64")
    private val FOLDERS = mapOf("arm" to "armeabi-v7a", "arm64" to "arm64-v8a", "x86" to "x86", "x86_64" to "x86_64")
}
