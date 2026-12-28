package top.nekoh2o.player.data.cloud

import java.io.ByteArrayOutputStream
import java.io.EOFException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.util.zip.Inflater

/** 从文件里任意一处读一小段；读不满就抛错，坏文件不会读出半截数据。 */
internal class FileBytes(val size: Long, private val load: (offset: Long, target: ByteBuffer) -> Int) {
    constructor(channel: FileChannel) : this(channel.size(), { offset, target -> channel.read(target, offset) })
    constructor(bytes: ByteArray) : this(bytes.size.toLong(), { offset, target ->
        val count = minOf(target.remaining().toLong(), bytes.size - offset).toInt()
        if (count <= 0) -1 else { target.put(bytes, offset.toInt(), count); count }
    })

    fun read(offset: Long, length: Int): ByteArray {
        if (offset < 0 || length < 0 || length > MAX_READ || offset > size - length) throw EOFException("$offset+$length/$size")
        val target = ByteBuffer.allocate(length)
        while (target.hasRemaining()) if (load(offset + target.position(), target) <= 0) throw EOFException()
        return target.array()
    }

    private companion object {
        const val MAX_READ = 32 * 1024 * 1024
    }
}

internal fun ByteArray.u8(at: Int): Int = this[at].toInt() and 0xFF
internal fun ByteArray.u16(at: Int): Int = u8(at) or (u8(at + 1) shl 8)
internal fun ByteArray.u32(at: Int): Long = u16(at).toLong() or (u16(at + 2).toLong() shl 16)

/** 按名字从压缩包里取一个小文件。只看目录，不解开整个包；不支持加密的和超过 4 GB 的。 */
internal class ZipPeek(private val file: FileBytes) {
    private class Entry(val method: Int, val packed: Long, val size: Long, val at: Long)

    private val entries = LinkedHashMap<String, Entry>()

    init {
        val tail = minOf(file.size, 65_557L).toInt()
        val end = file.read(file.size - tail, tail)
        val at = (tail - 22 downTo 0).firstOrNull { end.u32(it) == 0x06054b50L } ?: throw EOFException("no directory")
        val length = end.u32(at + 12)
        if (length > 16 * 1024 * 1024) throw EOFException("directory too large")
        val table = file.read(end.u32(at + 16), length.toInt())
        var p = 0
        while (p + 46 <= table.size && table.u32(p) == 0x02014b50L) {
            val name = table.u16(p + 28)
            if (p + 46 + name > table.size) break
            if (table.u16(p + 8) and 1 == 0) {
                entries[String(table, p + 46, name, Charsets.UTF_8)] = Entry(table.u16(p + 10), table.u32(p + 20), table.u32(p + 24), table.u32(p + 42))
            }
            p += 46 + name + table.u16(p + 30) + table.u16(p + 32)
        }
    }

    val names: Set<String> get() = entries.keys

    /** 没有这个文件，或者比 [limit] 还大时返回 null。 */
    fun read(name: String, limit: Int): ByteArray? {
        val entry = entries[name] ?: return null
        if (entry.packed > limit || entry.size > limit) return null
        val head = file.read(entry.at, 30)
        if (head.u32(0) != 0x04034b50L) return null
        val packed = file.read(entry.at + 30 + head.u16(26) + head.u16(28), entry.packed.toInt())
        return when (entry.method) {
            0 -> packed
            8 -> inflate(packed, limit)
            else -> null
        }
    }

    /** 目录里写的大小不可信，解到 [limit] 就停。 */
    private fun inflate(packed: ByteArray, limit: Int): ByteArray? {
        val inflater = Inflater(true)
        try {
            inflater.setInput(packed)
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(16 * 1024)
            while (!inflater.finished()) {
                val n = inflater.inflate(buffer)
                if (n == 0 && (inflater.needsInput() || inflater.needsDictionary())) return null
                out.write(buffer, 0, n)
                if (out.size() > limit) return null
            }
            return out.toByteArray()
        } finally {
            inflater.end()
        }
    }
}
