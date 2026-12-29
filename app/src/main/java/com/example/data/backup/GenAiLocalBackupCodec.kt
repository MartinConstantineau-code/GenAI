package com.example.data.backup

import android.util.Base64
import com.example.data.AssistantMode
import com.example.data.GenAiBackupSettings
import com.example.data.db.ConversationEntity
import org.json.JSONArray
import org.json.JSONObject

internal class BackupValidationException(message: String) : IllegalArgumentException(message)

internal data class GenAiBackupMessage(
  val id: String,
  val conversationId: String,
  val role: String,
  val text: String,
  val hasImage: Boolean,
  val createdAt: Long,
  val error: Boolean,
)

internal data class GenAiBackupAttachment(
  val messageId: String,
  val bytes: ByteArray,
)

internal data class GenAiLocalBackup(
  val createdAtMillis: Long,
  val settings: GenAiBackupSettings,
  val conversations: List<ConversationEntity>,
  val messages: List<GenAiBackupMessage>,
  val attachments: List<GenAiBackupAttachment>,
)

/** Strict codec for GenAI's portable encrypted local-backup payload. */
object GenAiLocalBackupCodec {
  const val MAX_CONVERSATIONS = 10_000
  const val MAX_MESSAGES = 100_000
  const val MAX_ATTACHMENTS = 5_000
  const val MAX_FILE_CHARS = 32 * 1024 * 1024
  private const val FORMAT = "genai-android-local-backup"
  private const val VERSION = 1

  private val coverage: JSONObject
    get() = JSONObject()
      .put("conversations_messages", "included_including_deleted_conversations")
      .put("image_attachments", "included_as_encrypted_base64")
      .put("non_secret_settings", "included")
      .put("sync_credentials", "excluded_never_in_backup")
      .put("cloud_sync_enabled", "restored_off_until_user_reenables")
      .put("firestore_sync_markers", "reset_for_explicit_resync")
      .put("downloaded_model_files", "excluded_redownloadable")
      .put("unreferenced_cache_files", "excluded_ephemeral")

  internal fun encrypt(backup: GenAiLocalBackup, passphrase: CharArray): String {
    validate(backup)
    val plaintext = encode(backup).toString()
    if (plaintext.length > MAX_FILE_CHARS) {
      throw BackupValidationException("Backup contents are too large for this version (${MAX_FILE_CHARS / 1024 / 1024} MiB limit).")
    }
    return GenAiBackupCrypto.encrypt(plaintext, passphrase)
  }

  internal fun decrypt(payload: String, passphrase: CharArray): GenAiLocalBackup {
    require(payload.length <= MAX_FILE_CHARS * 2) { "Backup file is too large" }
    if (!GenAiBackupCrypto.isEncryptedBackup(payload)) {
      throw BackupValidationException("Backup file is not encrypted or uses an unsupported format.")
    }
    val plaintext = GenAiBackupCrypto.decrypt(payload, passphrase)
      ?: throw BackupValidationException("Backup could not be decrypted; check the passphrase and file integrity.")
    return decode(JSONObject(plaintext)).also { validate(it) }
  }

  internal fun encode(backup: GenAiLocalBackup): JSONObject {
    val root = JSONObject()
      .put("format", FORMAT)
      .put("version", VERSION)
      .put("created_at_ms", backup.createdAtMillis)
      .put("settings", JSONObject()
        .put("mode_id", backup.settings.modeId)
        .put("cloud_sync_enabled", backup.settings.cloudSyncEnabled)
        .put("prefer_local_ai", backup.settings.preferLocalAi))
      .put("coverage", coverage)

    root.put("conversations", JSONArray().also { array ->
      backup.conversations.forEach { row ->
        array.put(JSONObject()
          .put("id", row.id)
          .put("title", row.title)
          .put("mode_id", row.modeId)
          .put("created_at", row.createdAt)
          .put("updated_at", row.updatedAt)
          .put("deleted", row.deleted))
      }
    })
    root.put("messages", JSONArray().also { array ->
      backup.messages.forEach { row ->
        array.put(JSONObject()
          .put("id", row.id)
          .put("conversation_id", row.conversationId)
          .put("role", row.role)
          .put("text", row.text)
          .put("has_image", row.hasImage)
          .put("created_at", row.createdAt)
          .put("error", row.error))
      }
    })
    root.put("attachments", JSONArray().also { array ->
      backup.attachments.forEach { row ->
        array.put(JSONObject()
          .put("message_id", row.messageId)
          .put("data", Base64.encodeToString(row.bytes, Base64.NO_WRAP)))
      }
    })
    return root
  }

