package com.example.data.db

import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "conversations")
data class ConversationEntity(
  @PrimaryKey val id: String,
  val title: String,
  val modeId: String,
  val createdAt: Long,
  val updatedAt: Long,
  /** Null when never synced; otherwise the Firestore document revision marker. */
  val lastSyncedAt: Long? = null,
  val deleted: Boolean = false,
)

@Entity(tableName = "messages")
data class MessageEntity(
  @PrimaryKey val id: String,
  val conversationId: String,
  val role: String, // "user" | "model"
  val text: String,
  /** Local file path of an attached image, if any. */
  val imagePath: String? = null,
  val createdAt: Long,
  val error: Boolean = false,
)
