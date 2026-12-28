package top.nekoh2o.player.data.social

import kotlinx.serialization.json.JsonObject
import okhttp3.RequestBody
import retrofit2.http.Body
import retrofit2.http.DELETE
import retrofit2.http.GET
import retrofit2.http.PUT
import retrofit2.http.POST
import retrofit2.http.Path
import retrofit2.http.Query

interface SocialApi {
    @GET("social/conversations")
    suspend fun conversations(): SocialConversationsResp

    @GET("social/conversations/with/{peerId}")
    suspend fun conversationWith(@Path("peerId") peerId: String): SocialConversationResp

    @POST("social/conversations")
    suspend fun createConversation(@Body body: CreateConversationRequest): SocialConversationResp

    @GET("social/conversations/{id}/messages")
    suspend fun messages(
        @Path("id") id: String,
        @Query("limit") limit: Int = 100,
        @Query("afterSeq") afterSeq: Long? = null
    ): SocialMessagesResp

    @POST("social/conversations/{id}/read")
    suspend fun markRead(@Path("id") id: String, @Body body: ReadRequest): SocialReadResp

    @POST("social/messages")
    suspend fun sendMessage(@Body body: SendMessageRequest): SocialSendResp

    @DELETE("social/messages/{id}")
    suspend fun deleteMessage(@Path("id") id: String): SocialSendResp

    @GET("social/presence")
    suspend fun presence(@Query("ids") ids: String): SocialPresenceResp

    @GET("social/users/search")
    suspend fun searchUsers(@Query("q") query: String): SocialSearchResp

    @GET("social/users/{id}")
    suspend fun profile(@Path("id") id: String): SocialProfileResp

    @GET("social/users/{id}/shares")
    suspend fun userShares(@Path("id") id: String): SocialFeedResp

    @GET("social/users/{id}/followers")
    suspend fun followers(@Path("id") id: String, @Query("offset") offset: Int, @Query("limit") limit: Int): SocialPeopleResp

    @GET("social/users/{id}/following")
    suspend fun following(@Path("id") id: String, @Query("offset") offset: Int, @Query("limit") limit: Int): SocialPeopleResp

    @GET("social/playlists/mine")
    suspend fun myPlaylists(): SocialPlaylistsResp

    @PUT("social/playlists/mine/{localId}")
    suspend fun publishPlaylist(@Path("localId") localId: String, @Body body: PublishPlaylistRequest): SocialPlaylistResp

    @DELETE("social/playlists/mine/{localId}")
    suspend fun unpublishPlaylist(@Path("localId") localId: String): SocialOkResp

    @GET("social/playlists/{id}")
    suspend fun playlist(@Path("id") id: String): SocialPlaylistResp

    @POST("social/users/{id}/follow")
    suspend fun follow(@Path("id") id: String, @Body body: FollowRequest): SocialFollowResp

    @DELETE("social/users/{id}/follow")
    suspend fun unfollow(@Path("id") id: String): SocialFollowResp

    @POST("social/blocks/{id}")
    suspend fun block(@Path("id") id: String, @Body body: BlockRequest = BlockRequest()): SocialBlockResp

    @DELETE("social/blocks/{id}")
    suspend fun unblock(@Path("id") id: String): SocialBlockResp

    /** [playlists]、[posts] 说明本端认得这两种动态，不说的话服务器不给。[before] 是上一页最后一条的时间。 */
    @GET("social/feed")
    suspend fun feed(
        @Query("before") before: Long?,
        @Query("limit") limit: Int = 30,
        @Query("playlists") playlists: Int = 1,
        @Query("posts") posts: Int = 1
    ): SocialFeedResp

    /** 请求体就是图片，不套表单。 */
    @POST("social/images")
    suspend fun uploadImage(@Body body: RequestBody): SocialImageResp

    @POST("social/posts")
    suspend fun createPost(@Body body: PostRequest): SocialItemResp

    @DELETE("social/posts/{id}")
    suspend fun deletePost(@Path("id") id: String): SocialOkResp

    @GET("social/items/{id}")
    suspend fun item(@Path("id") id: String): SocialItemResp

    @POST("social/items/{id}/like")
    suspend fun like(@Path("id") id: String, @Body body: LikeRequest): SocialLikeResp

    @GET("social/items/{id}/likes")
    suspend fun likers(@Path("id") id: String, @Query("limit") limit: Int = 100): SocialPeopleResp

    @GET("social/items/{id}/replies")
    suspend fun replies(@Path("id") id: String, @Query("after") after: Long, @Query("limit") limit: Int = 30): SocialRepliesResp

    @POST("social/items/{id}/replies")
    suspend fun reply(@Path("id") id: String, @Body body: ReplyRequest): SocialReplyResp

    @DELETE("social/replies/{id}")
    suspend fun deleteReply(@Path("id") id: String): SocialOkResp

    @GET("social/notices")
    suspend fun notices(@Query("before") before: Long?, @Query("limit") limit: Int): SocialNoticesResp

    @POST("social/notices/read")
    suspend fun readNotices(@Body body: NoticeReadRequest): SocialReadResp

    @GET("social/discover")
    suspend fun discover(): SocialDiscoverResp

    @POST("social/reports")
    suspend fun report(@Body body: ReportRequest): SocialOkResp

    /** 歌单连着歌一起发，比普通消息大，单独一个地址。 */
    @POST("social/messages/playlist")
    suspend fun sendPlaylist(@Body body: SendPlaylistRequest): SocialSendResp

    @GET("social/messages/{id}/playlist")
    suspend fun messagePlaylist(@Path("id") id: String): SocialPlaylistResp

    @POST("social/shares")
    suspend fun createShare(@Body body: ShareRequest): SocialShareResp

    @GET("social/shares/{token}")
    suspend fun share(@Path("token") token: String): SocialShareResp

    @GET("social/preferences")
    suspend fun preferences(): SocialPreferencesResp

    @PUT("social/preferences")
    suspend fun savePreferences(@Body body: JsonObject): SocialPreferencesResp

    @GET("social/unread")
    suspend fun unread(): SocialUnreadResp

    @GET("social/listening")
    suspend fun listening(): SocialListeningResp

    @PUT("social/listening")
    suspend fun reportListening(@Body body: ListeningRequest): SocialOkResp

    @DELETE("social/listening")
    suspend fun stopListening(): SocialOkResp

    @POST("social/activities")
    suspend fun recordActivity(@Body body: ActivityRequest): SocialOkResp
}
