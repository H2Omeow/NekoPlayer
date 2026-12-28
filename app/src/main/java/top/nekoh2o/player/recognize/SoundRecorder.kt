package top.nekoh2o.player.recognize

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.os.Build
import androidx.annotation.RequiresApi
import kotlin.concurrent.thread
import kotlin.math.max
import kotlin.math.min

/** 识曲时听哪里的声音。 */
internal enum class SoundSource { MICROPHONE, PHONE }

/** 正在录的声音：每秒 16000 个采样，单声道。只在内存里，读走就没了。 */
internal interface SoundRecorder {
    /** 上次读过以后新录到的；录不下去了返回 null。 */
    fun read(): ShortArray?
    fun close()
}

/** 用系统录音。有自己的线程一直在收，读的人慢一点也不会断。 */
internal class DeviceRecorder private constructor(private val record: AudioRecord, private val onClosed: () -> Unit) : SoundRecorder {
    private val lock = Any()
    private val waiting = ShortArray(SongFingerprint.SAMPLE_RATE * 4)
    private var count = 0
    @Volatile private var broken = false
    @Volatile private var closed = false

    init {
        thread(name = "song-listen") {
            val part = ShortArray(800)
            while (!closed) {
                val got = record.read(part, 0, part.size)
                if (got < 0) {
                    broken = true
                    break
                }
                if (got == 0) Thread.sleep(10)
                synchronized(lock) {
                    val fits = min(got, waiting.size - count)
                    part.copyInto(waiting, count, 0, fits)
                    count += fits
                }
            }
            runCatching { record.stop() }
            record.release()
            onClosed()
        }
    }

    override fun read(): ShortArray? = synchronized(lock) {
        if (broken && count == 0) null else waiting.copyOf(count).also { count = 0 }
    }

    override fun close() {
        closed = true
        // 没有声音送过来时上面那条线程会一直等着，停了才醒
        runCatching { record.stop() }
    }

    companion object {
        private val format: AudioFormat
            get() = AudioFormat.Builder().setSampleRate(SongFingerprint.SAMPLE_RATE)
                .setChannelMask(AudioFormat.CHANNEL_IN_MONO).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()

        private val bufferSize: Int
            get() = max(
                AudioRecord.getMinBufferSize(SongFingerprint.SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT),
                SongFingerprint.SAMPLE_RATE
            )

        /** 打不开返回 null。会等录音设备准备好，不要在主线程调用。 */
        fun microphone(): SoundRecorder? =
            // 语音识别用的这一路，系统不降噪、也不自动调大小声，最适合听歌
            microphone(MediaRecorder.AudioSource.VOICE_RECOGNITION) ?: microphone(MediaRecorder.AudioSource.MIC)

        @SuppressLint("MissingPermission") // 界面上先拿到权限才会开始
        private fun microphone(source: Int): SoundRecorder? = start({}) {
            AudioRecord(source, SongFingerprint.SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, bufferSize)
        }

        /** 录这台手机放出来的声音。[onClosed] 在录完以后调用，打不开时也会调用。 */
        @SuppressLint("MissingPermission")
        @RequiresApi(Build.VERSION_CODES.Q)
        fun phone(projection: MediaProjection, onClosed: () -> Unit): SoundRecorder? = start(onClosed) {
            val sounds = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()
            AudioRecord.Builder().setAudioPlaybackCaptureConfig(sounds).setAudioFormat(format).setBufferSizeInBytes(bufferSize).build()
        }

        private fun start(onClosed: () -> Unit, open: () -> AudioRecord): SoundRecorder? {
            val record = runCatching(open).getOrNull()
            if (record?.state == AudioRecord.STATE_INITIALIZED) {
                runCatching { record.startRecording() }
                if (record.recordingState == AudioRecord.RECORDSTATE_RECORDING) return DeviceRecorder(record, onClosed)
            }
            record?.release()
            onClosed()
            return null
        }
    }
}
