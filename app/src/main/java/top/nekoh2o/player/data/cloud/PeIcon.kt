package top.nekoh2o.player.data.cloud

/** 从 Windows 程序里取图标。桌面端 pe_icon.dart 是同一套算法，改了要一起改。 */
internal object PeIcon {
    /** [png] 是现成的 PNG；没有时看 [argb]，一行行从上到下。 */
    class Icon(val png: ByteArray?, val width: Int = 0, val height: Int = 0, val argb: IntArray = IntArray(0))

    private const val RT_ICON = 3
    private const val RT_GROUP_ICON = 14
    private const val MAX_ENTRIES = 4096
    private const val MAX_ICON = 2 * 1024 * 1024

    private class Section(val address: Long, val size: Long, val offset: Long)

    /** 没有图标或者不是程序时返回 null；文件坏了会抛错，由调用的人兜底。 */
    fun read(file: FileBytes): Icon? {
        val dos = file.read(0, 64)
        if (dos.u16(0) != 0x5A4D) return null
        val pe = dos.u32(0x3C)
        val head = file.read(pe, 24)
        if (head.u32(0) != 0x4550L) return null
        val count = head.u16(6)
        val optionalSize = head.u16(20)
        val optional = file.read(pe + 24, optionalSize)
        val directory = when (optional.u16(0)) {
            0x10B -> 96
            0x20B -> 112
            else -> return null
        } + 2 * 8
        if (directory + 8 > optionalSize || count > 96) return null
        val table = file.read(pe + 24 + optionalSize, count * 40)
        val sections = List(count) { i ->
            val at = i * 40
            Section(table.u32(at + 12), maxOf(table.u32(at + 8), table.u32(at + 16)), table.u32(at + 20))
        }
        fun offsetOf(address: Long): Long? =
            sections.firstOrNull { address >= it.address && address < it.address + it.size }?.let { address - it.address + it.offset }
        val root = offsetOf(optional.u32(directory)) ?: return null

        /** 资源是三层目录：类型、名字、语言。返回（编号，指向哪里，是不是下一层目录）。 */
        fun children(at: Long): List<Triple<Long, Long, Boolean>> {
            val header = file.read(root + at, 16)
            val total = minOf(header.u16(12) + header.u16(14), MAX_ENTRIES)
            val rows = file.read(root + at + 16, total * 8)
            return List(total) { i ->
                val target = rows.u32(i * 8 + 4)
                Triple(rows.u32(i * 8), target and 0x7FFFFFFF, target and 0x80000000L != 0L)
            }
        }
        fun data(at: Long): ByteArray? {
            val entry = file.read(root + at, 16)
            val size = entry.u32(4)
            return if (size > MAX_ICON) null else offsetOf(entry.u32(0))?.let { file.read(it, size.toInt()) }
        }
        fun first(node: Triple<Long, Long, Boolean>): ByteArray? {
            val leaf = if (node.third) children(node.second).firstOrNull() ?: return null else node
            return if (leaf.third) null else data(leaf.second)
        }

        val types = children(0)
        val groups = types.firstOrNull { it.first == RT_GROUP_ICON.toLong() && it.third } ?: return null
        val icons = types.firstOrNull { it.first == RT_ICON.toLong() && it.third } ?: return null
        // 和资源管理器一样用第一组
        val group = children(groups.second).firstOrNull()?.let(::first) ?: return null
        val sizes = List(minOf(group.u16(4), (group.size - 6) / 14)) { i ->
            val at = 6 + i * 14
            Triple(group.u8(at).let { if (it == 0) 256 else it }, group.u16(at + 6), group.u16(at + 12).toLong())
        }
        val images = children(icons.second)
        // 大的、颜色多的先试，坏了就换下一个
        for ((_, _, id) in sizes.sortedWith(compareByDescending<Triple<Int, Int, Long>> { it.first }.thenByDescending { it.second })) {
            val icon = runCatching { images.firstOrNull { it.first == id }?.let(::first)?.let(::decode) }.getOrNull()
            if (icon != null) return icon
        }
        return null
    }

    /** 一张图标：大尺寸的多半是 PNG，小的是没有文件头的位图，下面跟一层透明蒙版。 */
    fun decode(bytes: ByteArray): Icon? {
        if (bytes.size > 8 && bytes.u32(0) == 0x474E5089L) return Icon(bytes)
        val header = bytes.u32(0).toInt()
        val width = bytes.u32(4).toInt()
        // 高度把蒙版也算进去了
        val height = bytes.u32(8).toInt() / 2
        val bits = bytes.u16(14)
        if (header < 40 || width !in 1..256 || height !in 1..256 || bytes.u32(16) != 0L || bits !in setOf(1, 4, 8, 24, 32)) return null
        val colors = if (bits > 8) 0 else bytes.u32(32).toInt().let { if (it in 1..(1 shl bits)) it else 1 shl bits }
        val pixels = header + colors * 4
        val stride = (width * bits + 31) / 32 * 4
        val mask = pixels + stride * height
        val maskStride = (width + 31) / 32 * 4
        if (mask > bytes.size) return null
        val masked = mask + maskStride * height <= bytes.size
        val argb = IntArray(width * height)
        var transparent = true
        for (y in 0 until height) {
            val row = pixels + (height - 1 - y) * stride
            for (x in 0 until width) {
                val color = when (bits) {
                    32 -> bytes.u32(row + x * 4).toInt().also { if (it ushr 24 != 0) transparent = false }
                    24 -> (0xFF shl 24) or (bytes.u8(row + x * 3 + 2) shl 16) or bytes.u16(row + x * 3)
                    else -> {
                        val index = (bytes.u8(row + x * bits / 8) shr (8 - bits - x * bits % 8)) and ((1 shl bits) - 1)
                        if (index >= colors) return null
                        (0xFF shl 24) or (bytes.u32(header + index * 4).toInt() and 0xFFFFFF)
                    }
                }
                argb[y * width + x] = color
            }
        }
        // 32 位的自带透明度；全是 0 说明没写，和别的一样看蒙版
        if (bits < 32 || transparent) for (y in 0 until height) for (x in 0 until width) {
            val at = mask + (height - 1 - y) * maskStride + x / 8
            val hidden = masked && bytes.u8(at) shr (7 - x % 8) and 1 == 1
            argb[y * width + x] = if (hidden) 0 else argb[y * width + x] or (0xFF shl 24)
        }
        return Icon(null, width, height, argb)
    }
}
