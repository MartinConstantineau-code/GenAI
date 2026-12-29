package com.example.data.db

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Delete
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Update
import kotlinx.coroutines.flow.Flow

@Dao
interface ChatDao {
  @Query("SELECT * FROM conversations WHERE deleted = 0 ORDER BY updatedAt DESC")
  fun conversations(): Flow<List<ConversationEntity>>

  @Query("SELECT * FROM conversations WHERE deleted = 0 ORDER BY updatedAt DESC")
  suspend fun conversationList(): List<ConversationEntity>

  @Query("SELECT * FROM conversations ORDER BY updatedAt ASC")
  suspend fun allConversations(): List<ConversationEntity>

  @Query("SELECT * FROM conversations WHERE id = :id")
  suspend fun conversation(id: String): ConversationEntity?

  @Insert(onConflict = OnConflictStrategy.REPLACE)
  suspend fun upsertConversation(conversation: ConversationEntity)

  @Update
  suspend fun updateConversation(conversation: ConversationEntity)

  @Query("UPDATE conversations SET deleted = 1, updatedAt = :at WHERE id = :id")
  suspend fun markConversationDeleted(id: String, at: Long)

  @Query("SELECT * FROM messages WHERE conversationId = :conversationId ORDER BY createdAt ASC")
  fun messages(conversationId: String): Flow<List<MessageEntity>>

  @Query("SELECT * FROM messages WHERE conversationId = :conversationId ORDER BY createdAt ASC")
  suspend fun messageList(conversationId: String): List<MessageEntity>

  @Query("SELECT * FROM messages ORDER BY createdAt ASC")
  suspend fun allMessages(): List<MessageEntity>

  @Query("SELECT * FROM messages WHERE id = :id")
  suspend fun message(id: String): MessageEntity?

  @Insert(onConflict = OnConflictStrategy.REPLACE)
  suspend fun upsertMessage(message: MessageEntity)

  @Query("DELETE FROM messages WHERE conversationId = :conversationId")
  suspend fun deleteMessages(conversationId: String)

  @Query("SELECT COUNT(*) FROM messages WHERE conversationId = :conversationId")
  suspend fun messageCount(conversationId: String): Int
}

@Database(entities = [ConversationEntity::class, MessageEntity::class], version = 1, exportSchema = true)
abstract class AppDatabase : RoomDatabase() {
  abstract fun chatDao(): ChatDao

  companion object {
    @Volatile private var instance: AppDatabase? = null

    fun get(context: Context): AppDatabase =
      instance ?: synchronized(this) {
        instance ?: Room.databaseBuilder(context.applicationContext, AppDatabase::class.java, "genai.db")
          .openHelperFactory(GenAiDatabaseEncryption.prepareAndCreateFactory(context.applicationContext))
          .build()
          .also { instance = it }
      }
  }
}
