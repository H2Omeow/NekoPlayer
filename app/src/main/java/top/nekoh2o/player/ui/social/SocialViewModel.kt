package top.nekoh2o.player.ui.social

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.app.Application
import android.content.Context
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.social.PlaylistPublisher
import top.nekoh2o.player.data.social.SendMessageRequest
import top.nekoh2o.player.data.social.ShareOptions
import top.nekoh2o.player.data.social.ShareRequest
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialFeedItem
import top.nekoh2o.player.data.social.SocialListening
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialMessageDeletedEvent
import top.nekoh2o.player.data.social.SocialMessageEvent
import top.nekoh2o.player.data.social.SocialPlaylist
import top.nekoh2o.player.data.social.SocialPreferences
import top.nekoh2o.player.data.social.SocialPreferencesResp
import top.nekoh2o.player.data.social.SocialProfile
import top.nekoh2o.player.data.social.SocialProgress
import top.nekoh2o.player.data.social.SocialRepository
import top.nekoh2o.player.data.social.SocialShare
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.data.social.SocialSseConnection
import top.nekoh2o.player.data.social.platformLabel
import top.nekoh2o.player.ui.components.avatarFrameName
import java.util.UUID

/** 主页弹窗里的一层：点进去叠一层，返回退一层。没有内容也没有 [error] 就是正在读。 */
sealed interface SocialPanel {
    val key: Int
    val error: String?

    data class Profile(
        override val key: Int,
        val userId: String,
        val profile: SocialProfile? = null,
        override val error: String? = null
    ) : SocialPanel

    /** [person] 的粉丝（[followers] 为真）或关注的人，翻到底接着读。 */
    data class People(
        override val key: Int,
        val person: SocialProfile,
        val followers: Boolean,
        val users: List<SocialProfile> = emptyList(),
        val offset: Int = 0,
        val more: Boolean = true,
        val loading: Boolean = false,
        override val error: String? = null
    ) : SocialPanel

    data class Playlist(
        override val key: Int,
        val playlistId: String,
        val playlist: SocialPlaylist? = null,
        override val error: String? = null
    ) : SocialPanel

    /** 自己的隐私设置，内容在 [SocialUiState.preferences]。 */
    data class Privacy(override val key: Int, override val error: String? = null) : SocialPanel
}

/** 「公开歌单」弹窗。[ready] 之前还不知道现在公开着没有、给谁看，不能改。 */
data class PublishState(
    val playlistId: String,
    val ready: Boolean = false,
    val busy: Boolean = false,
    val error: String? = null
)

data class SocialUiState(
    val started: Boolean = false,
    val loadingConversations: Boolean = false,
    val conversations: List<SocialConversation> = emptyList(),
    val conversationsError: String? = null,
    val unread: Int = 0,
    val feed: List<SocialFeedItem> = emptyList(),
    /** 关注的人里正在听歌的。 */
    val listening: List<SocialListening> = emptyList(),
    val feedLoading: Boolean = false,
    val feedError: String? = null,
    val searchResults: List<SocialProfile> = emptyList(),
    val searching: Boolean = false,
    /** 没有搜索结果时要说的话。 */
    val searchNote: String? = null,
    val active: SocialConversation? = null,
    val messages: List<SocialMessage> = emptyList(),
    val messagesLoading: Boolean = false,
    val chatError: String? = null,
    val panels: List<SocialPanel> = emptyList(),
    /** 刚从服务器得知的关注关系：同一个人会出现在好几处，在哪里关注都一起变。 */
    val follows: Map<String, Boolean> = emptyMap(),
    /** 自己的隐私设置；读到之前是 null，不能拿默认值充数。 */
    val preferences: SocialPreferences? = null,
    val savingPreferences: Boolean = false,
    /** 刚收到、还没告诉用户的头像框。 */
    val frameGift: String? = null,
    /** 自己公开着的歌单，按本机歌单 ID 查；还不知道时是 null。 */
    val published: Map<String, SocialPlaylist>? = null,
    val publishing: PublishState? = null,
    val shareComposer: Song? = null,
    val shareBusy: Boolean = false,
    val shareResult: SocialShare? = null,
    val shareError: String? = null,
    val sseConnected: Boolean = false,
    val online: Set<String> = emptySet(),
    val toast: String? = null
) {
    fun isFollowing(person: SocialProfile): Boolean = follows[person.id] ?: person.isFollowing
}

