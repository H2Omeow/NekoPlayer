package top.nekoh2o.player.kitkat

import android.os.Handler
import android.os.Looper
import android.os.StrictMode
import android.util.Log

/**
 * 换一条栈更大的线程当主线程。
 *
 * 4.4 的主线程只有 24 KB 的 Java 栈（系统启动参数 `mainThreadStackSize`），应用改不了；Compose 排版要套几百层，
 * 首页还没画出来就会 StackOverflowError。新开的线程可以自己定栈的大小，所以让它接着处理主线程的消息，
 * 原来的线程停在那里不再往下走。
 *
 * 要赶在打开第一个界面之前换：界面只认创建它的那条线程。
 */
internal object MainStack {
    private const val TAG = "MainStack"

    /** 4.4 的虚拟机最多给这么多。 */
    private const val SIZE = 256L * 1024

    /** 在 Application 里调用。初始化做完后的下一条消息就是换线程，排在打开界面前面。 */
    fun enlarge() {
        Handler(Looper.getMainLooper()).postAtFrontOfQueue(::handOver)
    }

    private fun handOver() {
        val looper = Looper.getMainLooper()
        val old = Thread.currentThread()
        val policy = StrictMode.getThreadPolicy()
        val next = try {
            // Looper.loop() 从 sThreadLocal 取当前线程的消息循环；很多库靠 mThread 判断自己是不是在主线程
            @Suppress("UNCHECKED_CAST")
            val current = Looper::class.java.getDeclaredField("sThreadLocal").apply { isAccessible = true }.get(null) as ThreadLocal<Looper>
            val owner = Looper::class.java.getDeclaredField("mThread").apply { isAccessible = true }
            Thread(old.threadGroup, {
                current.set(looper)
                StrictMode.setThreadPolicy(policy)
                Looper.loop()
                throw IllegalStateException("Main loop exited")
            }, old.name, SIZE).also { owner.set(looper, it) }
        } catch (error: Exception) {
            Log.e(TAG, "没能换成大栈的主线程", error)
            return
        }
        old.name = "main (parked)"
        next.start()
        while (true) runCatching { next.join() }
    }
}
