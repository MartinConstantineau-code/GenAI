package com.example.data

import com.example.data.db.AppDatabase
import com.example.data.db.ConversationEntity
import com.example.data.db.MessageEntity
import java.util.UUID
import kotlinx.coroutines.flow.Flow

class ChatRepository(private val db: AppDatabase) {
  private val dao = db.chatDao()

  fun conversations(): Flow<List<ConversationEntity>> = dao.conversations()

  fun messages(conversationId: String): Flow<List<MessageEntity>> = dao.messages(conversationId)

  suspend fun createConversation(mode: AssistantMode): ConversationEntity {
    val now = System.currentTimeMillis()
    val conversation = ConversationEntity(
      id = UUID.randomUUID().toString(),
      title = "New conversation",
      modeId = mode.id,
      createdAt = now,
      updatedAt = now,
    )
    dao.upsertConversation(conversation)
    return conversation
  }

  suspend fun addMessage(
    conversationId: String,
    role: String,
    text: String,
    imagePath: String? = null,
    error: Boolean = false,
  ): MessageEntity {
    val now = System.currentTimeMillis()
    val message = MessageEntity(
      id = UUID.randomUUID().toString(),
      conversationId = conversationId,
      role = role,
      text = text,
      imagePath = imagePath,
      createdAt = now,
      error = error,
    )
    dao.upsertMessage(message)
    dao.conversation(conversationId)?.let { dao.updateConversation(it.copy(updatedAt = now)) }
    return message
  }

  suspend fun updateMessage(message: MessageEntity) = dao.upsertMessage(message)

  /** Titles the conversation from its first user message — strips filler so
   *  the list stays readable. */
  suspend fun maybeAutoTitle(conversationId: String, firstUserText: String) {
    val conversation = dao.conversation(conversationId) ?: return
    if (conversation.title != "New conversation") return
    val cleaned = firstUserText
      .replace(Regex("^(hey|hi|hello|please|can you|could you|tell me|what is|what's)\\s+", RegexOption.IGNORE_CASE), "")
      .trim()
      .replaceFirstChar { if (it.isLowerCase()) it.titlecase() else it.toString() }
    val title = if (cleaned.length > 40) cleaned.take(40).trimEnd() + "…" else cleaned
    if (title.isNotEmpty()) {
      dao.updateConversation(conversation.copy(title = title, updatedAt = System.currentTimeMillis()))
    }
  }

  suspend fun renameConversation(conversationId: String, title: String) {
    dao.conversation(conversationId)?.let {
      dao.updateConversation(it.copy(title = title, updatedAt = System.currentTimeMillis()))
    }
  }

  suspend fun deleteConversation(conversationId: String) {
    dao.markConversationDeleted(conversationId, System.currentTimeMillis())
  }

  suspend fun conversationList(): List<ConversationEntity> = dao.conversationList()

  suspend fun messageList(conversationId: String): List<MessageEntity> = dao.messageList(conversationId)

  suspend fun conversation(id: String): ConversationEntity? = dao.conversation(id)

  /** Marks sync state after a successful Firestore push. */
  suspend fun markSynced(conversationId: String) {
    dao.conversation(conversationId)?.let {
      dao.updateConversation(it.copy(lastSyncedAt = System.currentTimeMillis()))
    }
  }
}
