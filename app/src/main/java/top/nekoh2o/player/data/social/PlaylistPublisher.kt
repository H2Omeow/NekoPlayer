package top.nekoh2o.player.data.social

import android.content.SharedPreferences
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.local.LocalMedia
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.sync.SyncCodec
import top.nekoh2o.player.data.sync.SyncSection
import top.nekoh2o.player.data.sync.songKey
import java.security.MessageDigest

/** 自己公开的歌单：公开、取消，以及本机改了以后自动更新上去。都在主线程上用。 */
class PlaylistPublisher(
    private val repo: SocialRepository,
    private val local: LocalStore,
    private val prefs: SharedPreferences,
    /** 改完歌单等这么久再传，连着加几首歌只传一次。 */
    private val settleMs: Long = 3_000
) {
    private val _published = MutableStateFlow<Map<String, SocialPlaylist>?>(null)

    /** 公开着的歌单，按本机歌单 ID 查；还没问到服务器时是 null。 */
    val published: StateFlow<Map<String, SocialPlaylist>?> = _published

    private val recheck = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    private var owner = ""

    /** 现在这次登录；换人时旧的那次收尾比较慢，不能把新的清掉。 */
    private var login: Any? = null

    /** 上次传上去的内容（只存指纹），没变就不用再传。 */
    private val signatures: MutableMap<String, String> = runCatching {
        Json.decodeFromString<Map<String, String>>(prefs.getString(KEY, null) ?: "{}")
    }.getOrDefault(emptyMap()).toMutableMap()

    /** 登录期间一直运行，退出登录或换人时取消。 */
    suspend fun run(owner: String) {
        val mine = Any()
        login = mine
        this.owner = owner
        _published.value = null
        try {
            coroutineScope {
                launch {
                    merge(local.changes.filter { it == SyncSection.PLAYLISTS }, recheck).collectLatest {
                        delay(settleMs)
                        update()
                    }
                }
                launch {
                    // 在本机删掉的歌单不该还公开着
                    local.deletedPlaylists.collect { if (isPublished(it)) attempt { unpublish(it) } }
                }
                attempt { reload() }
                awaitCancellation()
            }
        } finally {
            if (login === mine) {
                login = null
                this.owner = ""
                _published.value = null
            }
        }
    }

    fun isPublished(playlistId: String): Boolean = _published.value?.containsKey(playlistId) == true

    /** 问服务器哪些歌单公开着。没问到就保持原样，打开公开窗口时会再问。 */
    suspend fun reload() {
        val rows = repo.myPlaylists().associateBy { it.localId }
        _published.value = rows
        // 别的设备公开的，本机从现在的样子记起；以后在这里改了才往上传
        local.playlists.filter { it.id in rows }.forEach { signatures.getOrPut(key(it.id)) { signature(it) } }
        recheck.tryEmit(Unit)
    }

    /** 公开 [playlist]，或者把改动更新上去；不给 [description] 就保持原来的简介。 */
    suspend fun publish(playlist: Playlist, description: String? = null) {
        val signature = signature(playlist)
        val result = repo.publishPlaylist(
            playlist.id,
            PublishPlaylistRequest(
                name = playlist.name,
                description = description ?: _published.value?.get(playlist.id)?.description.orEmpty(),
                songs = encode(playlist)
            )
        )
        _published.value = _published.value.orEmpty() + (playlist.id to result)
        signatures[key(playlist.id)] = signature
        save()
    }

    suspend fun unpublish(playlistId: String) {
        repo.unpublishPlaylist(playlistId)
        _published.value = _published.value?.minus(playlistId)
        signatures.remove(key(playlistId))
        save()
    }

    /** 把改过的传上去；传不上去的（断网）下次改动或启动时再说。 */
    private suspend fun update() {
        for (playlist in local.playlists.toList()) {
            if (isPublished(playlist.id) && signatures[key(playlist.id)] != signature(playlist)) {
                attempt { publish(playlist) }
            }
        }
    }

    private fun key(playlistId: String) = "$owner|$playlistId"

    private fun signature(playlist: Playlist): String {
        val (known, foreign) = shareable(playlist)
        val parts = listOf(playlist.name) + known.map(::songKey) + foreign.map { it.toString() }
        return MessageDigest.getInstance("SHA-1").digest(parts.joinToString("\n").toByteArray())
            .joinToString("") { "%02x".format(it) }
    }

    private fun save() = prefs.edit().putString(KEY, Json.encodeToString<Map<String, String>>(signatures)).apply()

    companion object {
        /** 和服务器说好的上限。 */
        const val MAX_SONGS = 1000
        private const val KEY = "published_playlists"

        /** 发给服务器的歌，私信里发歌单也用它。 */
        fun encode(playlist: Playlist): JsonArray {
            val (known, foreign) = shareable(playlist)
            return JsonArray(SyncCodec.encodeSongs(known, foreign).take(MAX_SONGS))
        }

        /** 能公开的歌：本地文件别人放不了，文件名也不该让别人看到。 */
        fun shareable(playlist: Playlist): Pair<List<Song>, List<JsonElement>> =
            playlist.songs.filterNot { it.isLocal } to playlist.foreignSongs.filterNot {
                ((it as? JsonObject)?.get("source") as? JsonPrimitive)?.contentOrNull == LocalMedia.SOURCE
            }
    }
}
