package top.nekoh2o.player.data.cloud

import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudTransfersTest {
    private val folder: File = Files.createTempDirectory("cloud").toFile()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val remote = FakeRemote()
    private val saved = mutableMapOf<String, ByteArray>()

    private fun queue(source: ByteArray = ByteArray(0)) = CloudTransfers(
        remote, folder, open = { ByteArrayInputStream(source) },
        keep = { name, file -> saved[name] = file.readBytes(); "content://$name" }, scope = scope
    )

    @After fun tearDown() {
        scope.cancel()
        folder.deleteRecursively()
    }

    private fun waitFor(what: String, check: () -> Boolean) {
        val end = System.currentTimeMillis() + 10_000
        while (!check()) {
            if (System.currentTimeMillis() > end) throw AssertionError("timed out: $what")
            Thread.sleep(10)
        }
    }

    private fun CloudTransfers.reach(phase: TransferPhase): CloudTransfer {
        waitFor("$phase") { tasks.value.firstOrNull()?.phase == phase }
        return tasks.value.first()
    }

    @Test fun downloadsChunkByChunkAndSavesTheWholeFile() {
        val transfers = queue()
        transfers.download("a.bin", remote.data.size.toLong(), fileId = "f1")
        val done = transfers.reach(TransferPhase.DONE)
        assertArrayEquals(remote.data, saved["a.bin"])
        assertEquals(listOf(0L, 100L, 200L), remote.offsets)
        assertEquals("content://a.bin", done.uri)
        assertFalse(File(folder, "${done.id}.part").exists())
    }

    @Test fun aBrokenChunkStartsOverFromItsBeginning() {
        remote.breakOnce = 100L
        val transfers = queue()
        transfers.download("a.bin", remote.data.size.toLong(), fileId = "f1")
        transfers.reach(TransferPhase.DONE)
        assertEquals(listOf(0L, 100L, 100L, 200L), remote.offsets)
        assertArrayEquals(remote.data, saved["a.bin"])
    }

    @Test fun quotaStopsTheDownloadUntilTheUserResumes() {
        remote.quotaAt = 100L
        val transfers = queue()
        transfers.download("a.bin", remote.data.size.toLong(), shareToken = "share-token")
        val stopped = transfers.reach(TransferPhase.QUOTA)
        assertEquals(100L, stopped.transferred)
        assertEquals(1234L, stopped.resetAt)
        assertNull(saved["a.bin"])
        Thread.sleep(200)
        assertEquals(listOf(0L, 100L), remote.offsets)

        remote.quotaAt = -1
        transfers.resumeQuota()
        transfers.reach(TransferPhase.DONE)
        assertEquals(listOf(0L, 100L, 100L, 200L), remote.offsets)
        assertArrayEquals(remote.data, saved["a.bin"])
    }

    @Test fun unfinishedDownloadsComeBackPausedAndContinue() {
        remote.quotaAt = 200L
        val first = queue()
        first.download("a.bin", remote.data.size.toLong(), fileId = "f1")
        first.reach(TransferPhase.QUOTA)
        waitFor("saved record") { File(folder, "tasks.json").readText().contains("QUOTA") }

        remote.quotaAt = -1
        val second = queue()
        val task = second.tasks.value.single()
        assertEquals(TransferPhase.PAUSED, task.phase)
        assertEquals(200L, task.transferred)
        second.resume(task)
        second.reach(TransferPhase.DONE)
        assertArrayEquals(remote.data, saved["a.bin"])
        assertEquals(1, queue().tasks.value.size)
    }

    @Test fun publicFilesDownloadFromThePublicLibrary() {
        val transfers = queue()
        transfers.download("a.bin", remote.data.size.toLong(), publicId = "p1")
        transfers.reach(TransferPhase.DONE)
        assertEquals(setOf("null/null/p1"), remote.sources.toSet())
        assertArrayEquals(remote.data, saved["a.bin"])
    }

    @Test fun theSameFileFromTwoPlacesIsTwoDownloads() {
        remote.quotaAt = 0L
        val transfers = queue()
        transfers.download("a.bin", 250, publicId = "p1")
        transfers.download("a.bin", 250, fileId = "f1")
        transfers.download("a.bin", 250, publicId = "p1")
        assertEquals(2, transfers.tasks.value.size)
    }

    @Test fun removingADownloadDeletesThePartialFile() {
        remote.quotaAt = 100L
        val transfers = queue()
        transfers.download("a.bin", remote.data.size.toLong(), fileId = "f1")
        val task = transfers.reach(TransferPhase.QUOTA)
        assertTrue(File(folder, "${task.id}.part").exists())
        transfers.remove(task)
        waitFor("partial deleted") { !File(folder, "${task.id}.part").exists() }
        assertTrue(transfers.tasks.value.isEmpty())
    }

    @Test fun aThumbnailThatFailsNeverHurtsTheUpload() {
        for (after in listOf<suspend (CloudTransfer) -> Boolean>({ throw IOException("x") }, { true })) {
            val seen = java.util.concurrent.CopyOnWriteArrayList<String?>()
            val transfers = CloudTransfers(
                remote, File(folder, "u"), open = { ByteArrayInputStream(ByteArray(3)) }, keep = { _, _ -> "" }, scope = scope,
                after = { seen += it.fileId; after(it) }
            )
            transfers.upload("content://source", "b.zip", 3)
            transfers.reach(TransferPhase.DONE)
            waitFor("after") { seen.size == 1 }
            assertTrue(!seen[0].isNullOrEmpty())
            Thread.sleep(50)
            assertEquals(TransferPhase.DONE, transfers.tasks.value.single().phase)
        }
    }

    @Test fun largeUploadsContinueAfterTheLastFinishedPart() {
        val source = ByteArray(6 * 1024 * 1024) { (it % 251).toByte() }
        remote.failPart = 2
        val transfers = queue(source)
        transfers.upload("content://source", "b.zip", source.size.toLong())
        val failed = transfers.reach(TransferPhase.FAILED)
        assertEquals(1, remote.parts.size)

        remote.failPart = 0
        transfers.resume(failed)
        transfers.reach(TransferPhase.DONE)
        assertEquals(1, remote.sessions)
        assertArrayEquals(source, remote.parts.reduce { all, part -> all + part })
        assertEquals(listOf("etag1", "etag2"), remote.completed)
    }

    @Test fun smallUploadsGoInOnePiece() {
        val transfers = queue(byteArrayOf(1, 2, 3))
        transfers.upload("content://source", "b.txt", 3)
        assertEquals("传完要知道云存储里的编号", "f_u1", transfers.reach(TransferPhase.DONE).fileId)
        assertEquals(0, remote.sessions)
        assertArrayEquals(byteArrayOf(1, 2, 3), remote.parts.single())
    }

    @Test fun aFailedFollowUpIsRetriedWithoutUploadingAgain() {
        val transfers = queue(byteArrayOf(1, 2, 3))
        val seen = mutableListOf<String>()
        transfers.upload("content://source", "b.jpg", 3) { file ->
            seen += file
            if (seen.size == 1) throw IOException("offline")
        }
        val failed = transfers.reach(TransferPhase.FAILED)
        transfers.resume(failed)
        transfers.reach(TransferPhase.DONE)
        assertEquals(listOf("f_u1", "f_u1"), seen)
        assertEquals(1, remote.parts.size)
    }

    @Test fun namesAreSafeToSave() {
        assertEquals("a_b.txt", CloudTransfers.safeName("a/b.txt"))
        assertEquals("_etc", CloudTransfers.safeName("../etc").takeLast(4))
        assertTrue(CloudTransfers.safeName("歌".repeat(300) + ".flac").let { it.endsWith(".flac") && it.toByteArray().size < 240 })
    }

    private class FakeRemote : CloudRemote {
        val data = ByteArray(250) { it.toByte() }
        val offsets = mutableListOf<Long>()
        val sources = mutableListOf<String>()
        val parts = mutableListOf<ByteArray>()
        var completed = emptyList<String>()
        var sessions = 0
        @Volatile var breakOnce = -1L
        @Volatile var quotaAt = -1L
        @Volatile var failPart = 0

        override suspend fun chunk(fileId: String?, shareToken: String?, publicId: String?, offset: Long): CloudChunk {
            offsets += offset
            sources += "$fileId/$shareToken/$publicId"
            if (offset == quotaAt) throw CloudApi.CloudException(429, "5 小时下载额度用完了", quotaReason = "five", resetAt = 1234)
            return CloudChunk("", "", offset, minOf(offset + 100, data.size.toLong()) - 1)
        }

        override fun fetch(chunk: CloudChunk, onBytes: (ByteArray, Int) -> Unit) {
            val bytes = data.copyOfRange(chunk.start.toInt(), chunk.end.toInt() + 1)
            if (chunk.start == breakOnce) {
                breakOnce = -1
                onBytes(ByteArray(30), 30)
                throw IOException("connection reset")
            }
            onBytes(bytes, bytes.size)
        }

        override suspend fun uploadUrl(name: String, size: Long, category: String) = "u1" to "put"
        override suspend fun complete(fileId: String) = "f_$fileId"
        override suspend fun createMultipart(name: String, size: Long, category: String): CloudApi.Multipart {
            sessions++
            return CloudApi.Multipart("m1", 5 * 1024 * 1024, 2)
        }

        override suspend fun partUrl(fileId: String, index: Int) = "part$index"
        override fun putBytes(url: String, bytes: ByteArray): String {
            if (url == "part$failPart") throw CloudApi.CloudException(500, "上传失败 HTTP 500")
            parts += bytes.copyOf()
            return url.replace("part", "etag")
        }

        override suspend fun completeMultipart(fileId: String, etags: List<String>): String {
            completed = etags.toList()
            return "f_$fileId"
        }
        override suspend fun abortMultipart(fileId: String) = Unit
    }
}
