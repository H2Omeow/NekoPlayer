package top.nekoh2o.player.update

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.content.FileProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.i18n.NekoI18n.tr
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlin.coroutines.coroutineContext

/** 软件内更新的进度。 */
sealed interface InstallState {
    data object Idle : InstallState

    /** [total] 为 0 表示大小未知；[source] 是正在用的下载来源。 */
    data class Downloading(val version: String, val received: Long, val total: Long, val source: UpdateSource) : InstallState
    data class Verifying(val version: String) : InstallState
    data class Ready(val version: String, val file: File) : InstallState
    data class Failed(val version: String, val reason: String) : InstallState
}

/** 安装包里读出来的身份信息。 */
internal data class ApkFacts(val packageName: String, val versionCode: Long, val certificates: Set<String>, val versionName: String = "")

/**
 * 下载新版安装包并交给系统安装器。
 *
 * 下载在进程级协程里跑，收起弹窗、切换页面都不会中断。安装包可能来自第三方镜像，
 * 所以交给系统前先核对 SHA-256（接口给了才有）、包名、版本和签名证书；
 * 系统安装器还会再验一次签名，换过内容的包装不上。
 */
object UpdateInstaller {
    private const val MAX_SIZE = 400L * 1024 * 1024
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val _state = MutableStateFlow<InstallState>(InstallState.Idle)
    val state: StateFlow<InstallState> = _state.asStateFlow()

    private var job: Job? = null

    @Volatile
    private var activeCall: Call? = null

    /** 弹窗是否开着：开着时下载完直接弹系统安装界面，收起时改为重新弹出提醒。 */
    @Volatile
    var dialogVisible = false

    internal var client: OkHttpClient = OkHttpClient.Builder().withModernRoots()
        .connectTimeout(10, TimeUnit.SECONDS)
        // 20 秒收不到任何数据就算这个来源不通，换下一个
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
    internal var inspect: (Context, File) -> ApkFacts? = ::readApk
    internal var installed: (Context) -> ApkFacts? = ::readInstalled

    private fun directory(context: Context) = File(context.cacheDir, "updates")

    internal fun fileFor(context: Context, version: String): File =
        File(directory(context), "NekoPlayer-" + version.replace(Regex("[^0-9A-Za-z.\\-]"), "_") + ".apk")

    /** 先用选定的来源，不行再依次换其余的。 */
    internal fun order(first: UpdateSource, all: List<UpdateSource>): List<UpdateSource> =
        (listOf(first) + all).distinctBy { it.prefix }

    fun start(context: Context, release: ReleaseInfo, first: UpdateSource, all: List<UpdateSource>) {
        if (job?.isActive == true) return
        val app = context.applicationContext
        job = scope.launch {
            try {
                val file = fetch(app, release, order(first, all))
                _state.value = InstallState.Ready(release.version, file)
                if (!dialogVisible) UpdateManager.promptAgain(release)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w("UpdateInstaller", "下载更新失败", e)
                _state.value = InstallState.Failed(release.version, e.message ?: tr("下载失败，请检查网络"))
                if (!dialogVisible) UpdateManager.promptAgain(release)
            }
        }
    }

    fun cancel() {
        job?.cancel()
        job = null
        // 正在读网络的线程要靠断开请求才会立刻停下
        activeCall?.cancel()
        _state.value = InstallState.Idle
    }

    /** 已经下载好并核对过的安装包；上次装到一半被打断时直接接着装。 */
    internal fun reusable(context: Context, release: ReleaseInfo): File? {
        val file = fileFor(context, release.version)
        if (!file.isFile) return null
        return try {
            verify(context, release, file, sha256(file))
            file
        } catch (_: Exception) {
            file.delete()
            null
        }
    }

    internal suspend fun fetch(context: Context, release: ReleaseInfo, sources: List<UpdateSource>): File {
        if (release.apkUrl.isEmpty()) throw IOException(tr("这个版本没有安卓安装包"))
        _state.value = InstallState.Verifying(release.version)
        reusable(context, release)?.let { return it }
        directory(context).mkdirs()
        val target = fileFor(context, release.version)
        val partial = File(target.path + ".part")
        var last: Exception? = null
        for (source in sources) {
            try {
                val digest = download(release, source, partial)
                _state.value = InstallState.Verifying(release.version)
                verify(context, release, partial, digest)
                if (!partial.renameTo(target)) throw IOException(tr("安装包保存失败，请检查存储空间"))
                return target
            } catch (e: CancellationException) {
                partial.delete()
                throw e
            } catch (e: Exception) {
                partial.delete()
                coroutineContext.ensureActive()
                Log.i("UpdateInstaller", "从 ${source.label} 下载失败：${e.message}")
                last = e
            }
        }
        val reason = (last as? PackageRejected)?.message ?: tr("所有下载源都失败了，请检查网络后重试")
        throw IOException(reason, last)
    }

