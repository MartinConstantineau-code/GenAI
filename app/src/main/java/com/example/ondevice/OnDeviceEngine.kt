package com.example.ondevice

import android.content.Context
import android.util.Log
import com.google.ai.edge.litertlm.Backend
import com.google.ai.edge.litertlm.Content
import com.google.ai.edge.litertlm.Contents
import com.google.ai.edge.litertlm.ConversationConfig
import com.google.ai.edge.litertlm.Engine
import com.google.ai.edge.litertlm.EngineConfig
import com.google.ai.edge.litertlm.Message
import com.google.ai.edge.litertlm.MessageCallback
import com.google.ai.edge.litertlm.SamplerConfig
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request

data class ModelPreset(
    val id: String,
    val label: String,
    val url: String,
    val fileName: String,
    val sizeMb: Int,
    val expectedBytes: Long,
    val sha256: String,
)

val MODEL_PRESETS = listOf(
    // Qwen is publicly downloadable without a Hugging Face account/license gate.
    ModelPreset(
        id = "qwen2vl2b",
        label = "Qwen2-VL 2B — on-device text and photo chat, ~1.7 GB",
        url = "https://huggingface.co/litert-community/Qwen2-VL-2B/resolve/main/Qwen2-VL-2B.litertlm",
        fileName = "Qwen2-VL-2B.litertlm",
        sizeMb = 1700,
        expectedBytes = 1_783_808_000,
        sha256 = "5b0fa0cf7bd30f22c13ab78f1a73689ece9c93d0fc0384c248dc4f0e28e67ca6",
    ),
)

data class HistoryTurn(val role: String, val text: String, val imagePath: String? = null)

/**
 * On-device inference through LiteRT-LM — GenAI's free, offline, private core.
 * GPU-first with CPU fallback. Model files download once into app storage.
 */
class OnDeviceEngine(private val context: Context) {

    private val client = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(120, TimeUnit.SECONDS)
        .build()

    private val downloadMutex = Mutex()
    @Volatile private var activeDownloadCall: Call? = null
    private val engineMutex = Mutex()
    private var engine: Engine? = null
    private var engineModelPath: String? = null

    fun modelsDir(): File = File(context.filesDir, "models").apply { mkdirs() }

    fun downloadedPreset(): ModelPreset? =
        MODEL_PRESETS.firstOrNull { isDownloaded(it) }

    fun isDownloaded(preset: ModelPreset): Boolean {
        val file = File(modelsDir(), preset.fileName)
        return file.exists() && file.length() == preset.expectedBytes
    }

    suspend fun download(preset: ModelPreset, onProgress: (Float) -> Unit): Result<File> =
        withContext(Dispatchers.IO) {
            downloadMutex.withLock { downloadLocked(preset, onProgress) }
        }

    fun cancelDownload() {
        activeDownloadCall?.cancel()
    }

    private suspend fun downloadLocked(preset: ModelPreset, onProgress: (Float) -> Unit): Result<File> {
        val target = File(modelsDir(), preset.fileName)
        val partial = File(modelsDir(), preset.fileName + ".part")
        if (target.exists() && target.length() == preset.expectedBytes) return Result.success(target)
        if (target.exists() && target.length() != preset.expectedBytes) target.delete()
        try {
            if (partial.exists() && partial.length() == preset.expectedBytes) {
                val completeDigest = MessageDigest.getInstance("SHA-256")
                digestFile(partial, completeDigest)
                if (completeDigest.hex() == preset.sha256) {
                    if (!partial.renameTo(target)) throw IOException("could not finalize the model download")
                    onProgress(1f)
                    return Result.success(target)
                }
                partial.delete()
            } else if (partial.exists() && (partial.length() == 0L || partial.length() > preset.expectedBytes)) {
                partial.delete()
            }

            val digest = MessageDigest.getInstance("SHA-256")
            val resumeBytes = if (partial.exists()) {
                digestFile(partial, digest)
                partial.length()
            } else {
                0L
            }

            val requestBuilder = Request.Builder().url(preset.url)
            if (resumeBytes > 0) requestBuilder.header("Range", "bytes=$resumeBytes-")
            val call = client.newCall(requestBuilder.build())
            activeDownloadCall = call
            try {
                var written = resumeBytes
                call.execute().use { response ->
                    if (response.code == 416 && resumeBytes > 0) {
                        partial.delete()
                        throw IOException("incompatible partial download removed — retry the download")
                    }
                    if (!response.isSuccessful) {
                        throw IOException("download failed: HTTP ${response.code}")
                    }

                    val append = if (resumeBytes > 0 && response.code == 206) {
                        val rangeStart = contentRangeStart(response.header("Content-Range"))
                        if (rangeStart != resumeBytes) throw IOException("server returned a mismatched resume range")
                        true
                    } else {
                        if (partial.exists()) partial.delete()
                        digest.reset()
                        written = 0L
                        false
                    }

                    val body = response.body ?: throw IOException("empty body")
                    val responseBytes = body.contentLength().takeIf { it > 0 }
                        ?: (preset.expectedBytes - written)
                    if (responseBytes > 0 && modelsDir().usableSpace < responseBytes) {
                        throw IOException("not enough storage for the on-device model")
                    }

                    val input = body.byteStream()
                    var lastPct = -1
                    if (written > 0) onProgress(written.toFloat() / preset.expectedBytes)
                    java.io.FileOutputStream(partial, append).use { out ->
                        val buffer = ByteArray(256 * 1024)
                        while (true) {
                            currentCoroutineContext().ensureActive()
                            val n = input.read(buffer)
                            if (n < 0) break
                            digest.update(buffer, 0, n)
                            out.write(buffer, 0, n)
                            written += n
                            val pct = (written * 100 / preset.expectedBytes).toInt()
                            if (pct != lastPct) {
                                lastPct = pct
                                onProgress(written.toFloat() / preset.expectedBytes)
                            }
                        }
                    }
                }

                if (written != preset.expectedBytes) {
                    throw IOException("model download was truncated")
                }
                if (digest.hex() != preset.sha256) {
                    partial.delete()
                    throw IOException("model download failed its integrity check")
                }
                if (!partial.renameTo(target)) {
                    throw IOException("could not finalize the model download")
                }
                onProgress(1f)
                return Result.success(target)
            } finally {
                activeDownloadCall = null
            }
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            return Result.failure(e)
        }
    }

