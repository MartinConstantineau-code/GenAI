package com.example.ai

import android.graphics.Bitmap
import com.example.BuildConfig
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/** One turn of conversation history as the Gemini API expects it. */
data class HistoryTurn(
  val role: String, // "user" | "model"
  val text: String,
  val imageBase64: String? = null,
)

/**
 * Gemini Developer API streaming client.
 *
 * Uses the REST endpoint directly with the GEMINI_API_KEY packaged from .env
 * (the secrets Gradle plugin exposes it as BuildConfig.GEMINI_API_KEY) — no
 * Firebase project required for chat. Streams over server-sent events.
 */
class GeminiService {

  class MissingKeyException : Exception(
    "No Gemini API key configured. Add GEMINI_API_KEY to your .env file " +
      "(AI Studio injects it from the Secrets panel) and rebuild.",
  )

  private val client = OkHttpClient.Builder()
    .connectTimeout(30, TimeUnit.SECONDS)
    .readTimeout(0, TimeUnit.SECONDS) // streaming: no read timeout
    .build()

  val keyConfigured: Boolean
    get() = !apiKey.isNullOrBlank() && apiKey != "MY_GEMINI_API_KEY"

  private val apiKey: String?
    get() = try {
      val f = BuildConfig::class.java.getField("GEMINI_API_KEY")
      f.get(null) as? String
    } catch (_: Exception) {
      null
    }

  /**
   * Streams a reply for [prompt] given [history] and an optional image.
   * Emits incremental text deltas; throws on transport or API errors.
   */
  fun streamChat(
    systemInstruction: String,
    history: List<HistoryTurn>,
    prompt: String,
    image: Bitmap? = null,
    model: String = DEFAULT_MODEL,
  ): Flow<String> = flow {
    if (!keyConfigured) throw MissingKeyException()

    val body = JSONObject().apply {
      put("system_instruction", JSONObject().apply {
        put("parts", JSONArray().apply { put(JSONObject().apply { put("text", systemInstruction) }) })
      })
      put("contents", JSONArray().apply {
        for (turn in history) {
          put(JSONObject().apply {
            put("role", turn.role)
            put("parts", JSONArray().apply {
              if (turn.imageBase64 != null) {
                put(JSONObject().apply {
                  put("inline_data", JSONObject().apply {
                    put("mime_type", "image/jpeg")
                    put("data", turn.imageBase64)
                  })
                })
              }
              if (turn.text.isNotEmpty()) put(JSONObject().apply { put("text", turn.text) })
            })
          })
        }
        // The new user turn.
        put(JSONObject().apply {
          put("role", "user")
          put("parts", JSONArray().apply {
            if (image != null) {
              put(JSONObject().apply {
                put("inline_data", JSONObject().apply {
                  put("mime_type", "image/jpeg")
                  put("data", bitmapToBase64(image))
                })
              })
            }
            put(JSONObject().apply { put("text", prompt) })
          })
        })
      })
      put("generationConfig", JSONObject().apply {
        put("temperature", 0.7)
        put("maxOutputTokens", 2048)
      })
    }

    val url = "https://generativelanguage.googleapis.com/v1beta/models/" +
      "$model:streamGenerateContent?alt=sse&key=$apiKey"
    val request = Request.Builder()
      .url(url)
      .post(body.toString().toRequestBody("application/json".toMediaType()))
      .build()

    client.newCall(request).execute().use { response ->
      if (!response.isSuccessful) {
        val detail = response.body?.string()?.take(300) ?: ""
        throw IOException("Gemini API error ${response.code}: $detail")
      }
      val source = response.body?.source() ?: throw IOException("empty response body")
      while (!source.exhausted()) {
        val line = source.readUtf8Line() ?: break
        if (!line.startsWith("data:")) continue
        val payload = line.removePrefix("data:").trim()
        if (payload.isEmpty() || payload == "[DONE]") continue
        try {
          val json = JSONObject(payload)
          val candidates = json.optJSONArray("candidates") ?: continue
          val content = candidates.getJSONObject(0).optJSONObject("content") ?: continue
          val parts = content.optJSONArray("parts") ?: continue
          for (i in 0 until parts.length()) {
            val text = parts.getJSONObject(i).optString("text", "")
            if (text.isNotEmpty()) emit(text)
          }
        } catch (_: Exception) {
          // A malformed SSE frame shouldn't kill the stream.
        }
      }
    }
  }.flowOn(Dispatchers.IO)

  companion object {
    const val DEFAULT_MODEL = "gemini-2.5-flash"

    fun bitmapToBase64(bitmap: Bitmap, maxDimension: Int = 1024, quality: Int = 85): String {
      val scaled = if (bitmap.width > maxDimension || bitmap.height > maxDimension) {
        val scale = maxDimension.toFloat() / maxOf(bitmap.width, bitmap.height)
        Bitmap.createScaledBitmap(
          bitmap,
          (bitmap.width * scale).toInt().coerceAtLeast(1),
          (bitmap.height * scale).toInt().coerceAtLeast(1),
          true,
        )
      } else {
        bitmap
      }
      val out = ByteArrayOutputStream()
      scaled.compress(Bitmap.CompressFormat.JPEG, quality, out)
      return android.util.Base64.encodeToString(out.toByteArray(), android.util.Base64.NO_WRAP)
    }
  }
}
