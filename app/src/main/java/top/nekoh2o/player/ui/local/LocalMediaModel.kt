package top.nekoh2o.player.ui.local

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.cloud.CloudTransfer
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.cloud.TransferPhase
import top.nekoh2o.player.data.local.LocalFile
import top.nekoh2o.player.data.local.LocalFolder
import top.nekoh2o.player.data.local.LocalLibrary
import top.nekoh2o.player.data.local.LocalLibraryState
import top.nekoh2o.player.data.local.ScanResult
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.repo.PlainException
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 要弹出来问用户的，或者要用系统界面选的。 */
sealed interface LocalAsk {
    /** 用系统的界面选一个文件夹。 */
    data object Folder : LocalAsk

    /** 全盘扫描，先问权限。[again] 是已经扫过、想多给一些权限。 */
    data class Disk(val again: Boolean = false) : LocalAsk

    /** 歌单里有歌不在这台手机上。 */
    data class Missing(val songs: List<Song>) : LocalAsk
    data class Info(val song: Song) : LocalAsk
    data object Sources : LocalAsk
}

/** 正在看的本地视频。 */
data class LocalWatch(val song: Song, val file: LocalFile, val startMs: Long)

data class LocalMediaState(
    val library: LocalLibraryState = LocalLibraryState(),
    /** 收藏和歌单里还没找到文件的本地歌曲。 */
    val missing: List<Song> = emptyList(),
    /** 正在传到云存储的文件的标识。 */
    val sending: Set<String> = emptySet(),
    /** 正在从云存储取回来的文件在云存储里的编号。 */
    val fetching: Set<String> = emptySet()
)

/** 本地媒体在界面上的状态和操作；列表、播放器和各个弹窗共用一份。 */
class LocalMediaModel(
    private val library: LocalLibrary,
    private val store: LocalStore,
    private val scope: CoroutineScope,
    private val host: Host,
    transfers: () -> CloudTransfers
) {
    /** 要靠主界面做的事。 */
    interface Host {
        val loggedIn: Boolean
        fun toast(message: String)

        /** 收藏或歌单里的歌改了，刷新界面。 */
        fun songsChanged()

        /** 正在全屏看视频，不要弹窗。 */
        val busy: Boolean

        /** 上传要用没有被系统改动过的原文件。 */
        fun original(uri: String): String

        /** 往手机里存东西之前要先问权限；用户不允许时抛出能直接给他看的说明。 */
        suspend fun beforeDownload()
    }

    private val transfers by lazy(transfers)
    private val songs = MutableStateFlow(store.localSongs())
    private val tasks = MutableStateFlow(emptyList<CloudTransfer>())
    private val _ask = MutableStateFlow<LocalAsk?>(null)
    val ask: StateFlow<LocalAsk?> = _ask.asStateFlow()
    private val _watching = MutableStateFlow<LocalWatch?>(null)
    val watching: StateFlow<LocalWatch?> = _watching.asStateFlow()

    val state: StateFlow<LocalMediaState> = combine(library.state, songs, tasks) { found, songs, tasks ->
        val active = tasks.filter { it.active }
        LocalMediaState(
            library = found,
            missing = if (found.loaded) songs.filter { library.fileOf(it.hash) == null } else emptyList(),
            sending = active.filter { it.upload }.map { it.uri }.toSet().let { uris ->
                if (uris.isEmpty()) emptySet()
                else (found.music + found.videos).filter { host.original(it.uri) in uris }.map { it.hash }.toSet()
            },
            fetching = active.mapNotNull { it.fileId.takeIf { _ -> !it.upload } }.toSet()
        )
    }.stateIn(scope, SharingStarted.Eagerly, LocalMediaState())

    private var watch: Job? = null

    init {
        // 上次没下完的歌这次接着下，也要认得出来
        if (songs.value.any { it.local?.cloudId?.isNotEmpty() == true }) follow()
        scope.launch {
            library.ready()
            remind()
        }
    }

    /** 收藏、歌单变了之后调用；[fromCloud] 是刚用上云端的，可能有别的设备上的歌。 */
    fun onSongsChanged(fromCloud: Boolean = false) {
        songs.value = store.localSongs()
        if (fromCloud) scope.launch {
            library.ready()
            remind()
        }
    }

    /** 有没找到文件的本地歌曲就问一次要不要扫描；问过的不再问。 */
    private fun remind() {
        if (host.busy || _watching.value != null || library.state.value.scanning || _ask.value != null) return
        val fresh = library.takeUnasked(songs.value.filter { library.fileOf(it.hash) == null })
        if (fresh.isNotEmpty()) _ask.value = LocalAsk.Missing(fresh)
    }

    fun ask(what: LocalAsk) { _ask.value = what }
    fun answered() { _ask.value = null }

    fun fileOf(song: Song): LocalFile? = library.fileOf(song)

    // ---- 扫描 ----

    fun scanFolder(folder: LocalFolder) = scan { library.addFolder(folder) }
    fun scanDisk() = scan { library.addWholeDisk() }
    fun rescan() = scan { library.scan() }
    fun cancelScan() = library.cancel()
    fun removeSource(folder: LocalFolder) = library.remove(folder)

    private fun scan(start: suspend () -> ScanResult?) {
        scope.launch {
            library.ready()
            val missing = missingNow()
            val result = start() ?: return@launch
            val matched = missing - missingNow()
            host.toast(
                listOfNotNull(
                    if (result.added == 0 && result.removed == 0) tr("扫描完成，没有变化")
                    else tr("扫描完成：新增 {added} 个，移除 {removed} 个", "added" to result.added, "removed" to result.removed),
                    tr("找回了歌单里的 {count} 首", "count" to matched).takeIf { matched > 0 },
                    result.unreadable.takeIf { it.isNotEmpty() }?.let { folders ->
                        tr("打不开 {path}", "path" to folders.joinToString("、") { if (it.isDisk) tr("全盘") else it.name })
                    }
                ).joinToString(tr("，"))
            )
        }
    }

    private fun missingNow() = songs.value.count { library.fileOf(it.hash) == null }

    // ---- 播放 ----

    /** 看视频；这台手机上没有文件时说一声，返回 false。 */
    fun watch(song: Song, startMs: Long = 0): Boolean {
        val file = library.fileOf(song)
        if (file == null) host.toast(missingText)
        else _watching.value = LocalWatch(song, file, startMs)
        return file != null
    }

    /** 去掉不在这台手机上的本地歌曲；还没读完媒体库时先都留着。 */
    fun here(songs: List<Song>): List<Song> =
        if (library.state.value.loaded) songs.filter { !it.isLocal || library.fileOf(it) != null } else songs

    /** 本地文件放不了的原因；不是本地文件是 null。 */
    fun whyNotPlayable(song: Song): String? = when {
        !song.isLocal -> null
        library.fileOf(song) == null -> missingText
        else -> tr("这个文件放不了，可能是坏了，或者手机不支持它的格式。")
    }

    private val missingText get() = tr("这台手机上没有这个文件。扫描本机找到它以后就能放。")

    fun closeVideo() { _watching.value = null }

    // ---- 云存储 ----

    /** 传到自己的云存储；正在传的不会再传一遍。 */
    fun send(songs: List<Song>) {
        if (!signedIn()) return
        val files = songs.mapNotNull(library::fileOf).distinctBy { it.hash }.filter { it.hash !in state.value.sending }
        if (files.isEmpty()) return
        follow()
        files.forEach { transfers.upload(host.original(it.uri), it.media.name, it.media.size) }
        host.toast(tr("正在把 {count} 个文件传到云存储", "count" to files.size))
    }

    /** 把这台手机上没有、但传过云存储的歌取回来。 */
    fun fetch(songs: List<Song>) {
        if (!signedIn()) return
        val wanted = songs.mapNotNull { it.local }.filter { it.cloudId.isNotEmpty() && it.cloudId !in state.value.fetching }
        if (wanted.isEmpty()) return
        scope.launch {
            try {
                host.beforeDownload()
            } catch (e: PlainException) {
                return@launch host.toast(e.message.orEmpty())
            }
            follow()
            host.toast(tr("正在从云存储下载 {count} 个文件", "count" to wanted.size))
            wanted.forEach { transfers.download(it.name, it.size, fileId = it.cloudId) }
        }
    }

    private fun signedIn(): Boolean = host.loggedIn.also { if (!it) host.toast(tr("登录后才能用云存储。")) }

    /** 跟着传输列表：传完的记下编号，下完的认出是哪首歌。 */
    private fun follow() {
        if (watch != null) return
        watch = scope.launch {
            val settled = HashSet<Long>()
            transfers.tasks.collect { list ->
                tasks.value = list
                for (task in list) {
                    if (task.phase != TransferPhase.DONE || !settled.add(task.id)) continue
                    if (task.upload) sent(task) else fetched(task)
                }
            }
        }
    }

    private fun sent(task: CloudTransfer) {
        val cloudId = task.fileId?.takeIf { it.isNotEmpty() } ?: return
        val now = library.state.value
        val file = (now.music + now.videos).firstOrNull { host.original(it.uri) == task.uri } ?: return
        library.setCloudId(file.hash, cloudId)
        store.setCloudId(file.hash, cloudId)
        onSongsChanged()
        host.songsChanged()
    }

    private suspend fun fetched(task: CloudTransfer) {
        val song = songs.value.firstOrNull { it.local?.cloudId == task.fileId } ?: return
        if (library.fileOf(song.hash) == null) library.identify(task.uri)
    }
}

