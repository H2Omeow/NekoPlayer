package top.nekoh2o.player.data.bilibili

import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer

/**
 * 把 B 站分开的画面和声音合成一个 mp4，不重新编码。
 *
 * 两个文件都是分片 mp4（moov 后面跟着一段段 moof + mdat），各有一条轨道。
 * 合并就是把两条轨道的说明写进同一个 moov，再按时间先后交替抄过来；
 * 每段里的偏移都是从自己的 moof 算起的，抄到哪里都不用改。
 *
 * 桌面端 `lib/video/mp4_merge.dart` 是同一套做法，改一边要一起改。
 */
object Mp4Merge {
    class FormatException(message: String) : IOException(message)

    /** [copied] 收到已经写出的字节数；在里面抛异常就能中途停下。 */
    fun merge(video: File, audio: File, output: OutputStream, copied: (Long) -> Unit = {}) {
        Source(video, 1).use { picture ->
            Source(audio, 2).use { sound ->
                var written = 0L
                val out = { bytes: ByteArray, size: Int -> output.write(bytes, 0, size); written += size; copied(written) }
                picture.fileType.let { out(it, it.size) }
                headers(picture, sound).let { out(it, it.size) }
                var sequence = 1
                var v = 0
                var a = 0
                while (v < picture.fragments.size || a < sound.fragments.size) {
                    val takePicture = a >= sound.fragments.size ||
                        v < picture.fragments.size && picture.fragments[v].time <= sound.fragments[a].time
                    if (takePicture) picture.copy(picture.fragments[v++], sequence++, out)
                    else sound.copy(sound.fragments[a++], sequence++, out)
                }
            }
        }
    }

    private class Box(val type: String, val start: Long, val header: Int, val end: Long) {
        val body: Int get() = (start + header).toInt()
    }

    /** [time] 是从第几秒开始。 */
    private class Fragment(val start: Long, val bodyStart: Long, val end: Long, val time: Double)

    private class Source(path: File, val track: Int) : AutoCloseable {
        private val file = RandomAccessFile(path, "r")
        lateinit var fileType: ByteArray
        lateinit var moov: ByteArray
        val fragments = mutableListOf<Fragment>()

        init {
            try { scan() } catch (e: Throwable) { file.close(); throw e }
        }

        override fun close() = file.close()

        private fun read(start: Long, length: Long): ByteArray {
            if (length > MAX_HEADER) throw FormatException("mp4 header too large")
            return ByteArray(length.toInt()).also { file.seek(start); file.readFully(it) }
        }

        private fun scan() {
            val total = file.length()
            var type: ByteArray? = null
            var header: ByteArray? = null
            var moof: Box? = null
            var time = 0.0
            var scale = 1L
            var at = 0L
            while (at + 8 <= total) {
                val box = boxAt(read(at, minOf(16, total - at)), 0, total - at, at)
                val size = box.end - at
                when (box.type) {
                    "ftyp" -> type = read(at, size)
                    "moov" -> header = read(at, size).also { scale = timescale(it) }
                    "moof" -> { moof = box; time = decodeTime(read(at, size)).toDouble() / scale }
                    "mdat" -> { moof?.let { fragments += Fragment(it.start, it.end, box.end, time) }; moof = null }
                }
                at = box.end
            }
            if (type == null || header == null || fragments.isEmpty()) throw FormatException("not a fragmented mp4")
            fileType = type
            moov = header
        }

        /** 抄一段：改掉序号和轨道编号，其余原样。 */
        fun copy(fragment: Fragment, sequence: Int, out: (ByteArray, Int) -> Unit) {
            val bytes = read(fragment.start, fragment.bodyStart - fragment.start)
            val data = ByteBuffer.wrap(bytes)
            for (child in children(bytes, root(bytes))) {
                if (child.type == "mfhd") data.putInt(child.body + 4, sequence)
                if (child.type != "traf") continue
                val header = child(bytes, child, "tfhd")
                // 写死了在原文件里的位置，抄过去就不对了
                if (data.getInt(header.body) and 1 != 0) throw FormatException("absolute fragment offsets are not supported")
                data.putInt(header.body + 4, track)
            }
            out(bytes, bytes.size)
            file.seek(fragment.bodyStart)
            val buffer = ByteArray(1 shl 16)
            var left = fragment.end - fragment.bodyStart
            while (left > 0) {
                val n = file.read(buffer, 0, minOf(left, buffer.size.toLong()).toInt())
                if (n <= 0) throw FormatException("mp4 file is cut short")
                out(buffer, n)
                left -= n
            }
        }
    }

