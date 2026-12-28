package top.nekoh2o.player.data.plugins

import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.CitSource
import top.nekoh2o.player.i18n.NekoI18n.tr

internal const val BUILTIN_SUBSCRIPTION = "builtin-animemusic"

/** 不靠插件、一直能选的来源。 */
internal val officialSources = listOf("netease", "kugou", BiliMusic.SOURCE) + CitSource.sources

private val kugouHash = Regex("[a-fA-F0-9]{32}")

/** 内置音源的歌。B 站的也用这个前缀，但一直由本机直接放，不算。 */
internal fun isBuiltinSong(song: Song) = song.source.startsWith("animemusic-") && !BiliMusic.isBili(song)

/**
 * 补上内置订阅。它的服务停了，默认关着；停掉之前存下的「开着」也不算数，
 * 关过一次之后就听用户的，万一恢复了自己打开就能用。
 */
internal fun PluginState.withBuiltins(builtins: List<MusicPlugin>): PluginState {
    val saved = subscriptions.any { it.id == BUILTIN_SUBSCRIPTION }
    val all = if (saved) subscriptions else listOf(
        PluginSubscription(BUILTIN_SUBSCRIPTION, tr("Animemusic 内置订阅"), PluginStore.BUILTIN_URL, builtIn = true, enabled = false)
    ) + subscriptions
    return copy(
        subscriptions = if (gatewayOff) all else all.map { if (it.id == BUILTIN_SUBSCRIPTION) it.copy(enabled = false) else it },
        plugins = plugins + builtins.filter { builtin -> plugins.none { it.id == builtin.id } },
        gatewayOff = true
    )
}

/** 选着的来源用不了了就回到网易云。 */
internal fun PluginState.withUsableSource(): PluginState =
    if (selectedSource in officialSources || PluginStore.sources(this).any { it.id == selectedSource }) this
    else copy(selectedSource = "netease")

/**
 * 内置音源关着时，它的网易、酷狗歌曲按平台官方的放：两边用的是同一套编号。
 *
 * 只在取音质、地址、歌词时换，歌自己记的来源不变，收藏、同步和评论都还认得它。
 */
internal fun reachableSong(song: Song, sources: List<PluginSource>): Song {
    if (!isBuiltinSong(song) || sources.any { it.id == song.source }) return song
    val id = song.providerMediaId.ifBlank { song.hash }
    return when (song.source) {
        "animemusic-wy" -> id.toLongOrNull()?.takeIf { it > 0 }?.let { Song(it, song.nm, song.ar, song.pc) }
        "animemusic-kg" -> if (kugouHash.matches(id)) Song(
            song.id, song.nm, song.ar, song.pc, source = "kugou", hash = id, albumAudioId = song.albumAudioId
        ) else null
        else -> null
    } ?: song
}

internal suspend fun reachableSong(song: Song): Song {
    if (!isBuiltinSong(song)) return song
    attempt { PluginStore.awaitReady() }
    return reachableSong(song, PluginStore.sources())
}
