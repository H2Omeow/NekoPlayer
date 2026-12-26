package top.nekoh2o.player

import android.app.Application
import android.os.Build
import androidx.multidex.MultiDex
import java.security.Security
import org.conscrypt.Conscrypt

/** 安卓 4.4 启动时最先要补的东西，必须在用到别的类之前完成。 */
internal object SystemCompat {
    fun install(app: Application) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) return
        // 4.4 只认第一个 dex，其余的要自己装
        MultiDex.install(app)
        // 系统的加密库默认只用到 TLS 1.0，换成自带的，支持 TLS 1.3
        Security.insertProviderAt(Conscrypt.newProvider(), 1)
    }
}
