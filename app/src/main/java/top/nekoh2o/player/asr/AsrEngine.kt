package top.nekoh2o.player.asr

import androidx.annotation.RequiresApi
import com.k2fsa.sherpa.onnx.OfflineFunAsrNanoModelConfig
import com.k2fsa.sherpa.onnx.OfflineModelConfig
import com.k2fsa.sherpa.onnx.OfflineQwen3AsrModelConfig
import com.k2fsa.sherpa.onnx.OfflineRecognizer
import com.k2fsa.sherpa.onnx.OfflineRecognizerConfig
import com.k2fsa.sherpa.onnx.OfflineSenseVoiceModelConfig
import com.k2fsa.sherpa.onnx.SileroVadModelConfig
import com.k2fsa.sherpa.onnx.Vad
import com.k2fsa.sherpa.onnx.VadModelConfig
import java.io.Closeable
import java.io.File

/**
 * 切出人声、认出字。占几百 MB 到几 GB 内存，用完一定要 [close]。
 * [folder] 是 [model] 的文件夹，[vad] 是切段用的模型，[libraries] 按加载的先后排。
 */
@RequiresApi(21)
internal class AsrEngine(private val model: AsrModel, folder: File, vad: File, libraries: List<File>) : Closeable {
    private val detector: Vad
    private val recognizer: OfflineRecognizer
    private var pending = FloatArray(0)
    private val joiner = SpeechJoiner(Resampler.RATE, model.maxSpeech) { start, sound -> recognize(start.toDouble() / Resampler.RATE, sound) }

    val segments = ArrayList<AsrSegment>()

    init {
        for (library in libraries) loadLibrary(library)
        detector = Vad(
            VadModelConfig(
                sileroVadModelConfig = SileroVadModelConfig(
                    model = vad.path,
                    threshold = AsrTuning.THRESHOLD, minSilenceDuration = AsrTuning.MIN_SILENCE,
                    minSpeechDuration = AsrTuning.MIN_SPEECH, windowSize = WINDOW, maxSpeechDuration = model.maxSpeech
                ),
                sampleRate = Resampler.RATE, numThreads = 1, provider = "cpu"
            )
        )
        recognizer = try {
            OfflineRecognizer(
                OfflineRecognizerConfig(
                    modelConfig = config(folder).apply {
                        provider = "cpu"
                        numThreads = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(2, 4)
                    }
                )
            )
        } catch (e: Throwable) {
            detector.release()
            throw e
        }
    }

    private fun config(folder: File): OfflineModelConfig {
        fun file(name: String) = File(folder, name).path
        return when (model) {
            AsrModel.SENSE -> OfflineModelConfig(
                senseVoice = OfflineSenseVoiceModelConfig(model = file("model.int8.onnx"), language = "auto", useInverseTextNormalization = true),
                tokens = file("tokens.txt")
            )
            AsrModel.NANO -> OfflineModelConfig(
                funasrNano = OfflineFunAsrNanoModelConfig(
                    encoderAdaptor = file("encoder_adaptor.int8.onnx"), llm = file("llm.int8.onnx"),
                    embedding = file("embedding.int8.onnx"), tokenizer = file("tokenizer"), maxNewTokens = MAX_TOKENS, itn = true
                )
            )
            AsrModel.QWEN -> OfflineModelConfig(
                qwen3Asr = OfflineQwen3AsrModelConfig(
                    convFrontend = file("conv_frontend.onnx"), encoder = file("encoder.int8.onnx"),
                    decoder = file("decoder.int8.onnx"), tokenizer = file("tokenizer"), maxNewTokens = MAX_TOKENS
                )
            )
        }
    }

    // 路径是扩展文件夹里核对过哈希的文件，不是随便哪里来的
    @Suppress("UnsafeDynamicallyLoadedCode")
    private fun loadLibrary(file: File) = System.load(file.absolutePath)

    fun accept(sound: FloatArray) {
        pending = if (pending.isEmpty()) sound else pending + sound
        var at = 0
        while (pending.size - at >= WINDOW) {
            feed(pending.copyOfRange(at, at + WINDOW))
            at += WINDOW
        }
        pending = pending.copyOfRange(at, pending.size)
    }

    fun finish() {
        if (pending.isNotEmpty()) feed(pending.copyOf(WINDOW))
        pending = FloatArray(0)
        detector.flush()
        take()
        joiner.flush()
    }

    private fun feed(window: FloatArray) {
        joiner.add(window)
        detector.acceptWaveform(window)
        take()
    }

    private fun take() {
        while (!detector.empty()) {
            val speech = detector.front()
            detector.pop()
            joiner.speech(speech.start.toLong(), speech.start.toLong() + speech.samples.size)
        }
    }

    private fun recognize(start: Double, sound: FloatArray) {
        val stream = recognizer.createStream()
        try {
            stream.acceptWaveform(sound, Resampler.RATE)
            recognizer.decode(stream)
            val result = recognizer.getResult(stream)
            // 大模型没有可靠的逐字时间，先把整段话放着
            val tokens = if (model != AsrModel.SENSE) listOf(AsrToken(result.text, start)) else result.tokens.mapIndexed { index, text ->
                AsrToken(text, start + (result.timestamps.getOrNull(index) ?: 0f))
            }
            if (tokens.isNotEmpty()) segments += AsrSegment(start, start + sound.size.toDouble() / Resampler.RATE, tokens)
        } finally {
            stream.release()
        }
    }

    override fun close() {
        recognizer.release()
        detector.release()
    }

    private companion object {
        /** Silero 一次看多少个点，固定的。 */
        const val WINDOW = 512

        /** 大模型一段最多写多少个字：默认的 128 遇到唱得密的会断在半路。 */
        const val MAX_TOKENS = 256
    }
}
