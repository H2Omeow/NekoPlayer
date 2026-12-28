package top.nekoh2o.player.ui

import android.content.Context
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat

/** 系统开着省电模式。4.4 没有这个模式。 */
val PowerManager.inSaveMode: Boolean
    get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP && isPowerSaveMode

/** Android 6.0 才有的系统权限。更早的系统装上应用就有这些权限，也没有后台休眠，一律当作已经允许。 */
object SystemPermissions {
    fun canDrawOverlays(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)

    fun ignoresBatteryOptimizations(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            ContextCompat.getSystemService(context, PowerManager::class.java)
                ?.isIgnoringBatteryOptimizations(context.packageName) != false
}
