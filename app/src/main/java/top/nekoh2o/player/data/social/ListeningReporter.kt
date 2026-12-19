package top.nekoh2o.player.data.social

import top.nekoh2o.player.data.model.Song

/**
 * 决定什么时候向社区报告「正在听」：换歌立刻报，一直在放就每 [HEARTBEAT_MS] 报一次，
 * 停下超过 [PAUSE_GRACE_MS] 才说停了（切歌、缓冲时的短暂停顿不算）。只做决定，不发请求。
 */
class ListeningReporter {
    sealed interface Action {
        data class Report(val song: Song) : Action
        data object Stop : Action
    }

    private var lastKey: String? = null
    private var lastAt = 0L
    private var pausedSince: Long? = null

    fun update(now: Long, song: Song?, playing: Boolean): Action? {
        if (playing && song != null) {
            pausedSince = null
            val key = key(song)
            if (key == lastKey && now - lastAt < HEARTBEAT_MS) return null
            lastKey = key
            lastAt = now
            return Action.Report(song)
        }
        if (lastKey == null) return null
        val since = pausedSince ?: now.also { pausedSince = it }
        if (now - since < PAUSE_GRACE_MS) return null
        reset()
        return Action.Stop
    }

    /** 退出登录或发送失败后从头来：下次播放立刻再报。 */
    fun reset() {
        lastKey = null
        lastAt = 0
        pausedSince = null
    }

    companion object {
        const val HEARTBEAT_MS = 90_000L
        const val PAUSE_GRACE_MS = 30_000L

        private fun key(song: Song) = "${song.source}:${song.hash.ifBlank { song.providerMediaId.ifBlank { song.id.toString() } }}"
    }
}