/** 本地歌曲在菜单里的操作。 */
class LocalSongMenu(
    private val model: LocalMediaModel,
    private val state: LocalMediaState,
    private val watch: (Song) -> Unit
) {
    fun isMissing(song: Song): Boolean = song.isLocal && state.library.loaded && model.fileOf(song) == null

    fun actions(song: Song): List<LocalSongAction> {
        val media = song.local ?: return emptyList()
        val file = model.fileOf(song)
        val sending = song.hash in state.sending
        val fetching = media.cloudId in state.fetching
        return listOfNotNull(
            LocalSongAction(LocalSongAction.Kind.WATCH, tr("看视频")) { watch(song) }.takeIf { media.isVideo && file != null },
            LocalSongAction(LocalSongAction.Kind.INFO, tr("文件信息")) { model.ask(LocalAsk.Info(song)) },
            when {
                file != null -> LocalSongAction(
                    LocalSongAction.Kind.SEND,
                    if (sending) tr("正在传到云存储") else if (file.media.cloudId.isEmpty()) tr("传到云存储") else tr("重新传到云存储"),
                    enabled = !sending
                ) { model.send(listOf(song)) }
                media.cloudId.isNotEmpty() -> LocalSongAction(
                    LocalSongAction.Kind.FETCH, if (fetching) tr("正在从云存储下载") else tr("从云存储下载"), enabled = !fetching
                ) { model.fetch(listOf(song)) }
                else -> null
            }
        )
    }
}

class LocalSongAction(val kind: Kind, val label: String, val enabled: Boolean = true, val run: () -> Unit) {
    enum class Kind { WATCH, INFO, SEND, FETCH }
}
