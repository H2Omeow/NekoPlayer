package top.nekoh2o.player

import android.app.Application
import android.os.Build
import androidx.multidex.MultiDex
import java.security.Security
import org.conscrypt.Conscrypt
import top.nekoh2o.player.kitkat.MainStack

/** 安卓 4.4 启动时最先要补的东西，必须在用到别的类之前完成。 */
internal object SystemCompat {
    /**
     * 装到了 5.0 以上的系统上，得换成普通包。这个包里新系统的分支都删掉了，在那里会出错。
     * 压缩时 SDK_INT 已经当成 19～20（见 proguard-rules.pro），所以要问旧的 SDK。
     */
    @Suppress("DEPRECATION")
    val wrongPackage: Boolean get() = Build.VERSION.SDK.toInt() > 20

    fun install(app: Application) {
        // 4.4 只认第一个 dex，其余的要自己装
        MultiDex.install(app)
        // 系统的加密库默认只用到 TLS 1.0，换成自带的，支持 TLS 1.3
        Security.insertProviderAt(Conscrypt.newProvider(), 1)
        if (!wrongPackage) MainStack.enlarge()
    }
}