    private fun root(bytes: ByteArray) = boxAt(bytes, 0, bytes.size.toLong(), 0)

    private fun boxAt(bytes: ByteArray, at: Int, limit: Long, origin: Long): Box {
        val data = ByteBuffer.wrap(bytes)
        if (at + 8 > bytes.size) throw FormatException("broken mp4 box")
        var size = data.getInt(at).toLong() and 0xffffffffL
        var header = 8
        if (size == 1L) {
            if (at + 16 > bytes.size) throw FormatException("broken mp4 box")
            size = data.getLong(at + 8)
            header = 16
        } else if (size == 0L) {
            size = limit - at
        }
        if (size < header || size > limit - at) throw FormatException("broken mp4 box")
        return Box(String(bytes, at + 4, 4, Charsets.ISO_8859_1), origin + at, header, origin + at + size)
    }

    private fun children(bytes: ByteArray, parent: Box): List<Box> {
        val out = mutableListOf<Box>()
        var at = parent.body
        while (at + 8 <= parent.end) {
            val box = boxAt(bytes, at, parent.end, 0)
            out += box
            at = box.end.toInt()
        }
        return out
    }

    private fun child(bytes: ByteArray, parent: Box, type: String): Box =
        children(bytes, parent).firstOrNull { it.type == type } ?: throw FormatException("mp4 box $type is missing")

    private fun timescale(moov: ByteArray): Long {
        val box = child(moov, child(moov, child(moov, root(moov), "trak"), "mdia"), "mdhd")
        val scale = ByteBuffer.wrap(moov).getInt(box.body + if (moov[box.body] == 1.toByte()) 20 else 12)
        return maxOf(1L, scale.toLong() and 0xffffffffL)
    }

    private fun decodeTime(moof: ByteArray): Long {
        val box = children(moof, child(moof, root(moof), "traf")).firstOrNull { it.type == "tfdt" } ?: return 0
        val data = ByteBuffer.wrap(moof)
        return if (moof[box.body] == 1.toByte()) data.getLong(box.body + 4) else data.getInt(box.body + 4).toLong() and 0xffffffffL
    }

    private fun wrap(type: String, parts: List<ByteArray>): ByteArray {
        val out = ByteBuffer.allocate(8 + parts.sumOf { it.size })
        out.putInt(out.capacity()).put(type.toByteArray(Charsets.ISO_8859_1))
        parts.forEach(out::put)
        return out.array()
    }

    /** 两边的 moov 合成一个：轨道各抄一份，编号改成 1 和 2。 */
    private fun headers(video: Source, audio: Source): ByteArray {
        fun part(moov: ByteArray, box: Box) = moov.copyOfRange(box.start.toInt(), box.end.toInt())
        val tracks = mutableListOf<ByteArray>()
        val defaults = mutableListOf<ByteArray>()
        for (source in listOf(video, audio)) {
            val moov = source.moov
            val trak = part(moov, child(moov, root(moov), "trak"))
            val tkhd = child(trak, root(trak), "tkhd")
            ByteBuffer.wrap(trak).putInt(tkhd.body + if (trak[tkhd.body] == 1.toByte()) 20 else 12, source.track)
            tracks += trak
            val trex = part(moov, child(moov, child(moov, root(moov), "mvex"), "trex"))
            ByteBuffer.wrap(trex).putInt(8 + 4, source.track)
            defaults += trex
        }
        val moov = video.moov
        val movie = part(moov, child(moov, root(moov), "mvhd"))
        // 最后 4 个字节是下一条轨道的编号
        ByteBuffer.wrap(movie).putInt(movie.size - 4, 3)
        val mehd = children(moov, child(moov, root(moov), "mvex")).firstOrNull { it.type == "mehd" }
        return wrap("moov", listOf(movie) + tracks + wrap("mvex", listOfNotNull(mehd?.let { part(moov, it) }) + defaults))
    }

    private const val MAX_HEADER = 64L * 1024 * 1024
}