/** 社区里点播放、存歌单时要请播放器做的事。 */
interface SocialHost {
    fun play(songs: List<Song>, index: Int = 0, positionMs: Long = 0)
    fun keepPlaylist(name: String, songs: List<Song>)
}

/**
 * 社区：私信、动态、关注关系、公开歌单和隐私设置。
 *
 * 用户自己点的操作失败了，弹提示说一声；列表读不出来，原因留在列表的位置上；
 * 后台定时刷新失败不出声。
 */
class SocialViewModel(
    app: Application,
    private val local: LocalStore,
    private val host: SocialHost,
    private val repo: SocialRepository = SocialRepository(),
    private val connect: () -> SocialSseConnection = { SocialSseConnection.open() }
) : AndroidViewModel(app) {

    private val json = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true }
    private val _state = MutableStateFlow(SocialUiState())
    val state: StateFlow<SocialUiState> = _state

    /** 打开了一个聊天：不管在哪里点的，都要切到社区页。 */
    val chatOpened = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    private val playlists = PlaylistPublisher(
        repo, local, app.getSharedPreferences("social", Context.MODE_PRIVATE)
    )

    /** 这次登录期间的所有请求。退出登录或换了人就一起取消，结果不会串到别人那里。没登录时也能看别人的主页。 */
    private var session = newSession()
    private var userId = ""
    private var liveJob: Job? = null
    private var chatJob: Job? = null
    private var searchJob: Job? = null
    private var connection: SocialSseConnection? = null

    /** 软件在前台；到了后台就不轮询，也不占着推送连接（后台通知由 SocialPushService 负责）。 */
    private var foreground = true
    private var chatShown = false
    private var covered = false
    private var listRequest = 0
    private var readSeq = 0L
    private var lastKey = 0

    /** 没发出去的私信（内容 → 编号）。原样再发时用同一个编号，上次其实送到了也不会变成两条。 */
    private val unsent = HashMap<String, String>()

    init {
        viewModelScope.launch { playlists.published.collect { rows -> _state.update { it.copy(published = rows) } } }
    }

    private fun newSession() =
        CoroutineScope(viewModelScope.coroutineContext + SupervisorJob(viewModelScope.coroutineContext.job))

    /** [userId] 是登录的人；换了人就从头来。 */
    fun start(userId: String) {
        if (_state.value.started && userId == this.userId) return
        stop()
        this.userId = userId
        _state.update { it.copy(started = true, loadingConversations = true) }
        // 自己戴的头像框要显示在「我的」里，新送的也靠这一次得知
        session.launch { attempt { readPreferences() } }
        session.launch { loadConversations(showError = true) }
        session.launch { playlists.run(userId) }
        goLive()
    }

    fun stop() {
        session.cancel()
        connection?.close()
        session = newSession()
        userId = ""
        readSeq = 0
        unsent.clear()
        _state.value = SocialUiState()
    }

    fun setForeground(value: Boolean) {
        if (foreground == value) return
        foreground = value
        if (value && _state.value.started) {
            session.launch { loadConversations() }
            session.launch { loadNewMessages() }
        }
        goLive()
    }

    fun clearToast() = _state.update { it.copy(toast = null) }

    private fun toast(text: String) = _state.update { it.copy(toast = text) }

    private fun reason(error: Throwable, fallback: String): String = error.message ?: fallback

    /** 用户点出来的操作：没成就说为什么。 */
    private fun act(fallback: String = tr("操作失败"), work: suspend () -> Unit): Job = session.launch {
        attempt { work() }.onFailure { toast(reason(it, fallback)) }
    }

    // ==================== 会话 ====================
    fun refreshConversations() {
        _state.update { it.copy(loadingConversations = true, conversationsError = null) }
        session.launch { loadConversations(showError = true) }
    }

    /** [showError] 为假时是定时刷新：失败了保留现有的列表，不出声。 */
    private suspend fun loadConversations(showError: Boolean = false) {
        val request = ++listRequest
        attempt { repo.conversations() }
            .onSuccess { list ->
                // 等的时候推送来了新消息：那边更新，这份旧的不要了
                if (request != listRequest) return@onSuccess
                setConversations(list)
                _state.update { it.copy(loadingConversations = false, conversationsError = null) }
                val ids = list.map { it.peerId }.filter { it.isNotBlank() }
                if (ids.isNotEmpty()) attempt { repo.presence(ids) }
                    .onSuccess { online -> _state.update { it.copy(online = online) } }
            }
            .onFailure { error ->
                _state.update {
                    it.copy(
                        loadingConversations = false,
                        conversationsError = if (showError) reason(error, tr("会话加载失败")) else it.conversationsError
                    )
                }
            }
    }

    private fun setConversations(list: List<SocialConversation>) = _state.update { old ->
        old.copy(
            conversations = list,
            unread = list.sumOf { it.unread },
            active = list.firstOrNull { it.id == old.active?.id } ?: old.active
        )
    }

    fun openChat(peerId: String, conversation: SocialConversation? = null) {
        if (peerId.isBlank() && conversation == null) return
        chatOpened.tryEmit(Unit)
        chatJob?.cancel()
        readSeq = 0
        val known = conversation ?: _state.value.conversations.firstOrNull { it.peerId == peerId }
        _state.update { it.copy(active = known, messages = emptyList(), messagesLoading = true, chatError = null) }
        chatJob = session.launch {
            attempt {
                val target = known ?: repo.conversationWith(peerId) ?: repo.createConversation(peerId)
                target to repo.messages(target.id)
            }.onSuccess { (target, resp) ->
                _state.update { it.copy(active = resp.conversation ?: target, messagesLoading = false) }
                merge(resp.messages)
                markRead()
                // 刚建的对话还不在列表里
                if (known == null) loadConversations()
            }.onFailure { error ->
                val text = reason(error, tr("无法打开会话"))
                _state.update { it.copy(messagesLoading = false, chatError = if (known != null) text else null) }
                if (known == null) toast(text)
            }
        }
    }

    fun retryChat() {
        val active = _state.value.active ?: return
        openChat(active.peerId, active)
    }

    fun closeChat() {
        chatJob?.cancel()
        _state.update { it.copy(active = null, messages = emptyList(), messagesLoading = false, chatError = null) }
    }

    /** 聊天界面是不是露在外面；被切走、盖住或在后台时收到的消息不能算看过。 */
    fun setChatShown(shown: Boolean) {
        chatShown = shown
        if (watching) session.launch { loadNewMessages() }
    }

    /** 全屏播放器盖住了主界面。 */
    fun setCovered(value: Boolean) {
        covered = value
        if (watching) session.launch { loadNewMessages() }
    }

    private val watching: Boolean
        get() = chatShown && !covered && foreground && _state.value.active != null

    /** 补上打开的聊天里还没有的消息；[all] 为真时重新取最近一页，用来填断线期间的空缺。 */
    private suspend fun loadNewMessages(all: Boolean = false) {
        val current = _state.value
        val active = current.active ?: return
        if (current.messagesLoading) return
        val after = if (all) null else current.messages.lastOrNull()?.seq
        attempt { repo.messages(active.id, after) }.onSuccess { resp ->
            if (_state.value.active?.id != active.id) return@onSuccess
            _state.update { it.copy(chatError = null) }
            merge(resp.messages)
            markRead()
        }
    }

    private fun merge(rows: List<SocialMessage>) = _state.update { old ->
        old.copy(messages = (old.messages + rows).associateBy { it.id }.values.sortedBy { it.seq })
    }

    private suspend fun markRead() {
        if (!watching) return
        val active = _state.value.active ?: return
        val seq = _state.value.messages.lastOrNull()?.seq ?: return
        if (seq <= readSeq) return
        readSeq = seq
        attempt { repo.markRead(active.id, seq) }
            .onSuccess { read ->
                setConversations(_state.value.conversations.map { if (it.id == active.id) it.copy(unread = read.unread) else it })
            }
            .onFailure { if (readSeq == seq) readSeq = 0 }
    }

    fun sendText(text: String, onDone: (sent: Boolean) -> Unit = {}) {
        val active = _state.value.active ?: return onDone(false)
        val body = text.trim()
        if (body.isEmpty()) return onDone(false)
        send("${active.peerId}\n$body", active, onDone) {
            SendMessageRequest(to = active.peerId, kind = "text", body = body, clientId = it)
        }
    }

    fun sendSong(song: Song) {
        val active = _state.value.active ?: return toast(tr("请先打开一个会话"))
        send("${active.peerId}\n${song.source}:${song.id}:${song.hash}", active) {
            SendMessageRequest(
                to = active.peerId, kind = "song", song = SocialSong.from(song),
                platform = platformLabel(song), clientId = it
            )
        }
    }

    private fun send(
        key: String,
        to: SocialConversation,
        onDone: (sent: Boolean) -> Unit = {},
        request: (clientId: String) -> SendMessageRequest
    ) {
        val clientId = unsent.getOrPut(key) { UUID.randomUUID().toString() }
        session.launch {
            attempt { repo.sendMessage(request(clientId)) }
                .onSuccess { resp ->
                    unsent.remove(key)
                    // 发送途中可能已经换到别的聊天
                    resp.message?.let { if (_state.value.active?.id == to.id) merge(listOf(it)) }
                    onDone(true)
                    loadConversations()
                }
                .onFailure {
                    toast(reason(it, tr("发送失败")))
                    onDone(false)
                }
        }
    }

    fun deleteMessage(id: String) = act(tr("撤回失败")) {
        repo.deleteMessage(id)
        withdraw(id)
    }

    private suspend fun withdraw(id: String) {
        _state.update { old ->
            old.copy(messages = old.messages.map { if (it.id == id) it.copy(deleted = true, text = "", song = null) else it })
        }
        loadConversations()
    }

    // ==================== 动态 / 播放 ====================
    fun loadFeed() {
        if (_state.value.feedLoading) return
        _state.update { it.copy(feedLoading = true, feedError = null) }
        // 正在听是锦上添花，取不到不影响动态
        session.launch {
            attempt { repo.friendsListening() }.onSuccess { rows -> _state.update { it.copy(listening = rows) } }
        }
        session.launch {
            attempt { repo.feed() }
                .onSuccess { rows -> _state.update { it.copy(feed = rows, feedLoading = false) } }
                .onFailure { error ->
                    val text = reason(error, tr("动态加载失败"))
                    _state.update { it.copy(feedLoading = false, feedError = text) }
                    // 有旧内容占着位置，原因没处放，弹一下
                    if (_state.value.feed.isNotEmpty()) toast(text)
                }
        }
    }

    /** 一起听：放对方正在听的歌，从对方现在的进度开始。 */
    fun listenTogether(entry: SocialListening) {
        val song = entry.song ?: return
        val position = entry.positionAt(System.currentTimeMillis())
        // 对方这首快放完了，跳到末尾等于没放，不如从头听
        val ending = entry.durationMs > 0 && position > entry.durationMs - 3_000
        host.play(listOf(song.toSong()), positionMs = if (ending) 0 else position)
        toast(tr("正在和 {name} 一起听", "name" to (entry.user?.displayName ?: tr("好友"))))
    }

    fun play(song: SocialSong, positionMs: Long = 0) = host.play(listOf(song.toSong()), positionMs = positionMs)

    fun playPlaylist(playlist: SocialPlaylist, index: Int = 0) = host.play(playlist.songs.map { it.toSong() }, index)

    /** 把别人公开的歌单存一份到自己的歌单里，以后和原来的互不影响。 */
    fun keepPlaylist(playlist: SocialPlaylist) {
        host.keepPlaylist(playlist.name, playlist.songs.map { it.toSong() })
        toast(tr("已存到我的歌单"))
    }

    // ==================== 找人 / 关注 ====================
    fun search(query: String) {
        searchJob?.cancel()
        val clean = query.trim()
        val valid = clean.length >= 2
        _state.update {
            it.copy(searchResults = emptyList(), searching = valid, searchNote = if (valid) null else tr("至少输入 2 个字符"))
        }
        if (!valid) return
        searchJob = session.launch {
            attempt { repo.searchUsers(clean) }
                .onSuccess { rows ->
                    learn(rows)
                    _state.update {
                        it.copy(searchResults = rows, searching = false, searchNote = if (rows.isEmpty()) tr("没有找到用户") else null)
                    }
                }
                .onFailure { error -> _state.update { it.copy(searching = false, searchNote = reason(error, tr("搜索失败"))) } }
        }
    }

    /** 刚从服务器拿到的关注关系最准，各处都照它显示。 */
    private fun learn(people: List<SocialProfile>) =
        _state.update { old -> old.copy(follows = old.follows + people.associate { it.id to it.isFollowing }) }

    fun toggleFollow(person: SocialProfile) = act {
        val following = repo.follow(person.id, !_state.value.isFollowing(person)).following
        _state.update { it.copy(follows = it.follows + (person.id to following)) }
        toast(if (following) tr("已关注") else tr("已取消关注"))
        // 关注关系变了，对方公开给你的内容可能也变了
        reloadProfile(person.id)
    }

    fun toggleBlock(person: SocialProfile) = act {
        val blocked = !person.blockedByYou
        repo.block(person.id, blocked)
        // 拉黑会同时解除双方的关注
        _state.update { it.copy(follows = it.follows + (person.id to false)) }
        toast(if (blocked) tr("已拉黑") else tr("已取消拉黑"))
        reloadProfile(person.id)
    }

    // ==================== 主页弹窗 ====================
    private fun open(panel: SocialPanel) {
        _state.update { it.copy(panels = it.panels + panel) }
        load(panel)
    }

    fun openProfile(userId: String) {
        if (userId.isNotBlank()) open(SocialPanel.Profile(++lastKey, userId))
    }

    fun openMyProfile() = openProfile(userId)

    fun openPeople(person: SocialProfile, followers: Boolean) = open(SocialPanel.People(++lastKey, person, followers))

    fun openPlaylist(id: String) = open(SocialPanel.Playlist(++lastKey, id))

    fun openPrivacy() = open(SocialPanel.Privacy(++lastKey))

    fun closePanels() = _state.update { it.copy(panels = emptyList()) }

    /** 返回上一层；看过别的页回来，关注数、公开的内容可能都变了，重新读一遍。 */
    fun back() {
        _state.update { it.copy(panels = it.panels.dropLast(1)) }
        (_state.value.panels.lastOrNull() as? SocialPanel.Profile)?.let(::load)
    }

    fun retryPanel() {
        val panel = _state.value.panels.lastOrNull() ?: return
        val clean = when (panel) {
            is SocialPanel.Profile -> panel.copy(error = null)
            is SocialPanel.People -> panel.copy(error = null)
            is SocialPanel.Playlist -> panel.copy(error = null)
            is SocialPanel.Privacy -> panel.copy(error = null)
        }
        _state.update { old -> old.copy(panels = old.panels.map { if (it.key == panel.key) clean else it }) }
        load(clean)
    }

    /** 只改还开着的那一层；等的时候已经关掉的就不管了。 */
    private inline fun <reified T : SocialPanel> change(panel: T, crossinline edit: (T) -> T) = _state.update { old ->
        old.copy(panels = old.panels.map { if (it.key == panel.key && it is T) edit(it) else it })
    }

    private fun load(panel: SocialPanel) {
        when (panel) {
            is SocialPanel.Profile -> session.launch {
                attempt { repo.profile(panel.userId) }
                    .onSuccess { profile ->
                        learn(listOf(profile))
                        change(panel) { it.copy(profile = profile, error = null) }
                        // 登录时没读到（断网），换头像框前补上
                        if (profile.isSelf && _state.value.preferences == null) attempt { readPreferences() }
                    }
                    // 已经有内容了就留着旧的
                    .onFailure { error ->
                        change(panel) { if (it.profile == null) it.copy(error = reason(error, tr("资料加载失败"))) else it }
                    }
            }
            is SocialPanel.People -> loadPeople(panel.key)
            is SocialPanel.Playlist -> session.launch {
                attempt { repo.playlist(panel.playlistId) }
                    .onSuccess { playlist -> change(panel) { it.copy(playlist = playlist, error = null) } }
                    .onFailure { error -> change(panel) { it.copy(error = reason(error, tr("操作失败"))) } }
            }
            is SocialPanel.Privacy -> session.launch {
                attempt { readPreferences() }
                    .onFailure { error -> change(panel) { it.copy(error = reason(error, tr("设置加载失败"))) } }
            }
        }
    }

    /** 关注列表露出了末尾，接着读下一页。 */
    fun loadPeople(key: Int) {
        val panel = _state.value.panels.firstOrNull { it.key == key } as? SocialPanel.People ?: return
        if (panel.loading || !panel.more || panel.error != null) return
        change(panel) { it.copy(loading = true) }
        session.launch {
            attempt { repo.people(panel.person.id, panel.followers, panel.offset) }
                .onSuccess { page ->
                    learn(page.users)
                    change(panel) {
                        it.copy(
                            // 翻页途中有人关注或取关，后一页会和前一页有重复
                            users = (it.users + page.users).distinctBy(SocialProfile::id),
                            offset = panel.offset + SocialRepository.PAGE,
                            more = page.more,
                            loading = false
                        )
                    }
                }
                .onFailure { error -> change(panel) { it.copy(loading = false, error = reason(error, tr("操作失败"))) } }
        }
    }

    private fun reloadProfile(userId: String) =
        _state.value.panels.filter { it is SocialPanel.Profile && it.userId == userId }.forEach(::load)

    // ==================== 隐私设置 / 头像框 / 公开歌单 ====================
    private suspend fun readPreferences() = accept(repo.preferences())

    fun refreshPreferences() {
        if (_state.value.started) session.launch { attempt { readPreferences() } }
    }

    /** 送头像框只在一次回答里说，不管是哪次请求带回来的都要记下。 */
    private fun accept(resp: SocialPreferencesResp) = _state.update { old ->
        old.copy(
            preferences = resp.preferences,
            frameGift = resp.frameNew.takeIf { avatarFrameName(it) != null } ?: old.frameGift
        )
    }

    /** 改一项隐私设置：[key] 是 [SocialPreferences.DM_POLICY] 或 SocialScope 里的一类。 */
    fun setPreference(key: String, value: String) = save(key, value) { toast(tr("隐私设置已保存")) }

    /** 换上头像框，空的是摘下。 */
    fun wearFrame(frame: String) {
        if (frame != _state.value.preferences?.frame) save(SocialPreferences.FRAME, frame) { reloadProfile(userId) }
    }

    fun clearFrameGift() = _state.update { it.copy(frameGift = null) }

    private fun save(key: String, value: String, done: () -> Unit) {
        if (_state.value.savingPreferences) return
        _state.update { it.copy(savingPreferences = true) }
        act(tr("保存失败")) {
            accept(repo.savePreference(key, value))
            done()
        }.invokeOnCompletion { _state.update { it.copy(savingPreferences = false) } }
    }

    /** 打开公开窗口。先问清楚现在公开着没有、给谁看，再让人改。 */
    fun openPublish(playlistId: String) {
        if (!_state.value.started) return toast(tr("登录后才能公开歌单。"))
        runPublish(PublishState(playlistId), close = false) {
            if (_state.value.published == null) playlists.reload()
            if (_state.value.preferences == null) readPreferences()
        }
    }

    fun closePublish() = _state.update { it.copy(publishing = null) }

    fun publish(description: String) {
        val current = _state.value.publishing ?: return
        val playlist = local.playlists.firstOrNull { it.id == current.playlistId } ?: return closePublish()
        val update = playlists.isPublished(playlist.id)
        runPublish(current) {
            playlists.publish(playlist, description.trim())
            toast(if (update) tr("已保存") else tr("歌单已公开"))
        }
    }

    fun unpublish() {
        val current = _state.value.publishing ?: return
        runPublish(current) {
            playlists.unpublish(current.playlistId)
            toast(tr("已取消公开"))
        }
    }

    /** 从自己的公开歌单页取消公开；本机已经没有这个歌单了也能取消。 */
    fun unpublish(playlist: SocialPlaylist) = act {
        playlists.unpublish(playlist.localId)
        toast(tr("已取消公开"))
        back()
    }

    private fun runPublish(from: PublishState, close: Boolean = true, work: suspend () -> Unit) {
        if (_state.value.publishing?.busy == true) return
        _state.update { it.copy(publishing = from.copy(busy = true, error = null)) }
        session.launch {
            val failure = attempt { work() }.exceptionOrNull()
            _state.update { old ->
                val open = old.publishing?.takeIf { it.playlistId == from.playlistId } ?: return@update old
                old.copy(
                    publishing = when {
                        failure != null -> open.copy(busy = false, error = reason(failure, tr("操作失败")))
                        close -> null
                        else -> open.copy(busy = false, ready = true)
                    }
                )
            }
        }
    }

    // ==================== 分享 ====================
    fun openShareComposer(song: Song?) {
        if (song == null) return toast(tr("当前没有播放歌曲"))
        _state.update { it.copy(shareComposer = song, shareResult = null, shareError = null) }
    }

    fun closeShareComposer() =
        _state.update { it.copy(shareComposer = null, shareResult = null, shareError = null, shareBusy = false) }

    fun createShare(
        song: Song,
        messageText: String,
        options: ShareOptions,
        lyric: String,
        progress: SocialProgress?
    ) {
        _state.update { it.copy(shareBusy = true, shareError = null) }
        session.launch {
            attempt {
                repo.createShare(
                    ShareRequest(
                        song = SocialSong.from(song),
                        platform = platformLabel(song),
                        message = messageText.take(200),
                        options = options,
                        lyricSnippet = if (options.lyric) lyric.take(300) else "",
                        progress = if (options.progress) progress else null
                    )
                )
            }.onSuccess { share ->
                _state.update { it.copy(shareBusy = false, shareResult = share) }
            }.onFailure { error ->
                _state.update { it.copy(shareBusy = false, shareError = reason(error, tr("分享创建失败"))) }
            }
        }
    }

    fun openShareToken(token: String) = act(tr("分享加载失败")) {
        val share = repo.share(token)
        if (share.revoked) return@act toast(tr("分享已失效"))
        play(share.song, share.progress?.positionMs ?: 0)
        toast(tr("正在播放分享歌曲"))
    }

    // ==================== 实时与轮询 ====================
    /** 登录了并且在前台时保持推送连接、定时对一次；否则都停下。 */
    private fun goLive() {
        liveJob?.cancel()
        connection?.close()
        _state.update { it.copy(sseConnected = false) }
        if (!foreground || !_state.value.started) return
        liveJob = session.launch {
            launch { poll() }
            launch { listen() }
        }
    }

    private suspend fun poll() {
        var ticks = 0
        while (true) {
            delay(10_000)
            // 推送连着的时候，一分钟对一次就够了
            if (_state.value.sseConnected && ++ticks % 6 != 0) continue
            loadConversations()
            loadNewMessages()
        }
    }

    private suspend fun listen() {
        // 收到的事件交给这次登录去处理，不挂在连接上：连接一断，挂在上面还没轮到的就跟着丢了
        val login = session
        var failures = 0
        while (true) {
            attempt {
                val opened = connect()
                connection = opened
                withContext(Dispatchers.IO) {
                    opened.use {
                        it.read { event, data ->
                            if (event == "ready") failures = 0
                            login.launch { onEvent(event, data) }
                        }
                    }
                }
            }
            _state.update { it.copy(sseConnected = false) }
            delay((1_000L shl failures.coerceAtMost(6)).coerceAtMost(60_000))
            failures += 1
        }
    }

    private suspend fun onEvent(event: String, data: String) {
        when (event) {
            "ready" -> {
                _state.update { it.copy(sseConnected = true) }
                // 断线期间错过的都补上
                session.launch { loadConversations() }
                session.launch { loadNewMessages(all = true) }
                if (_state.value.published == null) session.launch { attempt { playlists.reload() } }
            }
            "message" -> decode<SocialMessageEvent>(data)?.let { onMessage(it) }
            "messageDeleted" -> decode<SocialMessageDeletedEvent>(data)?.let { withdraw(it.messageId) }
            "follow" -> toast(tr("有新粉丝关注了你"))
        }
    }

    private inline fun <reified T> decode(data: String): T? = runCatching { json.decodeFromString<T>(data) }.getOrNull()

    private suspend fun onMessage(event: SocialMessageEvent) {
        val message = event.message ?: return
        val updated = event.conversation
        if (updated != null) {
            listRequest += 1
            setConversations(listOf(updated) + _state.value.conversations.filter { it.id != updated.id })
        }
        if (_state.value.active?.id == message.conversationId) {
            merge(listOf(message))
            if (!message.owned) markRead()
        }
        if (updated == null) loadConversations()
    }

    override fun onCleared() {
        stop()
        super.onCleared()
    }
}
