package top.nekoh2o.player.data.stats

import java.io.File
import java.io.FileOutputStream
import java.util.Calendar
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerialName
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import top.nekoh2o.player.diagnostics.AppLog

/**
 * 听歌和看视频的记录，只存在这台设备上。
 *
 * 最近两个月一条一条地记在 `2026-12.log` 里，每次只在末尾加一行：写得少，断电最多坏最后一行，读的时候跳过去。
 * 再早的月份按天汇总成 `2026-10.json`，一年也就一两兆。同一个月两个都在时以汇总的为准（汇总完还没来得及删原来的）。
 */
class StatsStore(private val dir: File, private val now: () -> Long = System::currentTimeMillis) {
    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    /** 这个月已经写过名字的，不再重复写。 */
    private val named = HashMap<String, StatItem>()
    private var openMonth = ""

    @Serializable
    private data class Event(
        /** 开始的时间，秒。 */
        @SerialName("t") val at: Long,
        @SerialName("d") val seconds: Int,
        @SerialName("k") val key: String,
        @SerialName("p") val plays: Int = 0,
        @SerialName("f") val finished: Int = 0
    )

    @Serializable
    private data class Month(val items: List<StatItem>, val days: Map<String, Day>)

    /** 每首三个数：秒数、遍数、放完的遍数。 */
    @Serializable
    private data class Day(val i: Map<String, List<Int>>, val m: List<Int> = emptyList(), val v: List<Int> = emptyList())

    /** 从什么时候开始记的（毫秒）；还没有记录是 null。 */
    @get:Synchronized
    val since: Long? get() = runCatching { File(dir, SINCE).readText().trim().toLong() }.getOrNull()

    /** 从现在开始记。 */
    @Synchronized
    fun begin() {
        dir.mkdirs()
        File(dir, SINCE).let { if (!it.exists()) it.writeText(now().toString()) }
    }

    @Synchronized
    fun add(item: StatItem, startMs: Long, seconds: Int, plays: Int, finished: Int) {
        val month = monthOf(StatDates.of(startMs))
        // 时间被调回了很久以前：那个月已经汇总过，不再动它
        if (File(dir, "$month.json").exists()) return
        begin()
        val file = File(dir, "$month.log")
        if (month != openMonth) {
            named.clear()
            if (file.exists()) readLog(file, StatsData(named))
            openMonth = month
            runCatching { compact() }.onFailure { AppLog.warn("stats", "汇总旧记录没有成功", it) }
        }
        val text = StringBuilder()
        // 上次没写完整的一行后面要另起一行
        if (file.length() > 0 && !endsWithNewline(file)) text.append('\n')
        val known = named[item.key]
        // 补上的专辑不要被空的盖掉
        val named = if (item.album.isBlank() && known != null) item.copy(album = known.album) else item
        if (known != named) {
            text.append(json.encodeToString(StatItem.serializer(), named)).append('\n')
            this.named[item.key] = named
        }
        text.append(json.encodeToString(Event.serializer(), Event(startMs / 1000, seconds, item.key, plays, finished))).append('\n')
        FileOutputStream(file, true).use { it.write(text.toString().toByteArray()) }
    }

    /** 补上后来才知道的专辑、封面。 */
    @Synchronized
    fun describe(items: List<StatItem>) {
        val file = File(dir, "${monthOf(StatDates.of(now()))}.log")
        if (items.isEmpty() || !dir.exists()) return
        val start = if (file.length() > 0 && !endsWithNewline(file)) "\n" else ""
        FileOutputStream(file, true).use { out ->
            out.write((start + items.joinToString("") { json.encodeToString(StatItem.serializer(), it) + "\n" }).toByteArray())
        }
        items.forEach { if (it.key in named) named[it.key] = it }
    }

    /** [from] 到 [to] 这些天的记录，两头都算。 */
    @Synchronized
    fun read(from: Int = 0, to: Int = Int.MAX_VALUE): StatsData {
        val data = StatsData()
        for (month in months()) {
            val number = month.replace("-", "").toInt()
            // 后面的月份可能补了专辑，所以这个月一直读
            if (number < from / 100 || number > to / 100 && month != months().last()) continue
            readMonth(month, data)
        }
        data.days.keys.filter { it < from || it > to }.forEach(data.days::remove)
        return data
    }