  internal fun decode(root: JSONObject): GenAiLocalBackup {
    try {
      root.requireKeys("format", "version", "created_at_ms", "settings", "coverage", "conversations", "messages", "attachments")
      if (root.requiredString("format") != FORMAT) throw BackupValidationException("Unsupported backup format.")
      if (root.requiredInt("version") != VERSION) throw BackupValidationException("Unsupported backup version.")
      val settingsObject = root.getJSONObject("settings")
      settingsObject.requireKeys("mode_id", "cloud_sync_enabled", "prefer_local_ai")
      val settings = GenAiBackupSettings(
        modeId = settingsObject.requiredString("mode_id"),
        cloudSyncEnabled = settingsObject.requiredBoolean("cloud_sync_enabled"),
        preferLocalAi = settingsObject.requiredBoolean("prefer_local_ai"),
      )
      if (!jsonObjectEquals(root.getJSONObject("coverage"), coverage)) {
        throw BackupValidationException("Backup coverage map is invalid.")
      }

      val conversations = root.getJSONArray("conversations").mapObjects { row ->
        row.requireKeys("id", "title", "mode_id", "created_at", "updated_at", "deleted")
        ConversationEntity(
          id = row.requiredString("id"),
          title = row.requiredString("title"),
          modeId = row.requiredString("mode_id"),
          createdAt = row.requiredLong("created_at"),
          updatedAt = row.requiredLong("updated_at"),
          lastSyncedAt = null,
          deleted = row.requiredBoolean("deleted"),
        )
      }
      val messages = root.getJSONArray("messages").mapObjects { row ->
        row.requireKeys("id", "conversation_id", "role", "text", "has_image", "created_at", "error")
        GenAiBackupMessage(
          id = row.requiredString("id"),
          conversationId = row.requiredString("conversation_id"),
          role = row.requiredString("role"),
          text = row.requiredString("text"),
          hasImage = row.requiredBoolean("has_image"),
          createdAt = row.requiredLong("created_at"),
          error = row.requiredBoolean("error"),
        )
      }
      val attachments = root.getJSONArray("attachments").mapObjects { row ->
        row.requireKeys("message_id", "data")
        val encoded = row.requiredString("data")
        val bytes = try {
          Base64.decode(encoded, Base64.DEFAULT)
        } catch (_: IllegalArgumentException) {
          throw BackupValidationException("Backup image attachment is malformed.")
        }
        GenAiBackupAttachment(row.requiredString("message_id"), bytes)
      }
      return GenAiLocalBackup(
        createdAtMillis = root.requiredLong("created_at_ms"),
        settings = settings,
        conversations = conversations,
        messages = messages,
        attachments = attachments,
      )
    } catch (invalid: BackupValidationException) {
      throw invalid
    } catch (_: Exception) {
      throw BackupValidationException("Backup structure is invalid.")
    }
  }

