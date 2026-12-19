package top.nekoh2o.player.ui.screens.cloud

import org.junit.Assert.assertEquals
import org.junit.Test
import top.nekoh2o.player.data.cloud.CloudTier

class FileLimitTextTest {
    private val gb = 1L shl 30
    private val mb = 1L shl 20
    private fun free(limits: List<Long>?) = CloudTier("free", "免费", "0", 5 * gb, 500 * mb, 5 * gb, fileLimits = limits)

    @Test fun `numbers come from the server`() {
        assertEquals("每个文件最多 1GB", fileLimitText(free(List(4) { gb })))
        assertEquals("视频最多 50MB，图片 5MB，音乐 不限，自定义文件 1GB", fileLimitText(free(listOf(50 * mb, 5 * mb, 0, gb))))
        assertEquals("单个文件大小不限", fileLimitText(free(List(4) { 0L })))
        assertEquals("服务器没给就不乱写", null, fileLimitText(free(null)))
        assertEquals("文件数量和大小都不限", fileLimitText(CloudTier("sponsor", "Pro", "7.99", gb, gb, gb)))
    }
}
