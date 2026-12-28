package top.nekoh2o.player.ui.screens.video.live

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import top.nekoh2o.player.data.bilibili.DanmakuFilter
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.LiveEvent
import top.nekoh2o.player.data.store.DanmakuSettings

/** 聊天列表里的一行；[id] 只增不减，列表靠它认出谁是谁。 */
data class LiveChatLine(val id: Long, val event: LiveEvent)

/** 聊天列表的内容。只留最近的一段，正往上翻时多留一些，免得正在看的那几条突然没了。 */
@Stable
class LiveChatLog {
    var lines by mutableStateOf<List<LiveChatLine>>(emptyList())
        private set
    /** 还在置顶时间里的醒目留言。 */
    var pinned by mutableStateOf<List<LiveEvent.SuperChat>>(emptyList())
        private set
    /** 最近进来的人，只占一行，不进列表。 */
    var entered by mutableStateOf("")
        private set
    /** 停在底部，跟着新消息走。 */
    var following by mutableStateOf(true)
    private var nextId = 0L

    fun pin(chats: List<LiveEvent.SuperChat>) {
        pinned = (pinned + chats).distinctBy { it.id }.sortedByDescending { it.price }
    }

    fun unpinExpired(nowSec: Long) {
        if (pinned.any { it.endsAt in 1..nowSec }) pinned = pinned.filter { it.endsAt !in 1..nowSec }
    }

    fun add(events: List<LiveEvent>, blockWords: List<String> = emptyList()) {
        val fresh = ArrayList<LiveChatLine>()
        for (event in events) when (event) {
            is LiveEvent.Danmaku ->
                if (blockWords.none { it.isNotEmpty() && event.text.contains(it, ignoreCase = true) }) fresh += LiveChatLine(nextId++, event)
            is LiveEvent.SuperChat -> { pin(listOf(event)); fresh += LiveChatLine(nextId++, event) }
            is LiveEvent.SuperChatRemoved -> {
                pinned = pinned.filter { it.id !in event.ids }
                lines = lines.filter { (it.event as? LiveEvent.SuperChat)?.id !in event.ids }
            }
            is LiveEvent.Gift -> {
                // 同一个人连着送的并成一行
                val last = fresh.lastOrNull()
                val before = last?.event as? LiveEvent.Gift
                if (before != null && before.name == event.name && before.gift == event.gift) {
                    fresh[fresh.lastIndex] = last.copy(event = before.copy(count = before.count + event.count))
                } else fresh += LiveChatLine(nextId++, event)
            }
            is LiveEvent.Guard, is LiveEvent.Notice -> fresh += LiveChatLine(nextId++, event)
            is LiveEvent.Enter -> entered = event.name
            else -> Unit
        }
        if (fresh.isEmpty()) return
        lines = (lines + fresh).takeLast(if (following) KEEP else KEEP_READING)
    }

    companion object {
        const val KEEP = 200
        const val KEEP_READING = 600
    }
}

/** 等着上屏的弹幕。来得太快时只留最新的，屏幕反正放不下。 */
class LiveDanmakuQueue {
    private val waiting = ArrayDeque<DanmakuItem>()
    private val recent = LinkedHashMap<String, Long>()
    /** 有新弹幕时叫醒画弹幕的那一层。 */
    var onArrive: () -> Unit = {}
    /** 没有画面在显示弹幕时不攒。 */
    var active = false

    fun offer(event: LiveEvent.Danmaku, settings: DanmakuSettings, now: Long = android.os.SystemClock.elapsedRealtime()) {
        if (!active) return
        val item = DanmakuItem(
            id = 0, progressMs = now, mode = event.mode, fontSize = event.fontSize, color = event.color, content = event.text, weight = 0
        )
        if (!DanmakuFilter.allows(item, settings)) return
        if (settings.mergeDuplicate) {
            val last = recent.remove(event.text)
            recent[event.text] = now
            if (recent.size > 200) recent.remove(recent.keys.first())
            if (last != null && now - last < MERGE_MS) return
        }
        if (waiting.size >= MAX_WAITING) waiting.removeFirst()
        waiting.addLast(item)
        onArrive()
    }

    fun peek(): DanmakuItem? = waiting.firstOrNull()
    fun take(): DanmakuItem? = waiting.removeFirstOrNull()
    fun clear() = waiting.clear()

    companion object {
        const val MAX_WAITING = 60
        const val MERGE_MS = 5_000L
    }
}
