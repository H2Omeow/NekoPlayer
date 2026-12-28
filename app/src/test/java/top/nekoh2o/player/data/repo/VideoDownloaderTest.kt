package top.nekoh2o.player.data.repo

import java.io.File
import java.io.IOException
import java.util.concurrent.CopyOnWriteArraySet
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import top.nekoh2o.player.data.bilibili.BiliSubtitle
import top.nekoh2o.player.data.bilibili.DanmakuAss
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.Mp4Merge
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.bilibili.SubtitleSrt
import top.nekoh2o.player.lyric.SubtitleCue

class VideoDownloaderTest {
    @get:Rule val temp = TemporaryFolder()
    private lateinit var downloader: VideoDownloader
    private lateinit var saved: File
    private lateinit var cache: File
    private val referers = CopyOnWriteArraySet<String?>()
    /** 有哪几种字幕；null 是取不到。 */
    @Volatile private var tracks: List<BiliSubtitle>? = emptyList()

    private fun line(ms: Long, text: String, mode: Int = 1, color: Int = 0xffffff) = DanmakuItem(ms, ms, mode, 25, color, text)

    @Before fun setUp() {
        saved = temp.newFolder("saved")
        cache = temp.newFolder("cache")
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val request = chain.request()
            referers += request.header("Referer")
            val path = request.url.encodedPath
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1).message("")
                .code(if (path == "/missing") 403 else 200)
                .body("data $path".toResponseBody()).build()
        }.build()
        val base = "http://127.0.0.1"
        downloader = VideoDownloader(
            cache = cache,
            http = http,
            playUrl = { _, _, _ -> PlaySource("$base/missing", 64, "720P", "$base/video", audioUrl = "$base/audio", codecId = 7) },
            danmaku = { _, _, _ -> listOf(line(1000, "你好")) },
            target = {
                VideoDownloadTarget { name, _, write ->
                    val file = DeviceDownloads.freeFile(saved, name)
                    try { file.outputStream().use(write) } catch (e: IOException) { file.delete(); throw e }
                    file.name
                }
            },
            subtitles = { _, _, _ -> SubtitleSrt.pick(tracks ?: throw IOException("网络不好")).map { SubtitleSrt.suffix(it) to listOf(SubtitleCue(1.5, 3.0, it.language)) } }
        )
    }

    private fun run(choice: VideoDownloadChoice): VideoDownloadTask = runBlocking {
        downloader.add(VideoDownloadRequest("BV1", 1, 2, "示例", 10, 80, choice))
        val id = downloader.tasks.value.last().id
        withTimeout(10_000) {
            downloader.tasks.first { list -> list.first { it.id == id }.phase in setOf(VideoDownloadPhase.DONE, VideoDownloadPhase.FAILED) }
        }.first { it.id == id }
    }

    @Test fun `分开存时每样一个文件，主地址不通会换备用`() {
        val task = run(VideoDownloadChoice(danmaku = true, merge = false))
        assertEquals(null, task.error)
        assertEquals(setOf("示例 [BV1]（无声）.mp4", "示例 [BV1].m4a", "示例 [BV1].ass"), saved.list()!!.toSet())
        assertEquals("data /video", File(saved, task.files.first()).readText())
        assertEquals(setOf<String?>("https://www.bilibili.com/"), referers.toSet())
    }

    @Test fun `只要声音就只下声音，重名不覆盖`() {
        run(VideoDownloadChoice(video = false))
        assertEquals(listOf("示例 [BV1] (2).m4a"), run(VideoDownloadChoice(video = false)).files)
        assertEquals(2, saved.list()!!.size)
    }

    private fun track(language: String, translated: Boolean = false) = BiliSubtitle(language, language, "x", translated)

    @Test fun `字幕每种语言存一份，和弹幕分得开，机器翻译的不要`() {
        tracks = listOf(track("zh-Hans"), track("zh-Hant"), track("en-US"), track("ai-zh"), track("ai-ja", translated = true))
        val task = run(VideoDownloadChoice(video = false, danmaku = true))
        assertEquals(null, task.error)
        assertEquals(listOf("m4a", "ass", "zh-CN.srt", "zh-TW.srt", "en.srt").map { "示例 [BV1].$it" }.toSet(), saved.list()!!.toSet())
        assertEquals("1\n00:00:01,500 --> 00:00:03,000\nzh-Hans\n\n", File(saved, "示例 [BV1].zh-CN.srt").readText())
    }

    @Test fun `没有字幕照常下载，没取到也不连累视频，关掉就不问`() {
        assertEquals(null, run(VideoDownloadChoice(video = false)).error)
        tracks = null
        val failed = run(VideoDownloadChoice(video = false))
        assertEquals(VideoDownloadPhase.DONE to 1, failed.phase to failed.files.size)
        assertTrue(failed.error!!.contains("字幕"))
        assertEquals(null, run(VideoDownloadChoice(video = false, subtitles = false)).error)
    }

    @Test fun `只要字幕而视频没有，就说没有`() {
        val task = run(VideoDownloadChoice(video = false, audio = false))
        assertEquals(VideoDownloadPhase.FAILED to "这个视频没有字幕", task.phase to task.error)
    }

    @Test fun `SRT 的时间和空行`() {
        assertEquals(
            "1\n01:01:01,000 --> 01:01:02,500\n第一行\n第二行\n\n2\n01:01:05,000 --> 01:01:05,000\n后面\n\n",
            SubtitleSrt.write(listOf(SubtitleCue(3661.0004, 3662.5, " 第一行\n\n第二行 "), SubtitleCue(3663.0, 3664.0, " "), SubtitleCue(3665.0, 3664.0, "后面")))
        )
        assertEquals("srt", SubtitleSrt.suffix(BiliSubtitle("generated", "", "", cues = emptyList())))
        assertEquals("只有机器翻译的也要", 1, SubtitleSrt.pick(listOf(track("ai-en", translated = true))).size)
    }

    @Test fun `合不了就说明原因，不留坏文件，移除时清掉临时文件`() {
        val task = run(VideoDownloadChoice())
        assertEquals(VideoDownloadPhase.FAILED, task.phase)
        assertTrue(task.error!!.contains("合并"))
        assertEquals(0, saved.list()!!.size)
        assertEquals(1, cache.list()!!.size)
        downloader.remove(task)
        runBlocking { withTimeout(5_000) { while (cache.list()!!.isNotEmpty()) delay(20) } }
        assertTrue(downloader.tasks.value.isEmpty())
    }

    @Test fun `文件名去掉不能用的字符，也不会太长`() {
        assertEquals("a_b_c_ [BV1]", VideoDownloader.fileName("a/b:c?", "BV1"))
        assertEquals("BV1", VideoDownloader.fileName("", "BV1"))
        assertTrue(VideoDownloader.fileName("😀".repeat(300), "BV1").toByteArray().size < 200)
    }

    @Test fun `弹幕的位置、颜色和时间`() {
        val ass = DanmakuAss.write(listOf(line(61_500, "红{字}", color = 0xff0000), line(1000, "顶部", mode = 5), line(1000, "代码", mode = 8)))
        assertTrue(ass.contains("Dialogue: 0,0:00:01.00,0:00:05.50,Danmaku,,0,0,0,,{\\an8\\pos(960,0)\\fs45}顶部"))
        assertTrue(ass.contains("0:01:01.50,0:01:10.50"))
        assertTrue("ASS 的颜色是蓝绿红的顺序", ass.contains("\\c&H0000FF&"))
        assertTrue(ass.contains("红｛字｝"))
        assertFalse(ass.contains("代码"))
        val rows = Regex("\\\\move\\(1920,(\\d+),").findAll(DanmakuAss.write(List(100) { line(1000, "弹幕$it") })).map { it.groupValues[1] }.toList()
        assertEquals(rows.size, rows.toSet().size)
        assertTrue(rows.size in 10..20)
    }

    @Test fun `画面和声音合成一个文件，内容一帧不差`() {
        fun tool(vararg command: String): String? = try {
            val process = ProcessBuilder(*command).redirectErrorStream(true).start()
            val text = process.inputStream.bufferedReader().readText()
            if (process.waitFor() == 0) text else "failed: $text"
        } catch (_: IOException) { null }
        assumeTrue("这台机器没有 ffmpeg", tool("ffmpeg", "-version")?.startsWith("ffmpeg") == true)
        val video = File(temp.root, "v.m4s")
        val audio = File(temp.root, "a.m4s")
        fun make(input: String, out: File, vararg codec: String) = assertEquals("", tool(
            "ffmpeg", "-v", "error", "-f", "lavfi", "-i", input, *codec,
            "-movflags", "+dash+frag_keyframe", "-frag_duration", "2000000", "-f", "mp4", out.path
        ))
        make("testsrc=d=8:s=320x180:r=25", video, "-c:v", "mpeg4", "-g", "25")
        make("sine=d=8", audio, "-c:a", "aac")
        val merged = File(temp.root, "out.mp4")
        merged.outputStream().use { Mp4Merge.merge(video, audio, it) }
        fun hash(file: File, stream: String) = tool("ffmpeg", "-v", "error", "-i", file.path, "-map", "0:$stream", "-c", "copy", "-f", "md5", "-")
        assertEquals(hash(video, "v"), hash(merged, "v"))
        assertEquals(hash(audio, "a"), hash(merged, "a"))
        assertEquals("", tool("ffmpeg", "-v", "error", "-i", merged.path, "-f", "null", "-"))
    }
}
