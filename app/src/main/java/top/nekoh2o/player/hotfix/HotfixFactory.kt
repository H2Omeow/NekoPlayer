package top.nekoh2o.player.hotfix

import android.app.AppComponentFactory
import android.app.Application
import android.content.pm.ApplicationInfo
import androidx.annotation.RequiresApi
import dalvik.system.PathClassLoader
import java.io.File
import top.nekoh2o.player.BuildConfig

/**
 * 从安卓 10 起，系统在用到软件的任何一个类之前先来问这里用什么代码。
 * 有能用的补丁，就整个换成补丁里的代码；图标、界面布局和 C++ 库还是用安装包里的。
 *
 * 这个类永远是安装包里的那份在跑，不会被补丁换掉。
 */
@RequiresApi(28)
class HotfixFactory : AppComponentFactory() {
    override fun instantiateClassLoader(cl: ClassLoader, aInfo: ApplicationInfo): ClassLoader {
        // 同一个进程里可能来问几次，只能数一次
        chosen?.let { return it }
        return (runCatching { patched(cl, aInfo) }.getOrNull() ?: cl).also { chosen = it }
    }

    private fun patched(cl: ClassLoader, info: ApplicationInfo): ClassLoader? {
        val store = HotfixStore(File(info.dataDir, HotfixBoot.DIRECTORY))
        // 识别字幕之类的辅助进程没有界面，确认不了启动正常，不能算一次
        val helper = Application.getProcessName()?.contains(':') == true
        val version = HotfixBoot.choose(store, BuildConfig.VERSION_NAME, count = !helper) ?: return null
        System.setProperty(HotfixBoot.RUNNING, version)
        // 上级用系统的，不接安装包的：两边的类混在一起会对不上
        return PathClassLoader(store.patch(version).path, info.nativeLibraryDir, cl.parent)
    }

    private companion object {
        @Volatile
        var chosen: ClassLoader? = null
    }
}

/** 启动时用不用补丁的判断，和系统接口分开，方便测试。 */
internal object HotfixBoot {
    const val DIRECTORY = "no_backup/hotfix"

    /** 补丁里的代码从这里知道自己是补丁：它和安装包里的类互相看不见。 */
    const val RUNNING = "nekoplayer.hotfix"
    private const val MAX_TRIES = 2

    /** 能用的补丁版本；不能用返回 null。每用一次先记一次「还没确认正常」。 */
    fun choose(store: HotfixStore, installed: String, count: Boolean = true): String? {
        val record = store.read()
        if (record.version.isEmpty() || record.base != installed || record.version in record.bad) return null
        if (!store.patch(record.version).isFile) return null
        if (!count) return record.version
        if (record.tries >= MAX_TRIES) {
            store.write(record.copy(version = "", base = "", tries = 0, bad = record.bad + record.version, rolledBack = record.version))
            return null
        }
        // 记不下来就不能用：万一是坏的，会一直打不开
        return record.version.takeIf { store.write(record.copy(tries = record.tries + 1)) }
    }
}
