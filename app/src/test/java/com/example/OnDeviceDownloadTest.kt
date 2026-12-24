package com.example

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.example.ondevice.ModelPreset
import com.example.ondevice.OnDeviceEngine
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class OnDeviceDownloadTest {
  private lateinit var server: MockWebServer
  private lateinit var app: Application
  private lateinit var engine: OnDeviceEngine

  @Before
  fun setUp() {
    server = MockWebServer()
    server.start()
    app = ApplicationProvider.getApplicationContext()
    File(app.filesDir, "models").deleteRecursively()
    engine = OnDeviceEngine(app)
  }

  @After
  fun tearDown() {
    server.shutdown()
    File(app.filesDir, "models").deleteRecursively()
  }

  @Test
  fun `fresh download verifies size hash and final file`() = runTest {
    val bytes = modelBytes(4096)
    server.enqueue(MockResponse().setResponseCode(200).setBody(Buffer().write(bytes)))

    val result = engine.download(presetFor(bytes), onProgress = {})

    assertTrue(result.exceptionOrNull()?.message, result.isSuccess)
    assertArrayEquals(bytes, File(engine.modelsDir(), TEST_FILE).readBytes())
    assertTrue(!File(engine.modelsDir(), "$TEST_FILE.part").exists())
  }

  @Test
  fun `resume sends range appends remainder and verifies final hash`() = runTest {
    val bytes = modelBytes(4096)
    val resumeAt = 1536
    val partial = File(engine.modelsDir(), "$TEST_FILE.part")
    engine.modelsDir().mkdirs()
    partial.writeBytes(bytes.copyOfRange(0, resumeAt))
    server.enqueue(
      MockResponse()
        .setResponseCode(206)
        .addHeader("Content-Range", "bytes $resumeAt-${bytes.size - 1}/${bytes.size}")
        .setBody(Buffer().write(bytes.copyOfRange(resumeAt, bytes.size)))
    )

    val result = engine.download(presetFor(bytes), onProgress = {})

    assertTrue(result.exceptionOrNull()?.message, result.isSuccess)
    assertArrayEquals(bytes, File(engine.modelsDir(), TEST_FILE).readBytes())
    val request = server.takeRequest(1, TimeUnit.SECONDS)
    assertEquals("bytes=$resumeAt-", request?.getHeader("Range"))
  }

  @Test
  fun `server ignoring range restarts cleanly instead of corrupting the model`() = runTest {
    val bytes = modelBytes(4096)
    val partial = File(engine.modelsDir(), "$TEST_FILE.part")
    engine.modelsDir().mkdirs()
    partial.writeBytes(bytes.copyOfRange(0, 1000))
    server.enqueue(MockResponse().setResponseCode(200).setBody(Buffer().write(bytes)))

    val result = engine.download(presetFor(bytes), onProgress = {})

    assertTrue(result.exceptionOrNull()?.message, result.isSuccess)
    assertArrayEquals(bytes, File(engine.modelsDir(), TEST_FILE).readBytes())
  }

  @Test
  fun `corrupt completed partial is rejected`() = runTest {
    val bytes = modelBytes(4096)
    val partial = File(engine.modelsDir(), "$TEST_FILE.part")
    engine.modelsDir().mkdirs()
    partial.writeBytes(bytes.copyOf().also { it[0] = (it[0] + 1).toByte() })
    server.enqueue(MockResponse().setResponseCode(200).setBody(Buffer().write(bytes)))

    val result = engine.download(presetFor(bytes), onProgress = {})

    assertTrue(result.exceptionOrNull()?.message, result.isSuccess)
    assertArrayEquals(bytes, File(engine.modelsDir(), TEST_FILE).readBytes())
  }

  @Test
  fun `cancelling keeps a partial file available for resume`() = runBlocking {
    val bytes = modelBytes(256 * 1024)
    server.enqueue(
      MockResponse()
        .setResponseCode(200)
        .setBody(Buffer().write(bytes))
        .throttleBody(1024, 100, TimeUnit.MILLISECONDS)
    )

    val job = launch { engine.download(presetFor(bytes), onProgress = {}) }
    delay(350)
    job.cancel()
    engine.cancelDownload()
    job.join()

    val partial = File(engine.modelsDir(), "$TEST_FILE.part")
    assertTrue(partial.exists())
    assertTrue(partial.length() > 0)
    assertTrue(partial.length() < bytes.size)
    assertTrue(!File(engine.modelsDir(), TEST_FILE).exists())
  }

  private fun presetFor(bytes: ByteArray): ModelPreset = ModelPreset(
    id = "test",
    label = "Test model",
    url = server.url("/model").toString(),
    fileName = TEST_FILE,
    sizeMb = 1,
    expectedBytes = bytes.size.toLong(),
    sha256 = sha256(bytes),
  )

  private fun modelBytes(size: Int) = ByteArray(size) { (it % 251).toByte() }

  private fun sha256(bytes: ByteArray): String =
    MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

  private companion object {
    const val TEST_FILE = "test-model.litertlm"
  }
}
