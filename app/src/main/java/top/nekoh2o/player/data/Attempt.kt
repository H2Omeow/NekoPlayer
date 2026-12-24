package top.nekoh2o.player.data

import kotlinx.coroutines.CancellationException

/**
 * 和 runCatching 一样，但不吞掉协程取消：离开页面或切到别的内容后，
 * 旧请求的结果不能再写进页面，也不该当成失败提示出来。
 */
internal suspend fun <T> attempt(block: suspend () -> T): Result<T> = try {
    Result.success(block())
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    Result.failure(e)
}
