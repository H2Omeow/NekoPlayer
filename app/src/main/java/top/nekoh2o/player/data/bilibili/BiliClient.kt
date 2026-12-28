package top.nekoh2o.player.data.bilibili

import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.FormBody
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.i18n.NekoI18n.tr
import java.util.concurrent.TimeUnit

/**
 * B 站网页端接口客户端（不走插件，直接 HTTPS）。
 *
 * 为什么不用 Retrofit：这些接口要么需要 wbi 动态签名、要么返回 protobuf，
 * 手写一次请求/解析比给每个方法单独配注解更直白，也方便把 Cookie 显式注入。
 *
 * 风控约定：所有请求带桌面 UA + `Referer: https://www.bilibili.com/`；
 * 被风控返回 -412 时抛 [BiliHttpException]，上层降级提示而不是崩溃。
 */
class BiliClient(
    private val client: OkHttpClient = defaultClient()
) {

    internal val json = Json {
        ignoreUnknownKeys = true
        coerceInputValues = true
        isLenient = true
    }

    @Volatile private var mixinKey: String = ""
    @Volatile private var mixinKeyAt: Long = 0

    // ==================== 搜索 ====================

    /** [duration] 是时长分档：0 不限，1 到 4 依次是 10 分钟以下、10–30、30–60、60 以上。 */
    suspend fun search(keyword: String, page: Int = 1, order: String = "totalrank", duration: Int = 0): BiliSearchPage {
        val params = linkedMapOf(
            "search_type" to "video",
            "keyword" to keyword,
            "page" to page.toString(),
            "page_size" to "20",
            "order" to order
        )
        if (duration > 0) params["duration"] = duration.toString()
        val found = data("https://api.bilibili.com/x/web-interface/wbi/search/type?${signed(params)}") as? JsonObject
        val data = found?.let { json.decodeFromJsonElement<BiliSearchData>(it) } ?: BiliSearchData()
        val items = data.result.map { it.toItem() }
        return BiliSearchPage(items = items, page = data.page, hasMore = data.page < data.numPages)
    }

    // ==================== 详情 / 播放地址 ====================

    suspend fun view(bvid: String): VideoDetail {
        val text = getJson("https://api.bilibili.com/x/web-interface/wbi/view?${signed(mapOf("bvid" to bvid))}")
        val resp = json.decodeFromString<BiliResp<BiliViewData>>(text)
        if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
        val d = resp.data ?: throw BiliHttpException(-404, "视频不存在")
        val cid = d.pages.firstOrNull { it.cid != 0L }?.cid?.takeIf { it != 0L } ?: d.cid
        return VideoDetail(
            item = VideoItem(
                bvid = d.bvid,
                aid = d.aid,
                title = d.title,
                cover = normalizeUrl(d.pic),
                upName = d.owner.name,
                upFace = normalizeUrl(d.owner.face),
                upMid = d.owner.mid,
                durationSec = d.duration,
                views = d.stat.view,
                danmakuCount = d.stat.danmaku,
                pubdate = d.pubdate,
                badges = emptyList()
            ),
            cid = cid,
            desc = d.desc,
            pages = d.pages,
            owner = d.owner,
            stat = d.stat,
            tname = d.tname,
            copyright = d.copyright,
            season = d.season?.let { season ->
                VideoSeason(
                    id = season.id,
                    title = season.title,
                    episodes = season.sections.flatMap { it.episodes }.filter { it.bvid.isNotEmpty() }.map {
                        SeasonEpisode(it.bvid, it.title, normalizeUrl(it.arc.pic), it.arc.duration, it.arc.stat.view)
                    }.distinctBy { it.bvid }
                )
            }?.takeIf { it.episodes.size > 1 },
            interactive = d.rights.isSteinGate == 1
        )
    }

    /**
     * 取播放地址。先要 DASH（音视频分开，1080P 及以上只在这里有）；
     * 没有 DASH 或本机解不了其中任何一条视频流时，再退回 MP4 直链（只有 360P/720P）。
     */
    suspend fun playUrl(
        bvid: String,
        cid: Long,
        qn: Int = 80,
        codecs: Set<Int> = VideoCodecs.supported
    ): PlaySource {
        val dash = requestPlay(bvid, cid, qn, fnval = "4048")
        pickDash(dash, qn, codecs)?.let { return it }
        return pickDurl(requestPlay(bvid, cid, qn, fnval = "1"))
    }

    private suspend fun requestPlay(bvid: String, cid: Long, qn: Int, fnval: String): BiliPlayData {
        val params = linkedMapOf(
            "bvid" to bvid,
            "cid" to cid.toString(),
            "qn" to qn.toString(),
            "fnval" to fnval,
            "fnver" to "0",
            "fourk" to "1"
        )
        val text = getJson("https://api.bilibili.com/x/player/wbi/playurl?${signed(params)}")
        val resp = json.decodeFromString<BiliResp<BiliPlayData>>(text)
        if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
        return resp.data ?: throw BiliHttpException(-404, "无播放地址")
    }

    // ==================== 弹幕 ====================

    suspend fun danmakuSegment(cid: Long, aid: Long, segment: Int): List<DanmakuItem> {
        val url = "https://api.bilibili.com/x/v2/dm/web/seg.so" +
            "?type=1&oid=$cid&pid=$aid&segment_index=$segment"
        val bytes = getBytes(url) ?: return emptyList()
        return runCatching { BiliDanmakuProto.parse(bytes) }
            .getOrElse {
                Log.w(TAG, "弹幕段解析失败 segment=$segment", it)
                emptyList()
            }
    }

    /** 按 6 分钟一段依次拉取整片弹幕。个别段没取到就少那一段，全都没取到才算失败。 */
    suspend fun allDanmaku(cid: Long, aid: Long, durationSec: Int): List<DanmakuItem> {
        val segments = ((durationSec + 359) / 360).coerceIn(1, 60)
        val out = ArrayList<DanmakuItem>(512)
        var failure: Throwable? = null
        var loaded = 0
        for (i in 1..segments) {
            attempt { danmakuSegment(cid, aid, i) }
                .onSuccess { out += it; loaded++ }
                .onFailure { failure = it }
        }
        if (loaded == 0) failure?.let { throw it }
        return out.sortedBy { it.progressMs }
    }

    // ==================== 推荐 / 热门 ====================

    suspend fun related(bvid: String): List<VideoItem> {
        val text = getJson("https://api.bilibili.com/x/web-interface/archive/related?bvid=$bvid")
        val resp = json.decodeFromString<BiliResp<List<BiliRelatedData>>>(text)
        if (resp.code != 0) return emptyList()
        return resp.data.orEmpty().map { it.toItem() }
    }

    /** 搜索框下方的热搜词。失败时返回空列表，不阻塞搜索页。 */
    suspend fun searchSquare(): List<String> {
        val text = getJson("https://api.bilibili.com/x/web-interface/search/square?limit=12")
        val resp = json.decodeFromString<BiliResp<BiliSquareData>>(text)
        if (resp.code != 0) return emptyList()
        return resp.data?.trending?.list.orEmpty()
            .map { it.showName.ifBlank { it.keyword } }
            .filter { it.isNotBlank() }
    }

    suspend fun followings(mid: Long, page: Int = 1): List<BiliFollowItem> {
        val text = getJson("https://api.bilibili.com/x/relation/followings?vmid=$mid&pn=$page&ps=12&order=desc")
        val resp = json.decodeFromString<BiliResp<BiliFollowingsData>>(text)
        if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
        return resp.data?.list.orEmpty()
    }

    suspend fun spaceVideos(mid: Long, page: Int = 1, size: Int = 5): List<VideoItem> {
        val params = linkedMapOf(
            "mid" to mid.toString(),
            "ps" to size.toString(),
            "pn" to page.toString(),
            "index" to "0",
            "order" to "pubdate"
        )
        val text = getJson("https://api.bilibili.com/x/space/wbi/arc/search?${signed(params)}")
        val resp = json.decodeFromString<BiliResp<BiliSpaceData>>(text)
        if (resp.code != 0) return emptyList()
        return resp.data?.list?.vlist.orEmpty().map {
            VideoItem(
                bvid = it.bvid,
                aid = it.aid,
                title = it.title,
                cover = normalizeUrl(it.pic),
                durationSec = parseDuration(it.length),
                views = it.play,
                danmakuCount = it.video_review,
                pubdate = it.pubdate
            )
        }
    }

    /** 关注动态：取前几个关注 UP 的最新投稿，按时间交错。失败的分支直接跳过。 */
    suspend fun followingFeed(limitUps: Int = 6, perUp: Int = 3): List<VideoItem> {
        val mid = BiliSession.account.value.mid
        if (mid == 0L) return emptyList()
        val ups = followings(mid).take(limitUps)
        val out = ArrayList<VideoItem>(ups.size * perUp)
        for (up in ups) {
            val videos = attempt { spaceVideos(up.mid, size = perUp) }.getOrDefault(emptyList())
            videos.forEach { v ->
                out += v.copy(
                    upName = up.uname,
                    upFace = normalizeUrl(up.face),
                    upMid = up.mid,
                    badges = v.badges + up.uname.take(6)
                )
            }
        }
        return out.distinctBy { it.bvid }.sortedByDescending { it.pubdate }
    }

    suspend fun popular(page: Int = 1): List<VideoItem> {
        val text = getJson("https://api.bilibili.com/x/web-interface/popular?ps=20&pn=$page")
        val resp = json.decodeFromString<BiliResp<BiliPopularData>>(text)
        if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
        return resp.data?.list.orEmpty().map { it.toItem() }
    }

    // ==================== 登录 ====================

    suspend fun qrGenerate(): QrTicket {
        val text = getJson("https://passport.bilibili.com/x/passport-login/web/qrcode/generate")
        val resp = json.decodeFromString<BiliResp<BiliQrData>>(text)
        val d = resp.data ?: throw BiliHttpException(resp.code, resp.message)
        return QrTicket(key = d.qrKey, url = d.url)
    }

    /**
     * 轮询扫码结果。成功时服务端通过 Set-Cookie 下发 SESSDATA/bili_jct/DedeUserID，
     * 这里立刻并入 [BiliSession]，并刷新 nav 拿到昵称头像。
     */
    suspend fun qrPoll(key: String): QrState {
        val (body, cookies) = getJsonWithCookies(
            "https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key=$key"
        )
        val resp = json.decodeFromString<BiliResp<BiliQrPollData>>(body)
        val d = resp.data
        if (d == null) {
            return if (resp.code == 0) QrState.Waiting else QrState.Expired(resp.message)
        }
        return when (d.code) {
            0 -> {
                if (cookies.isNotEmpty()) BiliSession.mergeCookies(cookies)
                val nav = runCatching { nav() }.getOrNull()
                val account = nav?.let {
                    BiliAccount(mid = it.mid, name = it.uname, face = normalizeUrl(it.face), isLogin = true, vip = it.vipStatus == 1)
                } ?: BiliAccount(isLogin = true)
                if (account.name.isNotEmpty()) {
                    BiliSession.updateProfile(account.mid, account.name, account.face, account.vip)
                }
                QrState.Success(account)
            }
            86101 -> QrState.Waiting
            86090 -> QrState.Scanned
            86038 -> QrState.Expired(d.message.ifBlank { "二维码已失效" })
            else -> QrState.Expired(d.message.ifBlank { "登录失败（${d.code}）" })
        }
    }

    suspend fun nav(): BiliNavData? {
        val text = getJson("https://api.bilibili.com/x/web-interface/nav")
        val resp = json.decodeFromString<BiliResp<BiliNavData>>(text)
        val data = resp.data ?: return null
        rememberKeys(data)
        if (data.isLogin) {
            BiliSession.updateProfile(data.mid, data.uname, normalizeUrl(data.face), data.vipStatus == 1)
        } else if (resp.code == -101 && BiliSession.isLogin()) {
            // 服务端明确说未登录：本机保存的 Cookie 已失效。继续显示「已登录」只会让
            // 点赞、投币、发弹幕全部以「请先登录」失败，所以这里如实退出。
            BiliSession.logout()
        }
        return data
    }

    // ==================== 互动 ====================

    /** 当前账号是否已点赞/投币/收藏该视频；未登录时返回全空状态。 */
    suspend fun relation(aid: Long): VideoRelation {
        if (!BiliSession.isLogin()) return VideoRelation()
        val text = getJson("https://api.bilibili.com/x/web-interface/archive/relation?aid=$aid")
        val resp = json.decodeFromString<BiliResp<BiliRelationData>>(text)
        if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
        val d = resp.data ?: return VideoRelation()
        return VideoRelation(liked = d.like, coins = d.coin, favorited = d.favorite)
    }

    /** 点赞 / 取消点赞。「已经赞过」「本来就没赞」这类重复操作按成功处理。 */
    suspend fun like(aid: Long, liked: Boolean = true): Boolean =
        action(
            "https://api.bilibili.com/x/web-interface/archive/like",
            mapOf("aid" to aid.toString(), "like" to if (liked) "1" else "2"),
            alsoOk = if (liked) setOf(65006) else setOf(65004)
        )

    suspend fun coin(aid: Long, count: Int = 1): Boolean =
        action("https://api.bilibili.com/x/web-interface/coin/add", mapOf(
            "aid" to aid.toString(), "multiply" to count.toString(), "select_like" to "1"
        ))

    /** 一键三连：点赞、投 2 个币（不够就少投）、收藏到默认收藏夹。 */
    suspend fun triple(aid: Long): TripleResult {
        val text = submit("https://api.bilibili.com/x/web-interface/archive/like/triple", mapOf("aid" to aid.toString()))
        val data = json.parseToJsonElement(text).jsonObject["data"] as? JsonObject
        fun flag(name: String) = data?.get(name)?.jsonPrimitive?.booleanOrNull == true
        return TripleResult(
            liked = flag("like"),
            coins = if (flag("coin")) data?.get("multiply")?.jsonPrimitive?.intOrNull ?: 0 else 0,
            favorited = flag("fav")
        )
    }

    /**
     * 收藏 / 取消收藏。接口要的是真实的收藏夹 id：收藏时放进默认收藏夹，
     * 取消时从所有包含该视频的收藏夹里移除。
     */
    suspend fun favorite(aid: Long, add: Boolean = true): Boolean {
        val folders = favoriteFolders(aid)
        val ids = if (add) {
            listOfNotNull((folders.firstOrNull { it.isDefault } ?: folders.firstOrNull())?.id)
        } else {
            folders.filter { it.favState == 1 }.map { it.id }
        }
        if (ids.isEmpty()) {
            if (!add) return true
            throw BiliHttpException(-404, tr("没有可用的收藏夹，请先在 B 站创建一个"))
        }
        return action("https://api.bilibili.com/x/v3/fav/resource/deal", mapOf(
            "rid" to aid.toString(),
            "type" to "2",
            (if (add) "add_media_ids" else "del_media_ids") to ids.joinToString(","),
            "platform" to "web"
        ))
    }

    private suspend fun favoriteFolders(aid: Long): List<BiliFavFolder> {
        val mid = BiliSession.account.value.mid.takeIf { it != 0L }
            ?: BiliSession.cookieValue("DedeUserID").toLongOrNull()
            ?: nav()?.mid?.takeIf { it != 0L }
            ?: throw BiliHttpException(-101, "请先登录 B 站账号")
        val text = getJson(
            "https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid=$mid&type=2&rid=$aid"
        )
        val resp = json.decodeFromString<BiliResp<BiliFavFolderList>>(text)
        if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
        return resp.data?.list.orEmpty()
    }

    /** UP 主名片：粉丝数和投稿数，不需要登录。 */
    suspend fun upCard(mid: Long): UpCard {
        val resp = json.decodeFromString<BiliResp<BiliCardData>>(
            getJson("https://api.bilibili.com/x/web-interface/card?mid=$mid")
        )
        if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
        val d = resp.data ?: throw BiliHttpException(-404, resp.message)
        return UpCard(followers = d.follower, videos = d.archiveCount)
    }

    /** 是否已关注该 UP（0 未关注，2/6 已关注）。 */
    suspend fun isFollowing(mid: Long): Boolean {
        if (!BiliSession.isLogin()) return false
        val (text, _) = getJsonWithCookies("https://api.bilibili.com/x/relation?fid=$mid")
        val obj = json.parseToJsonElement(text).jsonObject
        if (obj["code"]?.jsonPrimitive?.intOrNull != 0) return false
        val attr = obj["data"]?.jsonObject?.get("attribute")?.jsonPrimitive?.intOrNull ?: 0
        return attr == 2 || attr == 6
    }

    /** 关注 / 取关。 */
    suspend fun follow(mid: Long, follow: Boolean): Boolean =
        action("https://api.bilibili.com/x/relation/modify", mapOf(
            "fid" to mid.toString(),
            "act" to if (follow) "1" else "2",
            "re_src" to "11"
        ))

    internal suspend fun action(
        url: String,
        extra: Map<String, String>,
        alsoOk: Set<Int> = emptySet()
    ): Boolean {
        val csrf = requireCsrf()
        val body = FormBody.Builder().apply {
            extra.forEach { (k, v) -> add(k, v) }
            add("csrf", csrf)
        }.build()
        checkWriteResult(postForm(url, body), alsoOk)
        return true
    }

    /** 需要读返回内容的写接口（发评论）：成功时返回整段响应。 */
    internal suspend fun submit(url: String, extra: Map<String, String>): String {
        val csrf = requireCsrf()
        val body = FormBody.Builder().apply {
            extra.forEach { (k, v) -> add(k, v) }
            add("csrf", csrf)
        }.build()
        return postForm(url, body).also { checkWriteResult(it) }
    }

    /** 和 [submit] 一样，正文是 JSON。csrf 地址里也要带一份。 */
    internal suspend fun submitJson(url: String, body: JsonObject): String {
        val csrf = requireCsrf()
        val text = JsonObject(body + ("csrf" to JsonPrimitive(csrf))).toString()
        return postForm("$url?csrf=$csrf", text.toRequestBody("application/json".toMediaType())).also { checkWriteResult(it) }
    }

    /** 直播间的长连接；连上之后不受普通请求的时限管。 */
    internal fun openSocket(url: String, listener: WebSocketListener): WebSocket {
        val request = Request.Builder().url(url).header("User-Agent", USER_AGENT).header("Origin", "https://live.bilibili.com").build()
        return client.newWebSocket(request, listener)
    }

    /** 表单以外的写接口（传图片）。协程取消时请求也断开。 */
    internal suspend fun submitBody(url: String, body: BodyWithToken): String {
        val request = writeRequest(url).post(body(requireCsrf())).build()
        val text = client.newCall(request).await().use { response ->
            if (!response.isSuccessful) throw BiliHttpException(response.code, "HTTP ${response.code}")
            withContext(Dispatchers.IO) { response.body?.string().orEmpty() }
        }
        checkWriteResult(text)
        return text
    }

    /** 写接口必带的 csrf（bili_jct）。只导入了 SESSDATA 的登录态能看不能互动，要单独说清楚。 */
    private fun requireCsrf(): String {
        val csrf = BiliSession.csrf()
        if (csrf.isNotEmpty()) return csrf
        if (BiliSession.isLogin()) throw BiliHttpException(CODE_NO_CSRF, "缺少 bili_jct")
        throw BiliHttpException(-101, "请先登录 B 站账号")
    }

    /**
     * 写接口只关心 `code`/`message`，`data` 的形状每个接口都不一样（有的没有，有的是对象）。
     * 这里按 JSON 树读：曾经写成 `BiliResp<Any>`，而 `Any` 没有序列化器，
     * 结果是服务端已经成功，客户端却每次都抛异常并提示「请先登录」。
     */
    private fun checkWriteResult(text: String, alsoOk: Set<Int> = emptySet()) {
        val obj = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull()
            ?: throw BiliHttpException(-1, tr("B 站返回了无法识别的内容"))
        val code = obj["code"]?.jsonPrimitive?.intOrNull ?: -1
        if (code == 0 || code in alsoOk) return
        val message = obj["message"]?.jsonPrimitive?.contentOrNull.orEmpty()
        throw BiliHttpException(code, message.ifBlank { tr("操作失败（{code}）", "code" to code) })
    }

    /** 写操作前确保有 buvid3；拿不到也不拦着，让服务端自己决定。 */
    private suspend fun ensureDeviceCookie() {
        if (BiliSession.cookieValue("buvid3").isNotEmpty()) return
        if (BiliSession.deviceCookie().isNotEmpty()) return
        runCatching {
            val text = getJson("https://api.bilibili.com/x/frontend/finger/spi")
            val data = json.parseToJsonElement(text).jsonObject["data"]?.jsonObject
            val b3 = data?.get("b_3")?.jsonPrimitive?.contentOrNull.orEmpty()
            val b4 = data?.get("b_4")?.jsonPrimitive?.contentOrNull.orEmpty()
            if (b3.isNotEmpty()) {
                BiliSession.saveDeviceCookie(
                    if (b4.isNotEmpty()) "buvid3=$b3; buvid4=$b4" else "buvid3=$b3"
                )
            }
        }.onFailure { Log.w(TAG, "获取设备标识失败", it) }
    }

    // ==================== HTTP 基础设施 ====================

    internal suspend fun signed(params: Map<String, String>): String {
        val key = ensureMixinKey()
        return BiliSign.sign(params, key)
    }

    private suspend fun ensureMixinKey(): String {
        val cached = mixinKey
        val fresh = System.currentTimeMillis() - mixinKeyAt < 6 * 60 * 60 * 1000
        if (cached.isNotEmpty() && fresh) return cached
        val nav = nav() ?: throw BiliHttpException(-1, "无法获取签名密钥，请检查网络")
        rememberKeys(nav)
        return mixinKey
    }

    private fun rememberKeys(nav: BiliNavData) {
        val key = BiliSign.mixinKey(nav.wbiImg.imgUrl, nav.wbiImg.subUrl)
        if (key.isNotEmpty()) {
            mixinKey = key
            mixinKeyAt = System.currentTimeMillis()
        }
    }

    /** [withLogin] 为假时不带登录信息，给文件服务器上的公开内容用。 */
    internal suspend fun getJson(url: String, withLogin: Boolean = true): String = withContext(Dispatchers.IO) {
        val request = requestBuilder(url).apply { if (!withLogin) removeHeader("Cookie") }.get().build()
        client.newCall(request).execute().use { response ->
            val body = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                throw BiliHttpException(response.code, "HTTP ${response.code}")
            }
            body
        }
    }

    private suspend fun getJsonWithCookies(url: String): Pair<String, Map<String, String>> =
        withContext(Dispatchers.IO) {
            val request = requestBuilder(url).get().build()
            client.newCall(request).execute().use { response ->
                val body = response.body?.string().orEmpty()
                val cookies = response.headers("Set-Cookie").mapNotNull { raw ->
                    val pair = raw.substringBefore(';')
                    val name = pair.substringBefore('=', "")
                    val value = pair.substringAfter('=', "")
                    if (name.isEmpty()) null else name to value
                }.toMap()
                if (!response.isSuccessful) throw BiliHttpException(response.code, "HTTP ${response.code}")
                body to cookies
            }
        }

    /** 只取开头几个字节，看这个媒体地址能不能用。还有别的地址可换，不等太久。 */
    internal suspend fun probe(url: String): Boolean = withContext(Dispatchers.IO) {
        val request = requestBuilder(url).header("Range", "bytes=0-15").get().build()
        client.newBuilder().callTimeout(6, TimeUnit.SECONDS).build().newCall(request).execute().use { it.isSuccessful }
    }

    private suspend fun getBytes(url: String): ByteArray? = withContext(Dispatchers.IO) {
        val request = requestBuilder(url).get().build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) {
                Log.w(TAG, "HTTP ${response.code} $url")
                return@withContext null
            }
            response.body?.bytes()
        }
    }

    /** 写操作的请求头：登录信息加设备标识。 */
    private suspend fun writeRequest(url: String): Request.Builder {
        ensureDeviceCookie()
        val builder = requestBuilder(url)
        val login = BiliSession.cookieHeader()
        val device = BiliSession.deviceCookie()
        if (device.isNotEmpty() && BiliSession.cookieValue("buvid3").isEmpty()) {
            builder.header("Cookie", if (login.isEmpty()) device else "$login; $device")
        }
        return builder
    }

    private suspend fun postForm(url: String, body: RequestBody): String = withContext(Dispatchers.IO) {
        val request = writeRequest(url).post(body).build()
        client.newCall(request).execute().use { response ->
            val text = response.body?.string().orEmpty()
            if (!response.isSuccessful) throw BiliHttpException(response.code, "HTTP ${response.code}")
            text
        }
    }

    private fun requestBuilder(url: String): Request.Builder {
        val builder = Request.Builder()
            .url(url.toHttpUrl())
            .header("User-Agent", USER_AGENT)
            .header("Referer", "https://www.bilibili.com/")
            .header("Origin", "https://www.bilibili.com")
            .header("Accept", "application/json, text/plain, */*")
            .header("Accept-Language", "zh-CN,zh;q=0.9")
        val cookie = BiliSession.cookieHeader()
        if (cookie.isNotEmpty()) builder.header("Cookie", cookie)
        return builder
    }

    companion object {
        private const val TAG = "BiliClient"

        /** 本地错误码：已登录但 Cookie 里没有 bili_jct，写接口无法调用。 */
        const val CODE_NO_CSRF = -90001
        const val USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

        private fun defaultClient(): OkHttpClient = OkHttpClient.Builder().withModernRoots()
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(20, TimeUnit.SECONDS)
            .writeTimeout(20, TimeUnit.SECONDS)
            .callTimeout(30, TimeUnit.SECONDS)
            .followRedirects(true)
            .build()

        /** 图片地址统一成 https：接口里有的不带协议，有的是 `http://`。 */
        fun normalizeUrl(raw: String): String = when {
            raw.startsWith("//") -> "https:$raw"
            raw.startsWith("http://") && raw.substringAfter("//").substringBefore('/').substringBefore(':')
                .let { it.endsWith(".hdslb.com") || it.endsWith(".bilibili.com") } -> "https" + raw.removePrefix("http")
            else -> raw
        }

        /** HDR / 杜比视界 / 8K：需要对应屏幕和解码能力，普通手机放出来颜色发灰或卡顿，不提供。 */
        private val SKIPPED_QUALITIES = setOf(125, 126, 127)

        /**
         * 从 DASH 里选流：每个清晰度按 [VideoCodecs.PREFERENCE] 取本机能解的一条；
         * 有请求的清晰度就用它，否则用不超过它的最高一档，再没有就用最低档。音频取码率最高的一条。
         */
        internal fun pickDash(d: BiliPlayData, qn: Int, codecs: Set<Int>): PlaySource? {
            val dash = d.dash ?: return null
            val byQuality = dash.video
                .filter { it.id !in SKIPPED_QUALITIES && it.url.isNotEmpty() && it.codecid in codecs }
                .groupBy { it.id }
                .mapValues { (_, streams) ->
                    streams.minBy { VideoCodecs.PREFERENCE.indexOf(it.codecid).let { i -> if (i < 0) Int.MAX_VALUE else i } }
                }
            if (byQuality.isEmpty()) return null
            val qualities = byQuality.keys.sortedDescending()
            val chosen = qualities.firstOrNull { it == qn } ?: qualities.firstOrNull { it < qn } ?: qualities.last()
            val video = byQuality.getValue(chosen)
            val audio = dash.audio.filter { it.url.isNotEmpty() }.maxByOrNull { it.bandwidth }
            return PlaySource(
                url = normalizeUrl(video.url),
                backupUrl = video.backups.firstOrNull()?.let(::normalizeUrl).orEmpty(),
                quality = chosen,
                qualityLabel = labelFor(d, chosen),
                acceptQuality = qualities,
                acceptLabels = qualities.map { labelFor(d, it) },
                audioUrl = audio?.url?.let(::normalizeUrl).orEmpty(),
                audioBackupUrl = audio?.backups?.firstOrNull()?.let(::normalizeUrl).orEmpty(),
                codecId = video.codecid
            )
        }

        /** MP4 直链（fnval=1）：一个地址同时带音视频，B 站只给 360P/720P。 */
        internal fun pickDurl(d: BiliPlayData): PlaySource {
            val first = d.durl.firstOrNull() ?: throw BiliHttpException(-404, "无播放地址")
            val urls = steadyFirst(listOf(first.url) + first.backupUrl)
            return PlaySource(
                url = urls.firstOrNull().orEmpty(),
                backupUrl = urls.getOrNull(1).orEmpty(),
                quality = d.quality,
                qualityLabel = labelFor(d, d.quality),
                acceptQuality = d.acceptQuality,
                acceptLabels = d.acceptDescription
            )
        }

        private fun labelFor(d: BiliPlayData, qn: Int): String =
            d.acceptQuality.indexOf(qn)
                .takeIf { it >= 0 && it < d.acceptDescription.size }
                ?.let { d.acceptDescription[it] }
                ?.takeIf { it.isNotBlank() }
                ?: qualityLabel(qn)

        fun qualityLabel(qn: Int): String = when (qn) {
            127 -> "8K"
            126 -> "杜比视界"
            125 -> "HDR"
            120 -> "4K"
            116 -> "1080P60"
            112 -> "1080P+"
            80 -> "1080P"
            74 -> "720P60"
            64 -> "720P"
            32 -> "480P"
            16 -> "360P"
            else -> "${qn}P"
        }

        fun formatDuration(seconds: Int): String {
            if (seconds <= 0) return "00:00"
            val h = seconds / 3600
            val m = seconds % 3600 / 60
            val s = seconds % 60
            return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
        }

        /** 搜索接口的时长是 "4:36" / "1:02:36" 这种字符串。 */
        fun parseDuration(raw: String): Int {
            if (raw.isBlank()) return 0
            val parts = raw.split(':').mapNotNull { it.trim().toIntOrNull() }
            return when (parts.size) {
                3 -> parts[0] * 3600 + parts[1] * 60 + parts[2]
                2 -> parts[0] * 60 + parts[1]
                1 -> parts[0]
                else -> 0
            }
        }
    }
}

private fun BiliSearchVideo.toItem(): VideoItem {
    val clean = title.replace(Regex("<[^>]+>"), "").replace("&quot;", "\"")
    val badges = buildList {
        if (clean.contains("4K", ignoreCase = true)) add("4K")
        if (play >= 1_000_000) add("热门")
    }
    return VideoItem(
        bvid = bvid,
        aid = aid,
        title = clean,
        cover = BiliClient.normalizeUrl(pic),
        upName = author,
        upMid = mid,
        durationSec = BiliClient.parseDuration(duration),
        views = play,
        danmakuCount = videoReview,
        pubdate = pubdate,
        badges = badges
    )
}

private fun BiliRelatedData.toItem(): VideoItem = VideoItem(
    bvid = bvid,
    aid = aid,
    title = title,
    cover = BiliClient.normalizeUrl(pic),
    upName = owner.name,
    upFace = BiliClient.normalizeUrl(owner.face),
    upMid = owner.mid,
    durationSec = duration,
    views = stat.view,
    danmakuCount = stat.danmaku
)

class BiliHttpException(val code: Int, override val message: String) : Exception(message)
