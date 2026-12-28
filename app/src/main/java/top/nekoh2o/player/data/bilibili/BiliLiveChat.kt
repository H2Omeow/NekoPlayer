package top.nekoh2o.player.data.bilibili

import android.util.Base64
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicLong
import java.util.zip.Inflater
import kotlin.random.Random
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import top.nekoh2o.player.data.attempt

// ==================== 数据包 ====================

/**
 * 直播弹幕的数据包：16 字节的头（大端：总长 4、头长 2、版本 2、操作 4、序号 4）加正文。
 * 版本 2 的正文是 zlib 压缩的，解开又是一串完整的包。
 */
object LivePacket {
    const val HEARTBEAT = 2
    const val HEARTBEAT_REPLY = 3
    const val MESSAGE = 5
    const val AUTH = 7
    const val AUTH_REPLY = 8

    private const val HEADER = 16
    /** 一个包解开后不会有这么大；超过的当坏数据，不能把内存吃光。 */
    private const val MAX_INFLATED = 8 * 1024 * 1024

    class Frame(val op: Int, val body: ByteArray)

    fun encode(op: Int, body: ByteArray = ByteArray(0)): ByteArray =
        ByteBuffer.allocate(HEADER + body.size)
            .putInt(HEADER + body.size).putShort(HEADER.toShort()).putShort(1).putInt(op).putInt(1).put(body)
            .array()

    /** 坏掉的包丢掉，前面解出来的照常用。 */
    fun decode(bytes: ByteArray): List<Frame> = ArrayList<Frame>().also { decode(bytes, it, 0) }

    private fun decode(bytes: ByteArray, out: MutableList<Frame>, depth: Int) {
        var at = 0
        while (at + HEADER <= bytes.size) {
            val header = ByteBuffer.wrap(bytes, at, HEADER)
            val total = header.getInt()
            val head = header.getShort().toInt()
            val version = header.getShort().toInt()
            val op = header.getInt()
            if (head < HEADER || total < head || total > bytes.size - at) return
            val body = bytes.copyOfRange(at + head, at + total)
            if (version == 2) {
                if (depth < 3) inflate(body)?.let { decode(it, out, depth + 1) }
            } else if (version != 3) {
                // 版本 3 是另一种压缩，进房时说好了不要
                out += Frame(op, body)
            }
            at += total
        }
    }

    private fun inflate(body: ByteArray): ByteArray? {
        val inflater = Inflater()
        return try {
            inflater.setInput(body)
            val out = ByteArrayOutputStream(body.size * 4)
            val buffer = ByteArray(8192)
            while (!inflater.finished()) {
                val n = inflater.inflate(buffer)
                if (n == 0) break
                out.write(buffer, 0, n)
                if (out.size() > MAX_INFLATED) return null
            }
            if (inflater.finished()) out.toByteArray() else null
        } catch (_: java.util.zip.DataFormatException) {
            null
        } finally {
            inflater.end()
        }
    }
}

// ==================== 消息 ====================

sealed interface LiveEvent {
    data class Danmaku(
        val uid: Long,
        val name: String,
        val text: String,
        val color: Int = 0xFFFFFF,
        val mode: Int = 1,
        val fontSize: Int = 25,
        /** 整条就是一张表情图时的地址。 */
        val emote: String = "",
        val admin: Boolean = false,
        val guardLevel: Int = 0
    ) : LiveEvent

    /** 醒目留言。 */
    data class SuperChat(
        val id: Long,
        val uid: Long,
        val name: String,
        val face: String,
        val price: Int,
        val text: String,
        /** 到什么时候不再置顶，秒。 */
        val endsAt: Long
    ) : LiveEvent

    data class SuperChatRemoved(val ids: List<Long>) : LiveEvent
    data class Gift(val name: String, val gift: String, val count: Int) : LiveEvent
    data class Enter(val name: String) : LiveEvent
    /** 开通大航海。 */
    data class Guard(val name: String, val gift: String) : LiveEvent
    data class Watched(val text: String) : LiveEvent
    data class Online(val count: Long) : LiveEvent
    data class Likes(val count: Long) : LiveEvent
    data class RoomChanged(val title: String, val parentArea: String, val area: String) : LiveEvent
    data object Started : LiveEvent
    /** 下播；[round] 是接着放轮播。 */
    data class Stopped(val round: Boolean) : LiveEvent
    /** 超管警告、切断。 */
    data class Notice(val text: String, val cut: Boolean) : LiveEvent
}

private val LiveJson = Json { ignoreUnknownKeys = true; isLenient = true }

internal fun superChat(data: JsonElement?): LiveEvent.SuperChat? {
    val id = data.long("id")
    if (id == 0L) return null
    return LiveEvent.SuperChat(
        id = id,
        uid = data.long("uid"),
        name = data.text("user_info", "uname"),
        face = BiliClient.normalizeUrl(data.text("user_info", "face")),
        price = data.int("price"),
        text = data.text("message"),
        endsAt = data.long("end_time")
    )
}