    private suspend fun digestFile(file: File, digest: MessageDigest) {
        file.inputStream().use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                currentCoroutineContext().ensureActive()
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
    }

    private fun MessageDigest.hex(): String =
        digest().joinToString("") { "%02x".format(it) }

    private fun contentRangeStart(header: String?): Long? =
        header?.trim()?.let {
            Regex("(?i)^bytes\\s+(\\d+)-").find(it)?.groupValues?.get(1)?.toLongOrNull()
        }

    fun deleteModel(preset: ModelPreset) {
        File(modelsDir(), preset.fileName).delete()
        closeEngine()
    }

    fun deletePartialDownload(preset: ModelPreset) {
        File(modelsDir(), preset.fileName + ".part").delete()
    }

    private fun closeEngine() {
        try {
            engine?.close()
        } catch (_: Exception) {
        }
        engine = null
        engineModelPath = null
    }

    private suspend fun ensureEngine(modelPath: String): Engine = engineMutex.withLock {
        engine?.takeIf { engineModelPath == modelPath && it.isInitialized() }?.let { return it }
        closeEngine()
        val cacheDir = File(context.cacheDir, "litertlm").apply { mkdirs() }.absolutePath

        suspend fun build(backend: Backend): Engine = withContext(Dispatchers.Default) {
            val config = EngineConfig(
                modelPath = modelPath,
                backend = backend,
                maxNumTokens = 4096,
                cacheDir = cacheDir,
            )
            val e = Engine(config)
            e.initialize()
            e
        }

        val built = try {
            build(Backend.GPU())
        } catch (e: Exception) {
            Log.w("OnDeviceEngine", "GPU init failed, falling back to CPU: ${e.message}")
            try {
                build(Backend.CPU())
            } catch (e2: Exception) {
                throw Exception("model failed to load: ${e2.message}")
            }
        }
        engine = built
        engineModelPath = modelPath
        built
    }

    /**
     * Streams a reply for [prompt], emitting cumulative text snapshots.
     * History is replayed as initial messages — caps at the last 8 turns.
     */
    fun streamChat(
        modelPath: String,
        systemInstruction: String,
        history: List<HistoryTurn>,
        prompt: String,
        imagePath: String? = null,
        toolProvider: com.google.ai.edge.litertlm.ToolProvider? = null,
    ): Flow<String> = callbackFlow {
        val eng = withContext(Dispatchers.Default) { ensureEngine(modelPath) }
        val sampler = SamplerConfig(40, 0.95, 0.7, 0)
        val initialMessages = history.takeLast(8).map { turn ->
            val contents = if (turn.imagePath == null) {
                Contents.of(turn.text)
            } else {
                Contents.of(listOf(Content.ImageFile(turn.imagePath), Content.Text(turn.text.ifBlank { "Image" })))
            }
            if (turn.role == "user") Message.user(contents) else Message.model(turn.text)
        }
        val config = ConversationConfig(
            systemInstruction = Contents.of(systemInstruction),
            initialMessages = initialMessages,
            tools = toolProvider?.let { listOf(it) } ?: emptyList(),
            automaticToolCalling = toolProvider != null,
            samplerConfig = sampler,
        )
        val conversation = withContext(Dispatchers.Default) { eng.createConversation(config) }
        try {
            val acc = StringBuilder()
            val done = java.util.concurrent.CountDownLatch(1)
            var streamError: Throwable? = null
            val promptContents = if (imagePath == null) {
                Contents.of(prompt)
            } else {
                Contents.of(listOf(Content.ImageFile(imagePath), Content.Text(prompt.ifBlank { "Describe this image." })))
            }
            conversation.sendMessageStream(
                promptContents,
                object : MessageCallback {
                    override fun onMessage(message: Message) {
                        val text = message.contents.contents
                            .filterIsInstance<Content.Text>()
                            .joinToString("") { it.text }
                        if (text.isNotEmpty()) {
                            acc.append(text)
                            trySend(acc.toString())
                        }
                    }

                    override fun onDone() {
                        done.countDown()
                    }

                    override fun onError(throwable: Throwable) {
                        streamError = throwable
                        done.countDown()
                    }
                },
            )
            withContext(Dispatchers.IO) { done.await() }
            streamError?.let { throw it }
            if (acc.isEmpty()) trySend("(the model returned an empty reply)")
        } finally {
            try {
                conversation.close()
            } catch (_: Exception) {
            }
        }
        close()
        awaitClose { }
    }
}
