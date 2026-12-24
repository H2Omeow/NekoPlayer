package top.nekoh2o.player.data.repo

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 安卓 9 及以下，往公共文件夹里存东西要先问用户；安卓 10 起不用，自己选的文件夹也不用。 */
internal object StorageAccess {
    /** 主界面收到后弹系统的授权框，把结果填回来。 */
    val requests = Channel<CompletableDeferred<Boolean>>(Channel.UNLIMITED)
    private val asking = Mutex()

    /** 在开始下载之前调用；用户不允许时抛出能直接给用户看的说明。 */
    suspend fun ensure(context: Context, folder: String) {
        if (!missing(context, folder)) return
        asking.withLock {
            if (!missing(context, folder)) return
            val answer = CompletableDeferred<Boolean>()
            requests.send(answer)
            if (!answer.await()) throw PlainException(tr("没有存储权限，存不到手机里。请在系统设置里允许，或在「下载与存储」里另选一个文件夹。"))
        }
    }

    private fun missing(context: Context, folder: String) = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q && folder.isBlank() &&
        ContextCompat.checkSelfPermission(context, Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
}
