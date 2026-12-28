package top.nekoh2o.player.ui.viewmodel

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.model.AlbumItem
import top.nekoh2o.player.data.model.ArtistItem
import top.nekoh2o.player.data.model.PersonalizedItem
import top.nekoh2o.player.data.model.SearchType
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.CitSource
import top.nekoh2o.player.data.repo.KugouRepository
import top.nekoh2o.player.data.repo.MusicRepository
import top.nekoh2o.player.data.plugins.PluginMusicRepository
import top.nekoh2o.player.data.plugins.PluginStore
import java.io.IOException
import top.nekoh2o.player.data.attempt

/**
 * 搜索功能 ViewModel
 * 负责：关键词搜索、搜索建议、推荐歌单/歌曲
 */
class SearchViewModel(app: Application) : AndroidViewModel(app) {

    private val repo = MusicRepository()
    private val kgRepo = KugouRepository()
    private val pluginRepo = PluginMusicRepository()

    private var suggestJob: Job? = null
    private var searchOffset = 0
    private var searchKeyword = ""
    private var page = 0

    /**
     * 搜索建议（防抖 300ms）
     */
    fun getSuggestions(
        query: String,
        selected: String,
        onResult: (List<String>) -> Unit
    ) {
        val musicSource = CitSource.searchSource(selected)
        suggestJob?.cancel()
        if (query.trim().length < 2) {
            onResult(emptyList())
            return
        }
        suggestJob = viewModelScope.launch {
            delay(300)
            val suggestions = if (musicSource == "kugou") {
                runCatching { kgRepo.searchSuggest(query.trim()) }.getOrDefault(emptyList())
            } else if (PluginStore.isPluginSource(musicSource)) {
                emptyList()
            } else {
                runCatching { repo.suggest(query.trim()) }.getOrDefault(emptyList())
            }
            onResult(suggestions)
        }
    }

    /** 从头搜索。取不到时 [SearchResult.error] 说明原因，和「没有结果」分开。 */
    suspend fun search(keyword: String, searchType: SearchType, musicSource: String): SearchResult {
        val kw = keyword.trim()
        if (kw.isEmpty()) return SearchResult()
        searchKeyword = kw
        searchOffset = 0
        page = 0
        return next(searchType, musicSource)
    }

    /** 接着上次搜索的后面加载。没取到时还能再试。 */
    suspend fun loadMore(searchType: SearchType, musicSource: String): SearchResult = next(searchType, musicSource)

    private suspend fun next(type: SearchType, source: String): SearchResult = attempt {
        fetch(type, CitSource.searchSource(source), page + 1).let { it.copy(songs = CitSource.tag(source, it.songs)) }
    }
        .onSuccess {
            page++
            searchOffset += it.songs.size + it.artists.size + it.albums.size
        }
        .getOrElse { SearchResult(hasMore = page > 0, error = it.message?.ifBlank { null } ?: tr("搜索没有成功")) }

    private suspend fun fetch(type: SearchType, source: String, page: Int): SearchResult = when {
        CitSource.searchesItself(source) -> {
            if (type != SearchType.SONG) throw IOException(tr("此音源仅支持单曲搜索"))
            SearchResult(songs = CitSource.shared.search(source, searchKeyword))
        }
        PluginStore.isPluginSource(source) -> {
            if (type != SearchType.SONG) throw IOException(tr("此音源仅支持单曲搜索"))
            pluginRepo.search(source, searchKeyword, page).let { SearchResult(songs = it.songs, hasMore = it.hasMore) }
        }
        type == SearchType.ARTIST -> repo.searchArtist(searchKeyword, searchOffset).let { SearchResult(artists = it, hasMore = it.size >= PAGE) }
        type == SearchType.ALBUM -> repo.searchAlbum(searchKeyword, searchOffset).let { SearchResult(albums = it, hasMore = it.size >= PAGE) }
        else -> (if (source == "kugou") kgRepo.search(searchKeyword, page) else repo.search(searchKeyword, searchOffset))
            .let { SearchResult(songs = it, hasMore = it.size >= PAGE) }
    }

    /**
     * 加载推荐歌单和歌曲
     */
    suspend fun loadRecommendations(selected: String): RecommendResult {
        val musicSource = CitSource.searchSource(selected)
        if (PluginStore.isPluginSource(musicSource)) return RecommendResult()
        return if (musicSource == "kugou") {
            val songs = runCatching { kgRepo.getRecommendSongs() }.getOrDefault(emptyList())
            RecommendResult(songs = CitSource.tag(selected, songs))
        } else {
            val playlists = runCatching { repo.personalizedPlaylists() }.getOrDefault(emptyList())
            val songs = runCatching { repo.recommendSongs() }.getOrDefault(emptyList())
            RecommendResult(playlists = playlists, songs = CitSource.tag(selected, songs))
        }
    }

    /**
     * 获取歌手热门歌曲
     */
    suspend fun getArtistTopSongs(artistId: Long): Result<List<Song>> = attempt { repo.artistTopSongs(artistId) }

    /**
     * 获取专辑详情
     */
    suspend fun getAlbumDetail(albumId: Long): Result<List<Song>> = attempt { repo.albumSongs(albumId) }

    /**
     * 获取歌单详情
     */
    suspend fun getPlaylistDetail(playlistId: Long): Result<List<Song>> = attempt { repo.playlistTracks(playlistId) }

    private companion object {
        const val PAGE = 30
    }
}

/**
 * 搜索结果
 */
data class SearchResult(
    val songs: List<Song> = emptyList(),
    val artists: List<ArtistItem> = emptyList(),
    val albums: List<AlbumItem> = emptyList(),
    val hasMore: Boolean = false,
    val error: String? = null
) {
    val isEmpty get() = songs.isEmpty() && artists.isEmpty() && albums.isEmpty()
}

/**
 * 推荐结果
 */
data class RecommendResult(
    val playlists: List<PersonalizedItem> = emptyList(),
    val songs: List<Song> = emptyList()
)
