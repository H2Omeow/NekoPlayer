package top.nekoh2o.player.data.cloud

/** 看扩展名认文件是哪一类，选图标和做缩略图用。桌面端 file_kind.dart 里是同一份。 */
enum class FileKind(vararg extensions: String) {
    AUDIO("mp3", "flac", "m4a", "wav", "ogg", "opus", "aac", "ape", "wma", "aiff", "aif", "alac", "dsf", "dff", "mid", "midi"),
    VIDEO("mp4", "mkv", "webm", "mov", "avi", "flv", "wmv", "m4v", "ts", "mpg", "mpeg", "3gp", "rmvb"),
    IMAGE("jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "avif", "bmp", "svg", "tif", "tiff", "ico", "psd"),
    APK("apk", "xapk", "apks", "apkm", "aab"),
    PROGRAM("exe", "msi", "appimage", "deb", "rpm", "dmg", "pkg", "appx", "msix", "ipa"),
    ARCHIVE("zip", "7z", "rar", "tar", "gz", "xz", "bz2", "zst", "tgz", "cab", "lz4"),
    DISC("iso", "img", "vhd", "vhdx", "vmdk", "qcow2", "nds", "gba", "cia", "nsp", "xci"),
    DOCUMENT("doc", "docx", "odt", "rtf", "wps", "pages"),
    SHEET("xls", "xlsx", "ods", "csv", "et", "numbers"),
    SLIDES("ppt", "pptx", "odp", "dps", "key"),
    PDF("pdf"),
    BOOK("epub", "mobi", "azw3", "azw", "cbz", "cbr", "djvu"),
    TEXT("txt", "md", "markdown", "log", "nfo", "tex"),
    LYRICS("srt", "ass", "ssa", "vtt", "lrc", "ttml", "krc", "qrc", "yrc"),
    CODE(
        "json", "xml", "yml", "yaml", "toml", "ini", "cfg", "conf", "properties", "html", "htm", "css", "js", "mjs", "tsx", "jsx", "vue",
        "py", "java", "kt", "kts", "dart", "c", "h", "cpp", "hpp", "cs", "go", "rs", "rb", "php", "swift", "lua", "sql", "sh", "bat", "cmd", "ps1", "gradle", "diff", "patch"
    ),
    FONT("ttf", "otf", "ttc", "woff", "woff2"),
    TORRENT("torrent"),
    OTHER;

    private val names = extensions.toSet()

    /** 直接看得懂的文字，画开头几行。 */
    val readable: Boolean get() = this == TEXT || this == LYRICS || this == CODE

    companion object {
        /** 没有扩展名或者不认识时，看服务器说的大类。 */
        fun of(name: String, category: String = ""): FileKind {
            val extension = name.substringAfterLast('.', "").lowercase()
            entries.firstOrNull { extension in it.names }?.let { return it }
            return when (category) {
                "audio" -> AUDIO
                "video" -> VIDEO
                "image" -> IMAGE
                else -> OTHER
            }
        }
    }
}
