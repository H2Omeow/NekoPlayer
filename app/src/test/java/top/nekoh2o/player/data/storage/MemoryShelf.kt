package top.nekoh2o.player.data.storage

/** 放在内存里的一类东西，测试和截图用。 */
class MemoryShelf(override val kind: StorageKind, items: List<StorageItem>) : StorageShelf {
    @Volatile var items = items
    val removed = mutableListOf<String>()

    /** 怎么都删不掉的。 */
    var stuck = emptySet<String>()
    var broken = false

    /** 不为 null 时「保留」由架子自己记，记在这里。 */
    var marks: MutableMap<String, Boolean>? = null

    override suspend fun list(): List<StorageItem> {
        if (broken) error("坏了")
        val marks = marks ?: return items
        return items.map { it.copy(kept = marks[it.id] == true) }
    }

    override fun keep(item: StorageItem, kept: Boolean): Boolean {
        marks?.put(item.id, kept)
        return marks != null
    }

    /** 动手删之前要等的事。 */
    var beforeRemove: suspend () -> Unit = {}

    override suspend fun remove(items: List<StorageItem>) {
        beforeRemove()
        val gone = items.map { it.id } - stuck
        removed += gone
        this.items = this.items.filter { it.id !in gone }
    }
}
