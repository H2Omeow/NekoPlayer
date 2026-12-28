package top.nekoh2o.player.ui.social

import android.net.Uri
import kotlinx.coroutines.Job
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.social.SocialImage
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 挑好的一张图：传好了有 [image]，没传成有 [error]，都没有就是还在传。 */
data class PickedImage(
    val id: Int,
    val uri: Uri,
    val image: SocialImage? = null,
    val error: String? = null
) {
    val uploading: Boolean get() = image == null && error == null
}

/** 为什么现在还不能把这些图发出去；能发时是 null。 */
internal fun List<PickedImage>.notReady(): String? = when {
    any { it.uploading } -> tr("图片还没传完，稍等一下。")
    any { it.image == null } -> tr("有图片没传成，重试或者去掉它才能发送。")
    else -> null
}

/** 挑好等着发的图片。选完马上开始传，写字的时候就传好了。都在主线程上用。 */
class PictureTray(
    private val launch: (suspend () -> Unit) -> Job,
    private val upload: suspend (Uri) -> SocialImage,
    private val say: (String) -> Unit,
    private val changed: (List<PickedImage>) -> Unit
) {
    private var pictures: List<PickedImage> = emptyList()
        set(value) {
            field = value
            changed(value)
        }
    private val jobs = HashMap<Int, Job>()

    /** 一张张来：几张大图同时解码，旧手机内存放不下。 */
    private val turn = Mutex()
    private var lastId = 0

    fun add(uris: List<Uri>) {
        val fresh = uris.distinct().filter { uri -> pictures.none { it.uri == uri } }
        val room = MAX - pictures.size
        if (fresh.size > room) say(tr("一次最多 {count} 张图片，多的没有加进来", "count" to MAX))
        val added = fresh.take(room).map { PickedImage(++lastId, it) }
        pictures = pictures + added
        added.forEach(::send)
    }

    fun retry(id: Int) {
        val picture = pictures.firstOrNull { it.id == id && it.error != null } ?: return
        update(id) { it.copy(error = null) }
        send(picture)
    }

    fun remove(id: Int) {
        jobs.remove(id)?.cancel()
        pictures = pictures.filter { it.id != id }
    }

    fun clear() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
        if (pictures.isNotEmpty()) pictures = emptyList()
    }

    private fun send(picture: PickedImage) {
        jobs[picture.id] = launch {
            turn.withLock { attempt { upload(picture.uri) } }
                .onSuccess { image -> update(picture.id) { it.copy(image = image) } }
                .onFailure { error -> update(picture.id) { it.copy(error = error.message ?: tr("没传成，重试")) } }
        }
    }

    private fun update(id: Int, edit: (PickedImage) -> PickedImage) {
        pictures = pictures.map { if (it.id == id) edit(it) else it }
    }

    companion object {
        const val MAX = 9
    }
}
