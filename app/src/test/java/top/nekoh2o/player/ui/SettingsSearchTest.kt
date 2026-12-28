package top.nekoh2o.player.ui.screens

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SettingsSearchTest {
    @Test fun `索引里的名字和界面上的一字不差`() {
        val source = File("src/main/java/top/nekoh2o/player/ui").walk()
            .filter { it.extension == "kt" && it.name != "SettingsSearch.kt" }.joinToString("\n") { it.readText() }
        for ((destination, names) in SettingsSearch.inside()) for (name in names) {
            assertTrue("$destination › $name", source.contains("tr(\"$name\")"))
        }
    }

    @Test fun `每个词都要出现，先后和大小写不限`() {
        assertTrue(SettingsSearch.matches(" cookie 网易云", "网易云音乐 Cookie"))
        assertFalse(SettingsSearch.matches("cookie 腾讯", "网易云音乐 Cookie"))
        assertFalse(SettingsSearch.matches("  ", "网易云音乐 Cookie"))
        assertEquals(listOf(SettingsHit("下载视频时一起下载字幕", SettingsDestination.STORAGE)), SettingsSearch.find("下载 字幕"))
    }
}
