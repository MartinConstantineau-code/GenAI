package com.example

import android.database.sqlite.SQLiteDatabase
import androidx.room.Room
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.example.data.db.AppDatabase
import com.example.data.db.GenAiDatabaseEncryption
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class GenAiDatabaseEncryptionMigrationTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val databaseName = "genai-migration-test.db"
  private val database = context.getDatabasePath(databaseName)

  @After
  fun cleanup() {
    deleteWithSidecars(database)
    deleteWithSidecars(retiredFile())
    deleteWithSidecars(encryptingFile())
    context.getSharedPreferences("genai-security-instrumented-test", 0).edit().clear().commit()
  }

  @Test
  fun plaintextRoomDatabaseMigratesToVerifiableEncryptedSqlCipherStore() {
    cleanup()
    createPlaintextRoomDatabase()

    val factory = prepareFactory()

    assertMigratedFiles()
    assertMigratedRoomReadable(factory)
  }

  @Test
  fun interruptedMigrationDiscardsIncompleteCandidateAndRetriesFromPlaintext() {
    cleanup()
    createPlaintextRoomDatabase()
    assertTrue(database.renameTo(retiredFile()))
    encryptingFile().writeBytes(byteArrayOf(1, 2, 3, 4))

    val factory = prepareFactory()

    assertMigratedFiles()
    assertMigratedRoomReadable(factory)
  }

  private fun createPlaintextRoomDatabase() {
    database.parentFile?.mkdirs()
    SQLiteDatabase.openDatabase(
      database.absolutePath,
      null as SQLiteDatabase.CursorFactory?,
      SQLiteDatabase.CREATE_IF_NECESSARY,
    ).use { plaintext ->
      plaintext.enableWriteAheadLogging()
      plaintext.execSQL("CREATE TABLE IF NOT EXISTS `conversations` (`id` TEXT NOT NULL, `title` TEXT NOT NULL, `modeId` TEXT NOT NULL, `createdAt` INTEGER NOT NULL, `updatedAt` INTEGER NOT NULL, `lastSyncedAt` INTEGER, `deleted` INTEGER NOT NULL, PRIMARY KEY(`id`));")
      plaintext.execSQL("CREATE TABLE IF NOT EXISTS `messages` (`id` TEXT NOT NULL, `conversationId` TEXT NOT NULL, `role` TEXT NOT NULL, `text` TEXT NOT NULL, `imagePath` TEXT, `createdAt` INTEGER NOT NULL, `error` INTEGER NOT NULL, PRIMARY KEY(`id`));")
      plaintext.execSQL("CREATE TABLE IF NOT EXISTS room_master_table (id INTEGER PRIMARY KEY,identity_hash TEXT);")
      plaintext.execSQL("INSERT OR REPLACE INTO room_master_table (id,identity_hash) VALUES(42,'68014ec54d0f3759e0a59385f21a1029');")
      plaintext.execSQL("INSERT INTO conversations(id, title, modeId, createdAt, updatedAt, lastSyncedAt, deleted) VALUES('conversation1','Migrated chat','general',1,2,NULL,0);")
      plaintext.execSQL("INSERT INTO messages(id, conversationId, role, text, imagePath, createdAt, error) VALUES('message1','conversation1','user','encrypted migration',NULL,3,0);")
      plaintext.execSQL("PRAGMA user_version = 1;")
    }
    assertTrue(GenAiDatabaseEncryption.isPlaintextSqliteFile(database))
  }

  private fun prepareFactory(): SupportSQLiteOpenHelper.Factory =
    GenAiDatabaseEncryption.prepareAndCreateFactory(
      context,
      databaseName = databaseName,
      prefsName = "genai-security-instrumented-test",
      wrappingKeyAlias = "genai-db-wrap-instrumented-test",
    )

  private fun assertMigratedFiles() {
    assertTrue(database.exists())
    assertFalse(GenAiDatabaseEncryption.isPlaintextSqliteFile(database))
    assertFalse(retiredFile().exists())
    assertFalse(encryptingFile().exists())
  }

  private fun assertMigratedRoomReadable(factory: SupportSQLiteOpenHelper.Factory) {
    val encryptedRoom = Room.databaseBuilder(context, AppDatabase::class.java, databaseName)
      .openHelperFactory(factory)
      .allowMainThreadQueries()
      .build()
    try {
      runBlocking {
        val dao = encryptedRoom.chatDao()
        val conversation = dao.conversation("conversation1")
        assertEquals("Migrated chat", conversation?.title)
        assertEquals("general", conversation?.modeId)
        val message = dao.messageList("conversation1").single()
        assertEquals("encrypted migration", message.text)
        assertEquals("user", message.role)
      }
    } finally {
      encryptedRoom.close()
    }
  }

  private fun retiredFile() = File(database.absolutePath + ".pre-encryption")
  private fun encryptingFile() = File(database.absolutePath + ".encrypting")

  private fun deleteWithSidecars(file: File) {
    listOf(
      File(file.absolutePath + "-wal"),
      File(file.absolutePath + "-shm"),
      File(file.absolutePath + "-journal"),
      file,
    ).forEach { it.delete() }
  }
}
