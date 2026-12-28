package top.nekoh2o.player.data.local

import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.StandardOpenOption
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalMediaTest {
    private fun sample(size: Int) = ByteArray(size) { ((it * 31L + it / 251) % 256).toByte() }

    private fun fingerprint(bytes: ByteArray): String {
        val file = Files.createTempFile("sample", ".bin")
        try {
            Files.write(file, bytes)
            return FileChannel.open(file, StandardOpenOption.READ).use(::mediaFingerprint)
        } finally {
            Files.delete(file)
        }
    }

    /** 桌面端的测试用的是同一组数，两边算出来不一样就认不出对方的文件。 */
    @Test fun `the fingerprint is the same as on the desktop`() {
        mapOf(
            1000 to "f4565e7f8c4ef5bd3123413ded998454",
            196608 to "8e5bdaa46cbe49341b0e553a700b48b6",
            196609 to "95009b29ac5931ca492654a42e248d21",
            1000003 to "00686d45a3a1fa4c416cc634ed728566"
        ).forEach { (size, expected) -> assertEquals("$size", expected, fingerprint(sample(size))) }
    }

    @Test fun `any sampled part or the size changes the fingerprint`() {
        val bytes = sample(1_000_003)
        val original = fingerprint(bytes)
        for (at in listOf(0, bytes.size / 2, bytes.size - 1)) {
            assertNotEquals("$at", original, fingerprint(bytes.copyOf().also { it[at] = (it[at] + 1).toByte() }))
        }
        assertNotEquals(original, fingerprint(bytes.copyOf(bytes.size - 1)))
    }

    /** 几个 GB 的视频也只读三小段。 */
    @Test fun `a huge file is only sampled`() {
        val size = 8L * 1024 * 1024 * 1024
        val places = sortedSetOf<Long>()
        val hash = mediaFingerprint(size) { buffer, at ->
            buffer.remaining().coerceAtMost(4096).also { count ->
                repeat(count) { buffer.put(7) }
                places += at
            }
        }
        assertTrue(LocalMedia.isFingerprint(hash))
        val sample = 64 * 1024L
        assertEquals(listOf(0L, size / 2 - sample / 2, size - sample).flatMap { start -> (start until start + sample step 4096).toList() }, places.toList())
    }

    @Test fun `file names give a title and an artist`() {
        assertEquals("夜曲" to "猫", guessFromName("猫 - 夜曲.flac"))
        assertEquals("夜曲" to "", guessFromName("夜曲.flac"))
        assertEquals(".flac" to "", guessFromName(".flac"))
        assertTrue(isMediaName("a.MP3") && isMediaName("b.mkv"))
        assertFalse(isMediaName("cover.jpg") || isMediaName(".hidden.mp3") || isMediaName("mp3"))
    }

    @Test fun `music shows its own bitrate and depth`() {
        val tags = MediaTags(
            title = "夜曲", artist = "猫", album = "十一月", duration = 225_400, bitrate = 3_000_000, hasAudio = true,
            codec = "audio/flac", audioBitrate = 2_800_123, sampleRate = 96_000, bitDepth = 24
        )
        val media = tags.describe("x.flac", 98_300_000)
        assertEquals("96 kHz · 24 bit · 2800 kbps", media.quality)
        assertEquals("FLAC · 96 kHz · 24 bit · 2800 kbps · 03:45 · 93.75MB", media.summary)
        assertEquals("夜曲" to "猫", tags.names("别的 - 名字.flac"))
        assertEquals("名字" to "别的", MediaTags().names("别的 - 名字.flac"))
        assertEquals("有损的没有位深", 0, tags.copy(codec = "audio/mpeg").describe("x.mp3", 1).bitDepth)
        assertEquals("读不出内容也有格式", "APE", MediaTags().describe("x.ape", 1).format)
    }

    @Test fun `video shows its resolution, and a silent picture-less mp4 counts as music`() {
        val video = MediaTags(duration = 3_725_000, bitrate = 5_000_000, hasVideo = true, hasAudio = true, width = 1920, height = 1080,
            codec = "audio/mp4a-latm", audioBitrate = 128_000, sampleRate = 44_100)
        val media = video.describe("猫.mp4", 1)
        assertTrue(media.isVideo)
        assertEquals("1920×1080 · 44.1 kHz · 5000 kbps", media.quality)
        assertEquals("1:02:05", media.clock)
        assertEquals("MP4", media.format)
        assertFalse(video.copy(hasVideo = false).describe("猫.mp4", 1).isVideo)
        assertTrue("一点都读不出来的按扩展名算", MediaTags().describe("猫.rmvb", 1).isVideo)
    }
}
