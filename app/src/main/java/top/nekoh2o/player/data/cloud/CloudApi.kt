package top.nekoh2o.player.data.cloud

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import top.nekoh2o.player.data.net.CookieStore
import java.util.concurrent.TimeUnit

/**
 * 云存储 / 赞赏 / 森空岛绑定接口。
 *
 * 所有请求都打到 player.nekoh2o.top，由 ApiFactory 同源的 Bearer token 鉴权；
 * 对象直传地址是雨云 ROS 域名，不带 token。
 */
object CloudApi {
    private const val BASE = "https://player.nekoh2o.top"
    private const val ACCOUNT = "https://account.nekoh2o.top"
    private const val PLAYER_HOST = "player.nekoh2o.top"

    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    private val client: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(30, TimeUnit.SECONDS)
            .addInterceptor { chain ->
                val req = chain.request()
                val token = CookieStore.appTokenValue()
                val authorized = req.url.host == PLAYER_HOST || req.url.host == "account.nekoh2o.top"
                if (authorized && token.isNotEmpty()) {
                    chain.proceed(req.newBuilder().header("Authorization", "Bearer $token").build())
                } else {
                    chain.proceed(req)
                }
            }
            .build()
    }

    class CloudException(
        val code: Int,
        override val message: String,
        val needSkland: Boolean = false,
        /** 额度不够时是 five（5 小时）、week（每周）或 site（本站本月），其余为空。 */
        val quotaReason: String = "",
        val resetAt: Long = 0
    ) : Exception(message)

    private suspend fun execute(request: Request): JsonObject = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        client.newCall(request).execute().use { res ->
            val text = res.body?.string().orEmpty()
            if (text.isBlank()) {
                if (!res.isSuccessful) throw CloudException(res.code, "HTTP ${res.code}")
                return@use JsonObject(emptyMap())
            }
            val root = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull()
                ?: throw CloudException(res.code, text.take(160))
            val code = root["code"]?.jsonPrimitive?.content?.toIntOrNull() ?: 0
            if (!res.isSuccessful || code != 0) {
                val need = root["needSkland"]?.jsonPrimitive?.content?.toBoolean() ?: false
                throw CloudException(if (code != 0) code else res.code, root["msg"]?.jsonPrimitive?.content ?: "请求失败", need, if (res.code == 429) root.text("reason") else "", root.long("resetAt"))
            }
            root["data"]?.let { if (it is JsonObject) return@use it }
            root
        }
    }

    data class RegisterCode(val code: String, val expiresIn: Int)

    /** 领取一次性注册码，账户中心注册时要填。 */
    suspend fun registerCode(): RegisterCode {
        val data = execute(
            Request.Builder().url("$ACCOUNT/api/register-code")
                .post("{}".toRequestBody("application/json".toMediaType()))
                .build()
        )
        val code = data["code"]?.jsonPrimitive?.content.orEmpty()
        if (code.length < 8) throw CloudException(502, "bad register code")
        return RegisterCode(code, data["expiresIn"]?.jsonPrimitive?.content?.toIntOrNull() ?: 600)
    }

    private fun get(path: String): Request =
        Request.Builder().url(BASE + path).get().build()

    private fun postJson(path: String, body: JsonObject): Request =
        Request.Builder().url(BASE + path)
            .post(body.toString().toRequestBody("application/json".toMediaType()))
            .build()

    private fun postEmpty(path: String): Request = postJson(path, JsonObject(emptyMap()))

    /** 服务器还没升级到新额度规则时 [state] 为空。 */
    class FileList(val files: List<CloudFile>, val state: CloudState?)

    suspend fun files(): FileList {
        val root = execute(get("/files"))
        return FileList(root["data"].objects().map(::CloudFile), (root["state"] as? JsonObject)?.let(::CloudState))
    }

    suspend fun state(): CloudState = CloudState(execute(get("/cloud/state")))

    /** 预支 [count] 份 5 小时额度。 */
    suspend fun borrow(count: Int): CloudState =
        CloudState(execute(postJson("/cloud/borrow", buildJsonObject { put("count", count) })))

    /** [kind] 是 five 或 week。 */
    suspend fun useCard(kind: String): CloudState = CloudState(execute(postEmpty("/cloud/cards/$kind/use")))

    suspend fun checkIn(): CloudState = CloudState(execute(postEmpty("/cloud/checkin")))

    /** 上报又听了几秒歌；返回今天是不是已经听够。 */
    suspend fun listen(seconds: Int): Boolean =
        execute(postJson("/cloud/listen", buildJsonObject { put("seconds", seconds) })).let { it.int("need") in 1..it.int("seconds") }

    /** 返回 card、later 或空。 */
    suspend fun mark(kind: String): String = execute(postJson("/cloud/mark", buildJsonObject { put("kind", kind) })).text("gift")

    suspend fun enterInvite(code: String): CloudState =
        CloudState(execute(postJson("/cloud/invite", buildJsonObject { put("code", code) })))

    suspend fun rename(fileId: String, name: String) {
        val body = buildJsonObject { put("name", name) }.toString().toRequestBody("application/json".toMediaType())
        execute(Request.Builder().url("$BASE/files/$fileId").patch(body).build())
    }

    suspend fun shares(): List<CloudShare> = execute(get("/shares"))["data"].objects().map {
        CloudShare(
            it.text("token"), it.text("name"), it.text("mode") == "direct", BASE + it.text("path"),
            it.int("downloads"), it.int("maxDownloads"), it.long("expiresAt")
        )
    }

    suspend fun revokeShare(token: String) {
        execute(Request.Builder().url("$BASE/shares/$token").delete().build())
    }

    suspend fun shared(token: String): SharedCloudFile =
        execute(get("/cloud/shared/$token")).let { SharedCloudFile(token, it.text("name"), it.long("size")) }

    /** 要一段下载许可。自己的文件传 [fileId]，别人的分享传 [shareToken]。 */
    suspend fun chunk(fileId: String?, shareToken: String?, offset: Long): CloudChunk {
        val path = if (shareToken == null) "/files/$fileId/chunk" else "/cloud/shared/$shareToken/chunk"
        val data = execute(postJson(path, buildJsonObject { put("offset", offset) }))
        return CloudChunk(data.text("url"), data.text("range"), data.long("start"), data.long("end"))
    }

    /** 除免费以外的档位。 */
    suspend fun pricing(): List<CloudTier> = execute(get("/pricing")).child("tiers").entries
        .filter { it.key != "free" }.mapNotNull { (id, value) -> (value as? JsonObject)?.let { CloudTier(id, it) } }

    suspend fun myOrders(): List<CloudOrder> = execute(get("/orders/mine"))["data"].objects().map {
        CloudOrder(
            it.text("id"), it.text("tier"), it.int("months"), it.text("amount"), it.text("status"),
            it.long("created_at"), it.text("receipt_key").isNotEmpty(), it.text("reject_reason")
        )
    }

    suspend fun notifications(): Pair<List<CloudNotice>, Int> {
        val root = execute(get("/notifications"))
        return root["data"].objects().map {
            CloudNotice(it.text("title"), it.text("body"), it.long("created_at"), it.long("read_at") > 0)
        } to root.int("unread")
    }

    suspend fun markNotificationsRead() {
        execute(postEmpty("/notifications/read"))
    }

    /** 小文件：返回会话编号和直传链接。 */
    suspend fun uploadUrl(name: String, size: Long, category: String): Pair<String, String> =
        execute(postJson("/files/upload-url", fileBody(name, size, category))).let { it.text("fileId") to it.text("uploadUrl") }

    suspend fun complete(fileId: String) {
        execute(postJson("/files/complete", buildJsonObject { put("fileId", fileId) }))
    }

    class Multipart(val fileId: String, val partSize: Int, val partCount: Int)

    /** 大文件：建一个分片上传会话，服务器保留 24 小时。 */
    suspend fun createMultipart(name: String, size: Long, category: String): Multipart =
        execute(postJson("/files/multipart", fileBody(name, size, category)))
            .let { Multipart(it.text("fileId"), it.int("partSize"), it.int("partCount")) }

    private fun fileBody(name: String, size: Long, category: String) = buildJsonObject {
        put("name", name); put("size", size); put("category", category)
    }

    suspend fun partUrl(fileId: String, index: Int): String = execute(get("/files/multipart/$fileId/part/$index")).text("url")

    suspend fun completeMultipart(fileId: String, etags: List<String>) {
        execute(postJson("/files/multipart/$fileId/complete", buildJsonObject {
            put("parts", buildJsonArray {
                etags.forEachIndexed { index, etag -> add(buildJsonObject { put("partNumber", index + 1); put("etag", etag) }) }
            })
        }))
    }

    suspend fun abortMultipart(fileId: String) {
        runCatching { execute(postJson("/files/multipart/$fileId/abort", buildJsonObject {})) }
    }

    suspend fun delete(fileId: String): JsonObject = execute(
        Request.Builder().url(BASE + "/files/" + fileId).delete().build()
    )

    /** 生成分享链接。[direct] 为真时是免登录的直接文件链接，流量算分享者的。 */
    suspend fun share(fileId: String, direct: Boolean, days: Int, maxDownloads: Int): String {
        val data = execute(postJson("/files/$fileId/share", buildJsonObject {
            put("mode", if (direct) "direct" else "page"); put("expiresDays", days); put("maxDownloads", maxDownloads)
        }))
        return BASE + data.text("path").ifEmpty { "/s/" + data.text("token") }
    }

    /** 下单，返回订单号。 */
    suspend fun createOrder(tier: String, months: Int): String =
        execute(postJson("/orders", buildJsonObject { put("tier", tier); put("months", months) })).text("id")

    suspend fun uploadReceipt(orderId: String, bytes: ByteArray, mime: String): JsonObject = execute(
        Request.Builder().url(BASE + "/orders/$orderId/receipt")
            .post(bytes.toRequestBody(mime.toMediaType()))
            .build()
    )

    // ---------- 森空岛扫码绑定 ----------
    suspend fun sklandStart(): JsonObject = execute(
        Request.Builder().url("$ACCOUNT/auth/skland/start")
            .post("{}".toRequestBody("application/json".toMediaType())).build()
    )

    suspend fun sklandPoll(sid: String): JsonObject =
        execute(Request.Builder().url("$ACCOUNT/auth/skland/poll?sid=$sid").get().build())

    suspend fun sklandSmsSend(phone: String): JsonObject = execute(
        Request.Builder().url("$ACCOUNT/auth/skland/sms/send")
            .post(JsonObject(mapOf("phone" to JsonPrimitive(phone))).toString().toRequestBody("application/json".toMediaType()))
            .build()
    )

    suspend fun sklandSmsVerify(phone: String, code: String): JsonObject = execute(
        Request.Builder().url("$ACCOUNT/auth/skland/sms/verify")
            .post(
                JsonObject(
                    mapOf("phone" to JsonPrimitive(phone), "code" to JsonPrimitive(code))
                ).toString().toRequestBody("application/json".toMediaType())
            )
            .build()
    )

    suspend fun sklandWebToken(token: String): JsonObject = execute(
        Request.Builder().url("$ACCOUNT/auth/skland/token")
            .post(
                JsonObject(mapOf("token" to JsonPrimitive(token)))
                    .toString().toRequestBody("application/json".toMediaType())
            )
            .build()
    )

    suspend fun sklandPasswordVerify(phone: String, password: String): JsonObject = execute(
        Request.Builder().url("$ACCOUNT/auth/skland/password/verify")
            .post(
                JsonObject(
                    mapOf("phone" to JsonPrimitive(phone), "password" to JsonPrimitive(password))
                ).toString().toRequestBody("application/json".toMediaType())
            )
            .build()
    )

    // ---------- 对象存储直传直下 ----------

    fun putBytes(url: String, bytes: ByteArray): String {
        val request = Request.Builder().url(url).put(bytes.toRequestBody("application/octet-stream".toMediaType())).build()
        client.newCall(request).execute().use { res ->
            if (!res.isSuccessful) throw CloudException(res.code, "上传失败 HTTP ${res.code}")
            return res.header("ETag").orEmpty().trim()
        }
    }

    /** 取一段文件，边收边交给 [onBytes]；收到的不完整时抛 IOException。 */
    fun fetch(chunk: CloudChunk, onBytes: (ByteArray, Int) -> Unit) {
        val request = Request.Builder().url(chunk.url)
            .header("Range", chunk.range).header("Accept-Encoding", "identity").build()
        client.newCall(request).execute().use { res ->
            if (res.code != 206) throw CloudException(res.code, "下载失败 HTTP ${res.code}")
            val input = res.body?.byteStream() ?: throw java.io.IOException("empty body")
            val buffer = ByteArray(1 shl 16)
            var left = chunk.end - chunk.start + 1
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                left -= n
                if (left < 0) throw CloudException(500, "响应格式异常")
                onBytes(buffer, n)
            }
            if (left != 0L) throw java.io.IOException("incomplete chunk")
        }
    }
}