  internal fun validate(backup: GenAiLocalBackup) {
    with(backup) {
    if (createdAtMillis <= 0 || createdAtMillis > System.currentTimeMillis() + 300_000) invalid("Backup timestamp is invalid")
    if (settings.modeId !in AssistantMode.entries.map { it.id }) invalid("Backup settings are invalid")
    if (conversations.size > MAX_CONVERSATIONS) invalid("Backup has too many conversations")
    if (messages.size > MAX_MESSAGES) invalid("Backup has too many messages")
    if (attachments.size > MAX_ATTACHMENTS) invalid("Backup has too many image attachments")

    val conversationIds = HashSet<String>()
    conversations.forEach { row ->
      validId(row.id, "conversation")
      if (!conversationIds.add(row.id)) invalid("Duplicate conversation")
      requireLength(row.title, 1_000, "conversation title")
      if (row.modeId !in AssistantMode.entries.map { it.id }) invalid("Conversation mode is invalid")
      if (row.createdAt < 0 || row.updatedAt < 0 || row.updatedAt < row.createdAt) invalid("Conversation timestamps are invalid")
      if (row.lastSyncedAt != null) invalid("Backup contains non-portable sync state")
    }

    val messageIds = HashSet<String>()
    val messagesById = HashMap<String, GenAiBackupMessage>()
    messages.forEach { row ->
      validId(row.id, "message")
      validId(row.conversationId, "message conversation")
      if (!messageIds.add(row.id)) invalid("Duplicate message")
      if (row.conversationId !in conversationIds) invalid("Message references a missing conversation")
      if (row.role !in setOf("user", "model")) invalid("Message role is invalid")
      requireLength(row.text, 1_000_000, "message text")
      if (row.createdAt < 0) invalid("Message timestamp is invalid")
      messagesById[row.id] = row
    }

    val attachmentIds = HashSet<String>()
    attachments.forEach { row ->
      validId(row.messageId, "attachment message")
      if (!attachmentIds.add(row.messageId)) invalid("Duplicate image attachment")
      val message = messagesById[row.messageId] ?: invalid("Image attachment references a missing message")
      if (!message.hasImage) invalid("Image attachment does not match its message")
      if (row.bytes.isEmpty()) invalid("Image attachment is empty")
    }
    messages.forEach { row ->
      if (row.hasImage && row.id !in attachmentIds) invalid("Image attachment is missing")
    }
    }
  }

  private fun validId(value: String, label: String) {
    if (value.isBlank() || value.length > 128) invalid("$label identifier is invalid")
  }

  private fun requireLength(value: String, max: Int, label: String) {
    if (value.length > max) invalid("$label is too large")
  }

  private fun invalid(message: String): Nothing = throw BackupValidationException(message)

  private inline fun <T> JSONArray.mapObjects(transform: (JSONObject) -> T): List<T> =
    (0 until length()).map { index ->
      val value = get(index)
      if (value !is JSONObject) throw BackupValidationException("Backup structure is invalid.")
      transform(value)
    }

  private fun JSONObject.requireKeys(vararg keys: String) {
    val actual = keys().asSequence().toSet()
    if (actual != keys.toSet()) throw BackupValidationException("Backup object fields are invalid.")
  }

  private fun JSONObject.requiredString(key: String): String {
    val value = get(key)
    require(value is String) { "Backup field $key is malformed" }
    return value
  }

  private fun JSONObject.requiredBoolean(key: String): Boolean {
    val value = get(key)
    require(value is Boolean) { "Backup field $key is malformed" }
    return value
  }

  private fun JSONObject.requiredInt(key: String): Int {
    val value = get(key)
    require(value is Int || value is Long) { "Backup field $key is malformed" }
    val long = value.toLong()
    require(long in Int.MIN_VALUE..Int.MAX_VALUE) { "Backup field $key is out of range" }
    return long.toInt()
  }

  private fun JSONObject.requiredLong(key: String): Long {
    val value = get(key)
    require(value is Int || value is Long) { "Backup field $key is malformed" }
    return value.toLong()
  }

  private fun jsonObjectEquals(left: JSONObject, right: JSONObject): Boolean {
    val leftKeys = left.keys().asSequence().toSet()
    if (leftKeys != right.keys().asSequence().toSet()) return false
    return leftKeys.all { key -> left.get(key) == right.get(key) }
  }
}
