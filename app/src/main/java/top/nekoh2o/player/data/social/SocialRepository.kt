package top.nekoh2o.player.data.social

import top.nekoh2o.player.i18n.NekoI18n.tr

import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okhttp3.Response
import retrofit2.HttpException
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.data.net.CookieStore
import java.io.Closeable
import java.io.IOException
import java.util.concurrent.TimeUnit

class SocialRepository(private val api: SocialApi = ApiFactory.social) {

    private val json = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true }

    suspend fun presence(ids: List<String>): Set<String> {
        if (ids.isEmpty()) return emptySet()
        return call {
            api.presence(ids.take(100).joinToString(",")).also { check(it.code) }.online
                .filterValues { it }
                .keys
        }
    }

    suspend fun conversations(): List<SocialConversation> = call { api.conversations().also { check(it.code) }.conversations }

    suspend fun conversationWith(peerId: String): SocialConversation? =
        call { api.conversationWith(peerId).also { check(it.code) }.conversation }

    suspend fun createConversation(peerId: String): SocialConversation =
        call {
            val resp = api.createConversation(CreateConversationRequest(peerId))
            check(resp.code)
            resp.conversation ?: throw SocialException(tr("无法创建会话"))
        }

    suspend fun messages(conversationId: String, afterSeq: Long? = null): SocialMessagesResp =
        call { api.messages(conversationId, 100, afterSeq?.takeIf { it > 0 }).also { check(it.code) } }

    suspend fun markRead(conversationId: String, seq: Long): SocialReadResp =
        call { api.markRead(conversationId, ReadRequest(seq)).also { check(it.code) } }

    suspend fun sendMessage(request: SendMessageRequest): SocialSendResp =
        call { api.sendMessage(request).also { check(it.code) } }

    suspend fun deleteMessage(id: String): SocialSendResp =
        call { api.deleteMessage(id).also { check(it.code) } }

    suspend fun searchUsers(query: String): List<SocialProfile> =
        call { api.searchUsers(query).also { check(it.code) }.users }

    suspend fun profile(id: String): SocialProfile =
        call { api.profile(id).also { check(it.code) }.profile ?: throw SocialException(tr("用户不存在")) }

    suspend fun userShares(id: String): List<SocialShare> =
        call { api.userShares(id).also { check(it.code) }.shares }

    /** 粉丝（[followers] 为真）或关注的人，从第 [offset] 个开始的一页（[PAGE] 个）。 */
    suspend fun people(id: String, followers: Boolean, offset: Int): SocialPeopleResp = call {
        (if (followers) api.followers(id, offset, PAGE) else api.following(id, offset, PAGE)).also { check(it.code) }
    }

    suspend fun myPlaylists(): List<SocialPlaylist> = call { api.myPlaylists().also { check(it.code) }.playlists }

    /** 公开本机歌单 [localId]，或者把改动更新上去。 */
    suspend fun publishPlaylist(localId: String, request: PublishPlaylistRequest): SocialPlaylist =
        call { api.publishPlaylist(localId, request).also { check(it.code) }.playlist ?: throw SocialException(tr("操作失败")) }

    suspend fun unpublishPlaylist(localId: String) = call { api.unpublishPlaylist(localId).also { check(it.code) } }

    suspend fun playlist(id: String): SocialPlaylist =
        call { api.playlist(id).also { check(it.code) }.playlist ?: throw SocialException(tr("歌单不存在或没有公开")) }

    suspend fun follow(id: String, following: Boolean): SocialFollowResp =
        call { (if (following) api.follow(id, FollowRequest(true)) else api.unfollow(id)).also { check(it.code) } }

    suspend fun block(id: String, blocked: Boolean): SocialBlockResp =
        call { (if (blocked) api.block(id) else api.unblock(id)).also { check(it.code) } }

    suspend fun feed(): List<SocialFeedItem> = call { api.feed().also { check(it.code) }.timeline() }

    suspend fun friendsListening(): List<SocialListening> = call { api.listening().also { check(it.code) }.listening }

    suspend fun reportListening(song: Song, positionMs: Long, durationMs: Long) = call {
        api.reportListening(
            ListeningRequest(SocialSong.from(song), platformLabel(song), positionMs.coerceAtLeast(0), durationMs.coerceAtLeast(0))
        ).also { check(it.code) }
    }

    suspend fun stopListening() = call { api.stopListening().also { check(it.code) } }

    /** 收藏（[ref] 为空）或评论（[ref] 是本站评论 ID）。 */
    suspend fun recordActivity(kind: String, song: Song, ref: String = "", removed: Boolean = false) = call {
        api.recordActivity(ActivityRequest(kind, SocialSong.from(song), platformLabel(song), ref, removed)).also { check(it.code) }
    }

    suspend fun createShare(request: ShareRequest): SocialShare =
        call { api.createShare(request).also { check(it.code) }.share ?: throw SocialException(tr("分享创建失败")) }

    suspend fun share(token: String): SocialShare =
        call { api.share(token).also { check(it.code) }.share ?: throw SocialException(tr("分享不存在")) }

    suspend fun preferences(): SocialPreferencesResp = call { api.preferences().also { check(it.code) } }

    /** 只交改了的那一项：[key] 是 [SocialPreferences] 里的名字，或 [SocialScope] 里的一类。 */
    suspend fun savePreference(key: String, value: String): SocialPreferencesResp =
        call { api.savePreferences(mapOf(key to value)).also { check(it.code) } }

    suspend fun unread(): Int = call { api.unread().also { check(it.code) }.unread }

    private fun check(code: Int) {
        if (code != 0) throw SocialException(tr("请求失败（{code}）", "code" to code), code)
    }

    private suspend fun <T> call(block: suspend () -> T): T {
        try {
            return block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: HttpException) {
            val text = runCatching { e.response()?.errorBody()?.string() }.getOrNull()
            val body = text?.let { runCatching { json.decodeFromString<SocialErrorMessage>(it) }.getOrNull() }
            val message = when {
                body?.msg?.isNotBlank() == true -> body.msg
                e.code() == 401 -> tr("登录已失效，请重新登录")
                e.code() == 403 -> tr("没有权限执行该操作")
                e.code() == 404 -> tr("内容不存在")
                e.code() == 410 -> tr("分享已失效")
                e.code() == 429 -> tr("操作过于频繁，请稍后再试")
                else -> tr("请求失败（HTTP {code}）", "code" to e.code())
            }
            throw SocialException(message, e.code())
        } catch (e: IOException) {
            throw SocialException(tr("网络连接失败，请检查网络"))
        }
    }

    companion object {
        /** 关注列表一页多少人。 */
        const val PAGE = 30
    }
}

