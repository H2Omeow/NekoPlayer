package top.nekoh2o.player.recognize

import java.io.IOException
import java.io.InterruptedIOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.max
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import top.nekoh2o.player.data.bilibili.await
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 认出来的一首歌。 */
@Serializable
data class RecognizedSong(val title: String, val artist: String = "", val artwork: String = "", val at: Long = 0) {
    /** 拿去搜歌的词。 */
    val query: String get() = listOf(withoutBrackets(title), artist).filter { it.isNotEmpty() }.joinToString(" ")

    fun sameSong(other: RecognizedSong) = title == other.title && artist == other.artist
}

/** [busy]：问得太勤被拒绝了，接着问也没用。 */
internal class RecognizeException(message: String, val busy: Boolean = false) : IOException(message)

/** 拿声纹去问 Shazam 是哪首歌。只发声纹，不发录音；每次的编号都重新随机，对不上是谁。 */
internal class SongRecognizer(
    private val now: () -> Long = System::currentTimeMillis,
    /** 发出去，拿回状态码和内容。 */
    private val send: suspend (address: HttpUrl, language: String, body: String) -> Pair<Int, String> = ::post
) {
    /** 没有这首歌返回 null。 */
    suspend fun ask(print: SongFingerprint): RecognizedSong? {
        val language = when (NekoI18n.activeLanguageTag()) {
            "en" -> "en-US"
            "ja" -> "ja-JP"
            "zh-TW" -> "zh-TW"
            else -> "zh-CN"
        }
        fun id() = UUID.randomUUID().toString().uppercase()
        val address = HttpUrl.Builder().scheme("https").host("amp.shazam.com")
            .addPathSegments("discovery/v5/$language/${language.substringAfter('-')}/web/-/tag/${id()}/${id()}")
        for ((name, value) in listOf(
            "sync" to "true", "webv3" to "true", "sampling" to "true", "connected" to "", "shazamapiversion" to "v3",
            "sharehub" to "true", "hubv5minorversion" to "v5.1", "hidelb" to "true", "video" to "v3"
        )) address.addQueryParameter(name, value)
        val length = print.milliseconds
        val body = buildJsonObject {
            put("timezone", "Asia/Shanghai")
            putJsonObject("signature") {
                put("uri", print.uri)
                put("samplems", length)
            }
            put("timestamp", now())
            putJsonObject("context") {}
            putJsonObject("geolocation") {}
        }
        val (status, answer) = try {
            send(address.build(), language, body.toString())
        } catch (_: InterruptedIOException) {
            throw RecognizeException(tr("识别服务没有回应，再试一次"))
        } catch (_: IOException) {
            throw RecognizeException(tr("连不上识别服务，检查一下网络"))
        }
        if (status == 429) throw RecognizeException(tr("识别得太频繁了，过一分钟再试"), busy = true)
        val found = if (status != 200) null else runCatching { Json.parseToJsonElement(answer) as? JsonObject }.getOrNull()
        return parse(found ?: throw RecognizeException(tr("识别服务出错了（{code}）", "code" to status)), now(), length)
    }

    companion object {
        /** [milliseconds] 是这次问的声纹有多长。 */
        fun parse(answer: JsonObject, at: Long, milliseconds: Int): RecognizedSong? {
            val track = answer["track"] as? JsonObject ?: return null
            val title = track.text("title").trim()
            if (title.isEmpty() || !steady(answer["matches"], milliseconds)) return null
            val artwork = (track["images"] as? JsonObject)?.text("coverart").orEmpty()
            return RecognizedSong(title, track.text("subtitle").trim(), artwork.takeIf { it.startsWith("https://") }.orEmpty(), at)
        }

        /**
         * 同一首歌放快放慢时，节奏和音高会差一样多；两个对不上的多半是碰巧像，当成没认出来。
         * 听得越久量得越准，界线也越严：实测 4 秒时认对的最多差 0.0044，12 秒时认错的最少差 0.0031。
         */
        private fun steady(matches: JsonElement?, milliseconds: Int): Boolean {
            val found = (matches as? JsonArray)?.filterIsInstance<JsonObject>().orEmpty()
            return found.isEmpty() || found.any {
                val time = (it["timeskew"] as? JsonPrimitive)?.doubleOrNull
                val pitch = (it["frequencyskew"] as? JsonPrimitive)?.doubleOrNull
                time == null || pitch == null || abs(time - pitch) * milliseconds < 25
            }
        }

        private fun JsonObject.text(key: String) = (this[key] as? JsonPrimitive)?.contentOrNull.orEmpty()
    }
}

private val client by lazy {
    OkHttpClient.Builder().withModernRoots().connectTimeout(8, TimeUnit.SECONDS).callTimeout(12, TimeUnit.SECONDS).build()
}

private suspend fun post(address: HttpUrl, language: String, body: String): Pair<Int, String> = withContext(Dispatchers.IO) {
    val request = Request.Builder().url(address).header("User-Agent", "NekoPlayer-Android")
        .header("Accept-Language", language).post(body.toRequestBody("application/json".toMediaType())).build()
    client.newCall(request).await().use { it.code to it.body?.string().orEmpty() }
}

/** 在搜到的歌里挑出认出来的那一首；都不像就返回 null，免得放错。 */
internal fun closestSong(songs: List<Song>, wanted: RecognizedSong): Song? {
    var best: Song? = null
    var highest = 0.0
    for (song in songs) {
        val title = likeness(song.nm, wanted.title)
        val artist = likeness(song.ar, wanted.artist)
        // 歌手对不上的是翻唱或者重名；一边写的是外文名没法比时，歌名一样就算
        if (title < 0.6 || artist == 0.0 && (title < 1 || CJK.containsMatchIn(song.ar) == CJK.containsMatchIn(wanted.artist))) continue
        val score = title * 2 + artist
        if (score > highest) {
            highest = score
            best = song
        }
    }
    return best
}

/** 两段名字有多像，0 到 1。大小写、标点、括号里的补充都不算；中文按字比，外文按词比。 */
internal fun likeness(a: String, b: String): Double {
    val first = words(a)
    val second = words(b)
    if (first.isEmpty() || second.isEmpty()) return 0.0
    val left = second.toMutableList()
    return first.count(left::remove).toDouble() / max(first.size, second.size)
}

private const val HAN = "\\u3040-\\u30ff\\u3400-\\u9fff\\uf900-\\ufaff"
private val CJK = Regex("[$HAN]")

/** 汉字和假名一个字算一个词，别的文字连着的算一个词。 */
private val WORD = Regex("[$HAN]|(?:(?![$HAN])[\\p{L}\\p{M}\\p{N}])+")
private val BRACKETS = Regex("""\([^)]*\)|（[^）]*）|\[[^\]]*]|【[^】]*】""")

private fun words(text: String): List<String> = WORD.findAll(withoutBrackets(text).lowercase()).map { it.value }.toList()

private fun withoutBrackets(text: String): String =
    text.replace(BRACKETS, " ").replace(Regex("\\s+"), " ").trim().ifEmpty { text.trim() }
