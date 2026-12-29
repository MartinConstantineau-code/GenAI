package com.example.data.backup

import android.content.Context
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.example.data.AssistantMode
import com.example.data.SettingsRepository
import com.example.data.db.AppDatabase
import com.example.data.db.ConversationEntity
import com.example.data.db.MessageEntity
import java.io.File
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class GenAiBackupRepositoryTest {
  private val context = ApplicationProvider.getApplicationContext<Context>()
  private val databases = mutableListOf<AppDatabase>()

  @After
  fun cleanup() {
    databases.forEach { it.close() }
    File(context.filesDir, "images").deleteRecursively()
  }

  @Test
  fun encryptedBackupRestoresRowsSettingsAndImageIntoFreshStore() = runBlocking<Unit> {
    val imageBytes = byteArrayOf(1, 2, 3, 4, 5)
    val source = repositoryWithSampleData(imageBytes)
    val targetDatabase = database()
    val target = GenAiBackupRepository(targetDatabase, SettingsRepository(context), context.filesDir)
    val passphrase = "correct backup passphrase".toCharArray()

    val encrypted = GenAiLocalBackupCodec.encrypt(source.collect(), passphrase)
    assertTrue(encrypted.startsWith("genai-enc-v2.600000."))
    assertFalse(encrypted.contains("portable restore marker"))

    SettingsRepository(context).setCloudSyncEnabled(false)
    val backup = GenAiLocalBackupCodec.decrypt(encrypted, passphrase)
    val summary = target.restore(backup)

    assertEquals(2, summary.restoredRows)
    assertEquals(0, summary.existingRowsKept)
    val dao = targetDatabase.chatDao()
    assertEquals("portable restore marker", dao.conversation("conversation1")?.title)
    assertEquals(null, dao.conversation("conversation1")?.lastSyncedAt)
    val message = dao.message("message1")
    assertNotNull(message)
    assertEquals("user", message?.role)
    assertTrue(message?.imagePath?.let { File(it).readBytes().contentEquals(imageBytes) } == true)

    val settings = SettingsRepository(context)
    assertEquals(AssistantMode.CODER, settings.mode.first())
    assertEquals(false, settings.cloudSyncEnabled.first())
    assertEquals(false, settings.preferLocalAi.first())
  }

  @Test
  fun secondRestoreIsIdempotentAndDoesNotDuplicateImageFiles() = runBlocking<Unit> {
    val source = repositoryWithSampleData(byteArrayOf(9, 8, 7))
    val targetDatabase = database()
    val target = GenAiBackupRepository(targetDatabase, SettingsRepository(context), context.filesDir)
    val passphrase = "correct backup passphrase".toCharArray()
    val backup = GenAiLocalBackupCodec.decrypt(GenAiLocalBackupCodec.encrypt(source.collect(), passphrase), passphrase)

    target.restore(backup)
    val second = target.restore(backup)

    assertEquals(0, second.restoredRows)
    assertEquals(2, second.existingRowsKept)
    assertEquals(1, File(context.filesDir, "images").listFiles()?.count { it.name.startsWith("restored-") })
  }

  @Test
  fun wrongPassphraseTamperingAndPlaintextFailClosed() = runBlocking<Unit> {
    val source = repositoryWithSampleData(byteArrayOf(1))
    val encrypted = GenAiLocalBackupCodec.encrypt(source.collect(), "correct backup passphrase".toCharArray())

    assertInvalid { GenAiLocalBackupCodec.decrypt(encrypted, "wrong backup passphrase".toCharArray()) }
    assertInvalid { GenAiLocalBackupCodec.decrypt(encrypted.dropLast(4) + "AAAA", "correct backup passphrase".toCharArray()) }
    assertInvalid { GenAiLocalBackupCodec.decrypt("{\"plaintext\":true}", "correct backup passphrase".toCharArray()) }
  }

  @Test
  fun conflictingConversationRollsBackWholeDatabaseRestore() = runBlocking<Unit> {
    val source = repositoryWithSampleData(byteArrayOf(1))
    val targetDatabase = database()
    targetDatabase.chatDao().upsertConversation(sampleConversation().copy(title = "different local title"))
    val target = GenAiBackupRepository(targetDatabase, SettingsRepository(context), context.filesDir)
    val passphrase = "correct backup passphrase".toCharArray()
    val backup = GenAiLocalBackupCodec.decrypt(GenAiLocalBackupCodec.encrypt(source.collect(), passphrase), passphrase)

    assertInvalidSuspend { target.restore(backup) }

    assertEquals("different local title", targetDatabase.chatDao().conversation("conversation1")?.title)
    assertEquals(null, targetDatabase.chatDao().message("message1"))
  }

  @Test
  fun orphanMessageIsRejected() {
    val backup = GenAiLocalBackup(
      createdAtMillis = System.currentTimeMillis(),
      settings = com.example.data.GenAiBackupSettings("general", false, true),
      conversations = emptyList(),
      messages = listOf(GenAiBackupMessage("m", "missing", "user", "orphan", false, 1L, false)),
      attachments = emptyList(),
    )

    assertInvalid { GenAiLocalBackupCodec.validate(backup) }
  }

  private suspend fun repositoryWithSampleData(imageBytes: ByteArray): GenAiBackupRepository {
    val db = database()
    val imageDir = File(context.filesDir, "images").apply { mkdirs() }
    val image = File(imageDir, "source-image.jpg")
    image.writeBytes(imageBytes)
    val dao = db.chatDao()
    dao.upsertConversation(sampleConversation().copy(lastSyncedAt = 123L))
    dao.upsertMessage(
      MessageEntity(
        id = "message1",
        conversationId = "conversation1",
        role = "user",
        text = "portable restore marker",
        imagePath = image.absolutePath,
        createdAt = 3L,
      )
    )
    val settings = SettingsRepository(context)
    settings.setMode(AssistantMode.CODER)
    settings.setCloudSyncEnabled(true)
    settings.setPreferLocalAi(false)
    return GenAiBackupRepository(db, settings, context.filesDir)
  }

  private fun sampleConversation() = ConversationEntity(
    id = "conversation1",
    title = "portable restore marker",
    modeId = "coder",
    createdAt = 1L,
    updatedAt = 2L,
  )

  private fun database(): AppDatabase =
    Room.inMemoryDatabaseBuilder(context, AppDatabase::class.java)
      .allowMainThreadQueries()
      .build()
      .also { databases.add(it) }

  private fun assertInvalid(block: () -> Unit) {
    try {
      block()
      fail("Expected backup validation failure")
    } catch (_: BackupValidationException) {
    }
  }

  private suspend fun assertInvalidSuspend(block: suspend () -> Unit) {
    try {
      block()
      fail("Expected backup validation failure")
    } catch (_: BackupValidationException) {
    }
  }
}
