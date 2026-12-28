package top.nekoh2o.player.extension

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** 扩展里的一个文件，[name] 可以带一层文件夹。发布里放的是压缩过的 [asset]；[url] 是能直接下原文件的地方，没有就是空的。 */
@Serializable
internal data class ExtensionFile(
    val name: String,
    val size: Long,
    val sha256: String,
    val asset: String,
    val gzSize: Long,
    val gzSha256: String,
    val url: String = ""
) {
    /** 正常情况下要下载多少，进度按它算。 */
    val weight: Long get() = if (url.isNotEmpty()) size else gzSize
}

/** `tools/extensions/asr-1.json`，两端共用；安装包里带着一份。 */
@Serializable
internal data class AsrManifest(
    val id: String,
    val release: String,
    val model: List<ExtensionFile>,
    /** 每个平台的识别库，按加载的先后排。 */
    val libs: Map<String, List<ExtensionFile>>,
    /** 除了标准版还能另外下载的模型。 */
    val more: Map<String, List<ExtensionFile>> = emptyMap()
) {
    companion object {
        const val ASSET = "extensions/asr-1.json"
        private val json = Json { ignoreUnknownKeys = true }
        fun parse(text: String): AsrManifest = json.decodeFromString(serializer(), text)
    }
}