    @Synchronized
    fun clear() {
        dir.listFiles()?.forEach { it.delete() }
        named.clear()
        openMonth = ""
    }

    fun size(): Long = dir.listFiles()?.sumOf { it.length() } ?: 0

    private fun months(): List<String> = dir.list().orEmpty()
        .filter { MONTH_FILE.matches(it) }.map { it.substringBefore('.') }.distinct().sorted()

    private fun readMonth(month: String, into: StatsData) {
        val saved = File(dir, "$month.json")
        if (saved.exists()) {
            val read = runCatching { json.decodeFromString(Month.serializer(), saved.readText()) }
                .onFailure { AppLog.warn("stats", "$month 的记录读不出来", it) }.getOrNull() ?: return
            read.items.forEach { into.items[it.key] = it }
            read.days.forEach { (date, day) ->
                val target = into.day(date.toIntOrNull() ?: return@forEach)
                day.i.forEach { (key, value) ->
                    target.items[key] = Tally(value.getOrElse(0) { 0 }, value.getOrElse(1) { 0 }, value.getOrElse(2) { 0 })
                }
                day.m.take(24).forEachIndexed { hour, seconds -> target.hours(StatKind.MUSIC)[hour] = seconds }
                day.v.take(24).forEachIndexed { hour, seconds -> target.hours(StatKind.VIDEO)[hour] = seconds }
            }
        } else readLog(File(dir, "$month.log"), into)
    }

    private fun readLog(file: File, into: StatsData) {
        val at = Calendar.getInstance()
        runCatching {
            file.forEachLine { line ->
                // 坏掉的行跳过去，别的照样算
                val entry = runCatching { json.parseToJsonElement(line) as? JsonObject }.getOrNull() ?: return@forEachLine
                if ("i" in entry) runCatching { json.decodeFromJsonElement(StatItem.serializer(), entry) }.getOrNull()?.let { into.items[it.key] = it }
                else {
                    fun number(name: String) = (entry[name] as? JsonPrimitive)?.longOrNull
                    val key = (entry["k"] as? JsonPrimitive)?.content ?: return@forEachLine
                    at.timeInMillis = (number("t") ?: return@forEachLine) * 1000
                    val seconds = number("d")?.toInt() ?: return@forEachLine
                    into.day(StatDates.of(at)).add(key, at.get(Calendar.HOUR_OF_DAY), seconds, number("p")?.toInt() ?: 0, number("f")?.toInt() ?: 0)
                }
            }
        }
    }

    /** 上个月以前的，一条一条的记录汇总成每天一份。 */
    private fun compact() {
        val keep = monthOf(StatDates.plusMonths(StatDates.of(now()) / 100 * 100 + 1, -1))
        for (month in months()) {
            val log = File(dir, "$month.log")
            if (month >= keep || !log.exists()) continue
            val saved = File(dir, "$month.json")
            if (!saved.exists()) {
                val data = StatsData().also { readLog(log, it) }
                val used = data.days.values.flatMapTo(HashSet()) { it.items.keys }
                val text = json.encodeToString(
                    Month.serializer(),
                    Month(data.items.values.filter { it.key in used }, data.days.entries.associate { (date, day) ->
                        date.toString() to Day(
                            day.items.mapValues { (_, tally) -> listOf(tally.seconds, tally.plays, tally.finished) },
                            day.hours(StatKind.MUSIC).toList(), day.hours(StatKind.VIDEO).toList()
                        )
                    })
                )
                val fresh = File(dir, "$month.tmp")
                FileOutputStream(fresh).use {
                    it.write(text.toByteArray())
                    it.fd.sync()
                }
                if (!fresh.renameTo(saved)) continue
            }
            log.delete()
        }
    }

    private fun endsWithNewline(file: File) =
        java.io.RandomAccessFile(file, "r").use { it.seek(file.length() - 1); it.read() == '\n'.code }

    private companion object {
        const val SINCE = "since"
        val MONTH_FILE = Regex("""\d{4}-\d{2}\.(log|json)""")
        fun monthOf(date: Int) = String.format(java.util.Locale.ROOT, "%04d-%02d", date / 10000, date / 100 % 100)
    }
}
