package com.example.data.backup

import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.example.data.AssistantMode
import com.example.data.SettingsRepository
import com.example.data.db.AppDatabase
import com.example.data.db.ConversationEntity
import com.example.data.db.GenAiDatabaseEncryption
import com.example.data.db.MessageEntity
import java.io.File
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class GenAiBackupInstrumentedTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val sourceName = "genai-backup-source-test.db"
  private val targetName = "genai-backup-target-test.db"

  @Before
  fun preserveExistingImages() {
    val images = File(context.filesDir, "images")
    val preserved = preservedImagesDir()
    preserved.deleteRecursively()
    if (images.exists()) check(images.renameTo(preserved))
  }

  @After
  fun cleanup() {
    deleteTestDatabases()
    File(context.filesDir, "images").deleteRecursively()
    val preserved = preservedImagesDir()
    if (preserved.exists()) check(preserved.renameTo(File(context.filesDir, "images")))
  }

  private fun preservedImagesDir() = File(context.filesDir, "images.pre-backup-instrumented-test")

  private fun deleteTestDatabases() {
    listOf(sourceName, targetName).forEach { name ->
      val file = context.getDatabasePath(name)
      listOf(File(file.path + "-wal"), File(file.path + "-shm"), File(file.path + "-journal"), file).forEach { it.delete() }
    }
  }

  @Test
  fun encryptedSqlCipherBackupRestoresRowsSettingsAndImageIntoFreshEncryptedSqlCipherStore() = runBlocking {
    deleteTestDatabases()
    val imageBytes = byteArrayOf(10, 20, 30, 40)
    val imageDir = File(context.filesDir, "images").apply { mkdirs() }
    val sourceImage = File(imageDir, "instrumented-source.jpg")
    sourceImage.writeBytes(imageBytes)

    val settings = SettingsRepository(context)
    settings.setMode(AssistantMode.TUTOR)
    settings.setCloudSyncEnabled(true)
    settings.setPreferLocalAi(false)

    val sourceDatabase = encryptedDatabase(sourceName)
    sourceDatabase.chatDao().upsertConversation(
      ConversationEntity(
        id = "conversation-instrumented",
        title = "encrypted backup instrumented",
        modeId = "tutor",
        createdAt = 10L,
        updatedAt = 20L,
        lastSyncedAt = 30L,
      )
    )
    sourceDatabase.chatDao().upsertMessage(
      MessageEntity(
        id = "message-instrumented",
        conversationId = "conversation-instrumented",
        role = "user",
        text = "instrumented portable backup",
        imagePath = sourceImage.absolutePath,
        createdAt = 15L,
      )
    )

    val sourceRepository = GenAiBackupRepository(sourceDatabase, settings, context.filesDir)
    val passphrase = "instrumented backup passphrase".toCharArray()
    val encrypted = GenAiLocalBackupCodec.encrypt(sourceRepository.collect(), passphrase)
    assertTrue(encrypted.startsWith("genai-enc-v2.600000."))
    assertFalse(encrypted.contains("instrumented portable backup"))

    val targetDatabase = encryptedDatabase(targetName)
    val targetRepository = GenAiBackupRepository(targetDatabase, settings, context.filesDir)
    val backup = GenAiLocalBackupCodec.decrypt(encrypted, passphrase)
    val summary = targetRepository.restore(backup)

    assertEquals(2, summary.restoredRows)
    assertEquals(0, summary.existingRowsKept)
    val conversation = targetDatabase.chatDao().conversation("conversation-instrumented")
    assertEquals("encrypted backup instrumented", conversation?.title)
    assertEquals(null, conversation?.lastSyncedAt)
    val message = targetDatabase.chatDao().message("message-instrumented")
    assertEquals("instrumented portable backup", message?.text)
    assertTrue(message?.imagePath?.let { File(it).readBytes().contentEquals(imageBytes) } == true)
    assertEquals(AssistantMode.TUTOR, settings.mode.first())
    assertEquals(false, settings.cloudSyncEnabled.first())
    assertEquals(false, settings.preferLocalAi.first())

    sourceDatabase.close()
    targetDatabase.close()
  }

  private fun encryptedDatabase(name: String): AppDatabase =
    Room.databaseBuilder(context, AppDatabase::class.java, name)
      .openHelperFactory(
        GenAiDatabaseEncryption.prepareAndCreateFactory(
          context,
          databaseName = name,
          prefsName = "genai-security-backup-instrumented-$name",
          wrappingKeyAlias = "genai-db-wrap-backup-instrumented-$name",
        )
      )
      .allowMainThreadQueries()
      .build()
}