/** 带 Authorization 头的 SSE 连接；在 IO 线程调用 [read]，[close] 可随时中断。 */
class SocialSseConnection internal constructor(private val call: okhttp3.Call) : Closeable {

    fun read(onEvent: (event: String, data: String) -> Unit) {
        call.execute().use { response: Response ->
            if (!response.isSuccessful) {
                throw SocialException(
                    if (response.code == 401) tr("登录已失效") else tr("实时连接失败（{code}）", "code" to response.code),
                    response.code
                )
            }
            val source = response.body?.source() ?: throw SocialException(tr("实时连接无响应"))
            var event = "message"
            val data = StringBuilder()
            while (!call.isCanceled()) {
                val line = source.readUtf8Line() ?: throw IOException(tr("实时连接已断开"))
                if (line.isEmpty()) {
                    if (data.isNotEmpty()) {
                        onEvent(event, data.toString())
                        event = "message"
                        data.clear()
                    }
                    continue
                }
                if (line.startsWith(":")) continue
                val colon = line.indexOf(':')
                val field = if (colon < 0) line else line.substring(0, colon)
                val value = if (colon < 0) "" else line.substring(colon + 1).removePrefix(" ")
                when (field) {
                    "event" -> event = value
                    "data" -> {
                        if (data.isNotEmpty()) data.append('\n')
                        data.append(value)
                    }
                }
            }
        }
    }

    override fun close() {
        runCatching { call.cancel() }
    }

    companion object {
        private const val SILENCE_SECONDS = 70L

        fun open(): SocialSseConnection {
            val token = CookieStore.appTokenValue()
            if (token.isEmpty()) throw SocialException(tr("请先登录"), 401)
            val url = (ApiFactory.BASE + "social/events").toHttpUrl()
            val client = ApiFactory.client().newBuilder()
                // 服务器每二十秒左右发一次心跳；这么久什么都没有，就是断了却没人通知，得重连
                .readTimeout(SILENCE_SECONDS, TimeUnit.SECONDS)
                .callTimeout(0, TimeUnit.MILLISECONDS)
                .build()
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $token")
                .header("Accept", "text/event-stream")
                .build()
            return SocialSseConnection(client.newCall(request))
        }
    }
}