    private suspend fun download(release: ReleaseInfo, source: UpdateSource, file: File): String {
        val request = Request.Builder().url(source.wrap(release.apkUrl)).header("User-Agent", "NekoPlayer-Android").build()
        _state.value = InstallState.Downloading(release.version, 0, release.apkSize, source)
        val call = client.newCall(request)
        val job = coroutineContext.job
        activeCall = call
        try {
            return runInterruptible {
                call.execute().use { response ->
                    if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
                    val body = response.body ?: throw IOException("空响应")
                    val total = release.apkSize.takeIf { it > 0 } ?: body.contentLength().coerceAtLeast(0)
                    val digest = MessageDigest.getInstance("SHA-256")
                    var received = 0L
                    var shown = 0L
                    body.byteStream().use { input ->
                        file.outputStream().use { output ->
                            val buffer = ByteArray(64 * 1024)
                            while (true) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                output.write(buffer, 0, count)
                                digest.update(buffer, 0, count)
                                received += count
                                if (received > MAX_SIZE) throw IOException("安装包过大")
                                // 每 256 KB 刷新一次界面就够了
                                if (received - shown >= 256 * 1024 && job.isActive) {
                                    shown = received
                                    _state.value = InstallState.Downloading(release.version, received, total, source)
                                }
                            }
                        }
                    }
                    if (total > 0 && received != total) throw IOException("下载不完整：$received / $total")
                    digest.digest().hex()
                }
            }
        } finally {
            activeCall = null
        }
    }

    /** 安装包内容有问题（不是网络问题），原因要告诉用户。 */
    private class PackageRejected(message: String) : IOException(message)

    private fun verify(context: Context, release: ReleaseInfo, file: File, digest: String) {
        if (release.apkSha256.isNotEmpty() && digest != release.apkSha256) {
            throw PackageRejected(tr("安装包校验没通过，可能下载不完整或被改动过，已删除"))
        }
        val apk = inspect(context, file) ?: throw PackageRejected(tr("下载到的不是有效的安装包，已删除"))
        val current = installed(context) ?: return
        if (apk.packageName != current.packageName) throw PackageRejected(tr("下载到的不是有效的安装包，已删除"))
        if (apk.versionCode <= current.versionCode) throw PackageRejected(tr("下载到的版本不比当前新，已删除"))
        // 有的系统读不出未安装包的证书，读不到就交给系统安装器核对
        if (apk.certificates.isNotEmpty() && current.certificates.isNotEmpty() &&
            apk.certificates.intersect(current.certificates).isEmpty()
        ) throw PackageRejected(tr("安装包签名和当前软件不一致，已删除"))
    }

    /** 打开系统安装界面；第一次会由系统引导允许本软件安装应用。 */
    fun install(context: Context, file: File): Boolean = runCatching {
        val uri = FileProvider.getUriForFile(context, context.packageName + ".updates", file)
        context.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        )
    }.onFailure { Log.w("UpdateInstaller", "打不开系统安装器", it) }.isSuccess

    /** 已经装上的版本不再需要安装包，顺便清掉没下完的残留。 */
    internal fun cleanUp(context: Context, currentVersion: String) {
        if (job?.isActive == true) return
        directory(context).listFiles()?.forEach { file ->
            val version = file.name.removePrefix("NekoPlayer-").removeSuffix(".apk")
            if (!file.name.endsWith(".apk") || !UpdateChecker.isNewer(version, currentVersion)) file.delete()
        }
    }

    internal fun reset() {
        cancel()
        dialogVisible = false
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().hex()
    }

    private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }

    @Suppress("DEPRECATION")
    private val signatureFlags =
        // 有的系统读未安装的包时，只认旧的那个
        (if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else 0) or PackageManager.GET_SIGNATURES

    private fun readApk(context: Context, file: File): ApkFacts? =
        context.packageManager.getPackageArchiveInfo(file.path, signatureFlags)?.facts()

    private fun readInstalled(context: Context): ApkFacts? =
        runCatching { context.packageManager.getPackageInfo(context.packageName, signatureFlags).facts() }.getOrNull()

    @Suppress("DEPRECATION")
    private fun PackageInfo.facts(): ApkFacts {
        val signatures = (if (Build.VERSION.SDK_INT >= 28) {
            signingInfo?.let { if (it.hasMultipleSigners()) it.apkContentsSigners else it.signingCertificateHistory }
        } else null) ?: signatures
        return ApkFacts(
            packageName,
            if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong(),
            signatures.orEmpty().filterNotNull()
                .mapTo(HashSet()) { MessageDigest.getInstance("SHA-256").digest(it.toByteArray()).hex() },
            versionName.orEmpty()
        )
    }
}