/** 一条消息；不认识或用不上的返回 null。 */
internal fun parseLiveMessage(body: String): LiveEvent? {
    val root = runCatching { LiveJson.parseToJsonElement(body) }.getOrNull() ?: return null
    val data = root.at("data")
    // 有时会在后面多带一截，如 DANMU_MSG:4:0:2:2:2:0
    return when (root.text("cmd").substringBefore(':')) {
        "DANMU_MSG" -> danmaku(root)
        "SUPER_CHAT_MESSAGE" -> superChat(data)
        "SUPER_CHAT_MESSAGE_DELETE" -> LiveEvent.SuperChatRemoved(data.list("ids").map { it.long() })
        "SEND_GIFT" -> LiveEvent.Gift(data.text("uname"), data.text("giftName"), data.int("num").coerceAtLeast(1))
        "SEND_GIFT_V2" -> proto(data)?.let { gift ->
            val info = gift.message(10)
            LiveEvent.Gift(gift.text(2), info?.text(2).orEmpty(), (info?.number(3) ?: 1).toInt().coerceAtLeast(1))
        }?.takeIf { it.gift.isNotEmpty() }
        "INTERACT_WORD" -> if (data.int("msg_type") == 1) LiveEvent.Enter(data.text("uname")) else null
        "INTERACT_WORD_V2" -> proto(data)?.let { if (it.number(5) == 1L) LiveEvent.Enter(it.text(2)) else null }
        "GUARD_BUY" -> LiveEvent.Guard(data.text("username"), data.text("gift_name"))
        "WATCHED_CHANGE" -> LiveEvent.Watched(data.text("text_large"))
        "ONLINE_RANK_COUNT" -> LiveEvent.Online(data.long("online_count").takeIf { it > 0 } ?: data.long("count"))
        "LIKE_INFO_V3_UPDATE" -> LiveEvent.Likes(data.long("click_count"))
        "ROOM_CHANGE" -> LiveEvent.RoomChanged(data.text("title"), data.text("parent_area_name"), data.text("area_name"))
        "LIVE" -> LiveEvent.Started
        "PREPARING" -> LiveEvent.Stopped(root.int("round") == 1)
        "WARNING" -> LiveEvent.Notice(root.text("msg"), cut = false)
        "CUT_OFF" -> LiveEvent.Notice(root.text("msg"), cut = true)
        else -> null
    }.takeIf { it !is LiveEvent.Enter || it.name.isNotEmpty() }
}

private fun danmaku(root: JsonElement): LiveEvent.Danmaku? {
    val info = root.list("info")
    val style = info.getOrNull(0) as? JsonArray ?: return null
    val user = info.getOrNull(2) as? JsonArray
    val text = (info.getOrNull(1) as? JsonPrimitive).text()
    if (text.isBlank()) return null
    return LiveEvent.Danmaku(
        uid = user?.getOrNull(0).long(),
        name = user?.getOrNull(1).text(),
        text = text,
        color = style.getOrNull(3).int() and 0xFFFFFF,
        mode = style.getOrNull(1).int().let { if (it in 1..6) it else 1 },
        fontSize = style.getOrNull(2).int().let { if (it > 0) it else 25 },
        emote = BiliClient.normalizeUrl(style.getOrNull(13).text("url")),
        admin = user?.getOrNull(2).int() == 1,
        guardLevel = info.getOrNull(7).int()
    )
}

private fun proto(data: JsonElement?): ProtoFields? =
    runCatching { ProtoFields.parse(Base64.decode(data.text("pb"), Base64.DEFAULT)) }.getOrNull()

/** 只取要用的几个字段，每个编号留第一次出现的。 */
internal class ProtoFields private constructor(private val numbers: Map<Int, Long>, private val blocks: Map<Int, ByteArray>) {
    fun number(field: Int): Long = numbers[field] ?: 0
    fun text(field: Int): String = blocks[field]?.toString(Charsets.UTF_8).orEmpty()
    fun message(field: Int): ProtoFields? = blocks[field]?.let(::parse)

    companion object {
        fun parse(bytes: ByteArray): ProtoFields {
            val numbers = HashMap<Int, Long>()
            val blocks = HashMap<Int, ByteArray>()
            var at = 0
            fun varint(): Long {
                var value = 0L
                var shift = 0
                while (at < bytes.size && shift < 64) {
                    val b = bytes[at++].toInt()
                    value = value or ((b and 0x7F).toLong() shl shift)
                    if (b and 0x80 == 0) break
                    shift += 7
                }
                return value
            }
            while (at < bytes.size) {
                val tag = varint()
                val field = (tag ushr 3).toInt()
                when ((tag and 7).toInt()) {
                    0 -> varint().let { if (field !in numbers) numbers[field] = it }
                    1 -> at += 8
                    2 -> {
                        val size = varint()
                        if (size < 0 || size > bytes.size - at) break
                        if (field !in blocks) blocks[field] = bytes.copyOfRange(at, at + size.toInt())
                        at += size.toInt()
                    }
                    5 -> at += 4
                    else -> break
                }
            }
            return ProtoFields(numbers, blocks)
        }
    }
}

