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
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request

data class ModelPreset(
    val id: String,
    val label: String,
    val url: String,
    val fileName: String,
    val sizeMb: Int,
)

val MODEL_PRESETS = listOf(
    // Qwen is publicly downloadable without a Hugging Face account/license gate.
    ModelPreset(
        id = "qwen2vl2b",
        label = "Qwen2-VL 2B — on-device text and photo chat, ~1.7 GB",
        url = "https://huggingface.co/litert-community/Qwen2-VL-2B/resolve/main/Qwen2-VL-2B.litertlm",
        fileName = "Qwen2-VL-2B.litertlm",
        sizeMb = 1700,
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

    private val engineMutex = Mutex()
    private var engine: Engine? = null
    private var engineModelPath: String? = null

    fun modelsDir(): File = File(context.filesDir, "models").apply { mkdirs() }

    fun downloadedPreset(): ModelPreset? =
        MODEL_PRESETS.firstOrNull { File(modelsDir(), it.fileName).exists() }

    fun isDownloaded(preset: ModelPreset): Boolean = File(modelsDir(), preset.fileName).exists()

    suspend fun download(preset: ModelPreset, onProgress: (Float) -> Unit): Result<File> =
        withContext(Dispatchers.IO) {
            val target = File(modelsDir(), preset.fileName)
            val partial = File(modelsDir(), preset.fileName + ".part")
            if (target.exists()) return@withContext Result.success(target)
            partial.delete()
            try {
                val request = Request.Builder().url(preset.url).build()
                var total = -1L
                var read = 0L
                client.newCall(request).execute().use { response ->
                    if (!response.isSuccessful) {
                        return@withContext Result.failure(Exception("download failed: HTTP ${response.code}"))
                    }
                    total = response.body?.contentLength() ?: -1L
                    val input = response.body?.byteStream()
                        ?: return@withContext Result.failure(Exception("empty body"))
                    read = 0L
                    var lastPct = -1
                    if (total > 0 && modelsDir().usableSpace < total) {
                        throw IOException("not enough storage for the on-device model")
                    }
                    partial.outputStream().use { out ->
                        val buffer = ByteArray(256 * 1024)
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            out.write(buffer, 0, n)
                            read += n
                            if (total > 0) {
                                val pct = (read * 100 / total).toInt()
                                if (pct != lastPct) {
                                    lastPct = pct
                                    onProgress(read.toFloat() / total)
                                }
                            }
                        }
                    }
                }
                if (total > 0 && read != total) {
                    partial.delete()
                    throw IOException("model download was truncated")
                }
                if (!partial.renameTo(target)) {
                    partial.delete()
                    throw IOException("could not finalize the model download")
                }
                Result.success(target)
            } catch (e: Exception) {
                partial.delete()
                if (e is kotlinx.coroutines.CancellationException) throw e
                Result.failure(e)
            }
        }

    fun deleteModel(preset: ModelPreset) {
        File(modelsDir(), preset.fileName).delete()
        closeEngine()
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
