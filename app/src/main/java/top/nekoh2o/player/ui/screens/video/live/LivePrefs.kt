package top.nekoh2o.player.ui.screens.video.live

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import top.nekoh2o.player.data.bilibili.LiveCard

/** 直播自己的小设置，只存在本机。 */
object LivePrefs {
    private const val MAX_HIDDEN = 500

    /** 聊天里显示进场和礼物。 */
    var showActivity by mutableStateOf(true)
        private set
    /** 点过「不感兴趣」的主播。 */
    var hidden by mutableStateOf<Set<Long>>(emptySet())
        private set
    private var context: Context? = null

    fun init(context: Context) {
        if (this.context != null) return
        this.context = context.applicationContext
        val prefs = prefs() ?: return
        showActivity = prefs.getBoolean("activity", true)
        hidden = prefs.getString("hidden", "").orEmpty().split(',').mapNotNull { it.toLongOrNull() }.toSet()
    }

    private fun prefs() = context?.getSharedPreferences("video_live", Context.MODE_PRIVATE)

    fun setActivity(shown: Boolean) {
        showActivity = shown
        prefs()?.edit()?.putBoolean("activity", shown)?.apply()
    }

    fun hide(uid: Long) = saveHidden(hidden + uid)
    fun unhide(uid: Long) = saveHidden(hidden - uid)

    private fun saveHidden(next: Set<Long>) {
        hidden = next.toList().takeLast(MAX_HIDDEN).toSet()
        prefs()?.edit()?.putString("hidden", hidden.joinToString(","))?.apply()
    }

    fun visible(cards: List<LiveCard>): List<LiveCard> = if (hidden.isEmpty()) cards else cards.filter { it.uid !in hidden }
}
