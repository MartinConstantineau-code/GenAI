package com.example.data.backup

import androidx.room.withTransaction
import com.example.data.SettingsRepository
import com.example.data.db.AppDatabase
import com.example.data.db.ConversationEntity
import com.example.data.db.MessageEntity
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal data class GenAiBackupRestoreSummary(
  val restoredRows: Int,
  val existingRowsKept: Int,
)

/** Snapshot and non-destructive restore for GenAI's encrypted local relational store. */
internal class GenAiBackupRepository(
  private val database: AppDatabase,
  private val settingsRepository: SettingsRepository,
  private val filesDir: File,
) {
  private val dao = database.chatDao()
  private val imagesDir: File get() = File(filesDir, "images")

  suspend fun collect(): GenAiLocalBackup = withContext(Dispatchers.IO) {
    database.withTransaction {
      val conversations = dao.allConversations().map { it.copy(lastSyncedAt = null) }
      val storedMessages = dao.allMessages()
      val attachments = storedMessages.mapNotNull { message ->
        val path = message.imagePath ?: return@mapNotNull null
        val file = File(path)
        if (!file.isFile) {
          throw BackupValidationException("An attached image needed for backup is missing.")
        }
        GenAiBackupAttachment(message.id, file.readBytes())
      }
      GenAiLocalBackup(
        createdAtMillis = System.currentTimeMillis(),
        settings = settingsRepository.collectBackupSettings(),
        conversations = conversations,
        messages = storedMessages.map(::toBackupMessage),
        attachments = attachments,
      ).also { GenAiLocalBackupCodec.validate(it) }
    }
  }

  suspend fun restore(backup: GenAiLocalBackup): GenAiBackupRestoreSummary = withContext(Dispatchers.IO) {
    GenAiLocalBackupCodec.validate(backup)
    val attachments = backup.attachments.associateBy { it.messageId }
    val createdFiles = mutableListOf<File>()
    var databaseCommitted = false
    try {
      val summary = database.withTransaction {
        var restored = 0
        var existing = 0

        backup.conversations.forEach { row ->
          when (val current = dao.conversation(row.id)) {
            null -> {
              dao.upsertConversation(row.copy(lastSyncedAt = null))
              restored++
            }
            else -> if (sameConversationIgnoringSyncState(current, row)) {
              existing++
            } else {
              throw BackupValidationException("Backup conflicts with an existing conversation (${row.id}); restore was not applied.")
            }
          }
        }

        backup.messages.forEach { row ->
          val current = dao.message(row.id)
          if (current == null) {
            val imagePath = if (row.hasImage) {
              val attachment = attachments[row.id]
                ?: throw BackupValidationException("Backup image attachment is missing.")
              writeNewImage(row.id, attachment.bytes, createdFiles).absolutePath
            } else {
              null
            }
            dao.upsertMessage(
              MessageEntity(
                id = row.id,
                conversationId = row.conversationId,
                role = row.role,
                text = row.text,
                imagePath = imagePath,
                createdAt = row.createdAt,
                error = row.error,
              )
            )
            restored++
          } else if (toBackupMessage(current) == row) {
            if (row.hasImage) repairMissingImage(current, attachments[row.id], createdFiles)
            existing++
          } else {
            throw BackupValidationException("Backup conflicts with an existing message (${row.id}); restore was not applied.")
          }
        }
        GenAiBackupRestoreSummary(restored, existing)
      }
      databaseCommitted = true
      settingsRepository.restoreBackupSettings(backup.settings)
      summary
    } catch (failure: Exception) {
      if (!databaseCommitted) createdFiles.forEach { it.delete() }
      throw failure
    }
  }

  private fun writeNewImage(messageId: String, bytes: ByteArray, createdFiles: MutableList<File>): File {
    imagesDir.mkdirs()
    val file = File(imagesDir, "restored-${messageId.filter { it.isLetterOrDigit() || it == '-' }}-${UUID.randomUUID()}.jpg")
    file.writeBytes(bytes)
    createdFiles.add(file)
    return file
  }

  private fun repairMissingImage(
    current: MessageEntity,
    attachment: GenAiBackupAttachment?,
    createdFiles: MutableList<File>,
  ) {
    val path = current.imagePath ?: return
    val file = File(path)
    if (file.isFile) return
    if (attachment == null) throw BackupValidationException("Backup image attachment is missing.")
    val imagesRoot = imagesDir.canonicalFile
    val parent = file.parentFile?.canonicalFile ?: throw BackupValidationException("Existing image path is invalid.")
    if (parent != imagesRoot) throw BackupValidationException("Existing image path is outside app image storage.")
    file.parentFile?.mkdirs()
    file.writeBytes(attachment.bytes)
    createdFiles.add(file)
  }

  private fun sameConversationIgnoringSyncState(left: ConversationEntity, right: ConversationEntity): Boolean =
    left.copy(lastSyncedAt = null) == right.copy(lastSyncedAt = null)

  private fun toBackupMessage(message: MessageEntity): GenAiBackupMessage = GenAiBackupMessage(
    id = message.id,
    conversationId = message.conversationId,
    role = message.role,
    text = message.text,
    hasImage = message.imagePath != null,
    createdAt = message.createdAt,
    error = message.error,
  )
}