// ==================== 长连接 ====================

/**
 * 直播间的消息长连接：进房、心跳、断了自己重连。
 * 解包在网络线程里做；攒 [FLUSH_MS] 一批再交给 [onEvents]，弹幕再密界面也只跟着刷新几次。
 */
class LiveChat(
    private val scope: CoroutineScope,
    private val roomId: Long,
    private val server: suspend () -> LiveChatServer,
    private val connect: (String, WebSocketListener) -> WebSocket,
    private val onConnected: (Boolean) -> Unit,
    private val onEvents: (List<LiveEvent>) -> Unit,
    private val heartbeatMs: Long = 30_000,
    private val silenceMs: Long = 70_000
) {
    private val pending = ArrayDeque<LiveEvent>()
    private var job: Job? = null

    fun start() {
        if (job?.isActive == true) return
        job = scope.launch {
            launch {
                while (isActive) {
                    delay(FLUSH_MS)
                    val batch = synchronized(pending) { pending.toList().also { pending.clear() } }
                    if (batch.isNotEmpty()) onEvents(batch)
                }
            }
            var failures = 0
            while (isActive) {
                val target = attempt { server() }.getOrNull()
                for (url in target?.urls.orEmpty()) {
                    val entered = stay(url, target!!)
                    onConnected(false)
                    if (entered) failures = 0 else failures++
                    // 进去过又断的，重新问一次地址和口令再连
                    if (entered) break
                    delay(500)
                }
                if (target == null || target.urls.isEmpty()) failures++
                delay(retryDelay(failures) + Random.nextLong(500))
            }
        }
    }

    fun stop() {
        job?.cancel()
        job = null
        synchronized(pending) { pending.clear() }
    }

    /** 连上 [url] 并一直待到断开；返回有没有进过房间。 */
    private suspend fun stay(url: String, target: LiveChatServer): Boolean = withContext(Dispatchers.Default) {
        val closed = CompletableDeferred<Unit>()
        val entered = CompletableDeferred<Boolean>()
        // 单调时钟：改手机时间不能让连接断掉
        val heardAt = AtomicLong(System.nanoTime())
        val socket = connect(url, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                webSocket.send(LivePacket.encode(LivePacket.AUTH, authBody(target)).toByteString())
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                heardAt.set(System.nanoTime())
                for (frame in LivePacket.decode(bytes.toByteArray())) when (frame.op) {
                    LivePacket.AUTH_REPLY -> {
                        val ok = runCatching { LiveJson.parseToJsonElement(frame.body.toString(Charsets.UTF_8)).int("code") }.getOrDefault(-1) == 0
                        entered.complete(ok)
                        if (!ok) webSocket.cancel()
                    }
                    LivePacket.MESSAGE -> parseLiveMessage(frame.body.toString(Charsets.UTF_8))?.let(::queue)
                }
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null); closed.complete(Unit) }
            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { closed.complete(Unit) }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { closed.complete(Unit) }
        })
        val beat = launch {
            // 进不去房间的话不用一直等
            launch { delay(15_000); if (!entered.isCompleted) socket.cancel() }
            if (!entered.await()) return@launch
            withContext(scope.coroutineContext) { onConnected(true) }
            while (isActive) {
                socket.send(LivePacket.encode(LivePacket.HEARTBEAT).toByteString())
                delay(heartbeatMs)
                // 心跳都有回应，这么久没声音就是断了
                if (System.nanoTime() - heardAt.get() > silenceMs * 1_000_000) socket.cancel()
            }
        }
        try {
            closed.await()
            entered.isCompleted && entered.await()
        } finally {
            socket.cancel()
            entered.complete(false)
            beat.cancelAndJoin()
        }
    }

    private fun authBody(target: LiveChatServer): ByteArray = buildJsonObject {
        put("uid", target.uid)
        put("roomid", roomId)
        put("protover", 2)
        put("platform", "web")
        put("type", 2)
        put("key", target.token)
        if (target.buvid.isNotEmpty()) put("buvid", target.buvid)
    }.toString().toByteArray()

    internal fun queue(event: LiveEvent) = synchronized(pending) {
        if (pending.size >= MAX_PENDING) {
            // 挤不下时先丢进场和礼物，弹幕也只留最新的
            val at = pending.indexOfFirst { it is LiveEvent.Enter || it is LiveEvent.Gift }
            if (at >= 0) pending.removeAt(at) else pending.removeAt(pending.indexOfFirst { it is LiveEvent.Danmaku }.coerceAtLeast(0))
        }
        pending.addLast(event)
    }

    companion object {
        internal const val FLUSH_MS = 200L
        internal const val MAX_PENDING = 200

        /** 第一次断开马上重连，之后越等越久，最多半分钟。 */
        internal fun retryDelay(failures: Int): Long = if (failures <= 0) 500 else minOf(30_000L, 1000L shl minOf(failures, 5))
    }
}
