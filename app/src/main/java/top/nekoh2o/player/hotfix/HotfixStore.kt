package top.nekoh2o.player.hotfix

import java.io.File

/**
 * 热更新存在本机的记录。
 *
 * @param version 放好的补丁是哪个版本，空 = 没有补丁
 * @param base 这个补丁是给哪个安装包用的
 * @param tries 用这个补丁启动、还没确认正常的次数
 * @param bad 启动失败过的版本，不再用也不再下载
 * @param rolledBack 刚退回、还没告诉用户的版本
 * @param announced 已经说过「已更新到」的版本
 */
internal data class HotfixRecord(
    val version: String = "",
    val base: String = "",
    val tries: Int = 0,
    val bad: Set<String> = emptySet(),
    val rolledBack: String = "",
    val announced: String = ""
)

/** 补丁和记录都放在不参与备份的目录里，每个版本一个文件夹。 */
internal class HotfixStore(private val directory: File) {
    private val file = File(directory, "state")

    fun patch(version: String) = File(File(directory, version), "patch.apk")

    @Synchronized
    fun read(): HotfixRecord {
        val values = runCatching {
            file.readLines().filter { '=' in it }.associate { it.substringBefore('=') to it.substringAfter('=') }
        }.getOrDefault(emptyMap())
        fun version(key: String) = values[key].orEmpty().takeIf(::isVersion).orEmpty()
        return HotfixRecord(
            version = version("version"),
            base = version("base"),
            tries = values["tries"]?.toIntOrNull() ?: 0,
            bad = values["bad"].orEmpty().split(' ').filterTo(LinkedHashSet(), ::isVersion),
            rolledBack = version("rolledBack"),
            announced = version("announced")
        )
    }

    /** 先写临时文件再改名：写到一半断电，读到的还是原来的。写不进去返回 false。 */
    @Synchronized
    fun write(record: HotfixRecord): Boolean = runCatching {
        directory.mkdirs()
        val next = File(directory, "state.tmp")
        next.writeText(
            "version=${record.version}\nbase=${record.base}\ntries=${record.tries}\n" +
                "bad=${record.bad.joinToString(" ")}\nrolledBack=${record.rolledBack}\nannounced=${record.announced}\n"
        )
        next.renameTo(file)
    }.getOrDefault(false)

    @Synchronized
    fun update(change: (HotfixRecord) -> HotfixRecord): Boolean {
        val before = read()
        val after = change(before)
        return after == before || write(after)
    }

    /** 除了正在用的和刚下好的，别的都删掉。 */
    @Synchronized
    fun clean(keep: Set<String>) {
        directory.listFiles()?.forEach { if (it.isDirectory && it.name !in keep) it.deleteRecursively() }
    }

    companion object {
        /** 版本号会拼进路径，只认这种样子的。 */
        fun isVersion(text: String) = VERSION.matches(text)
        private val VERSION = Regex("[0-9]+(\\.[0-9]+){1,3}(-[0-9A-Za-z]+(\\.[0-9]+)?)?")
    }
}
