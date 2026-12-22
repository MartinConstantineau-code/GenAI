package com.example.ui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.example.ai.GeminiService
import com.example.ai.HistoryTurn
import com.example.data.AssistantMode
import com.example.data.ChatRepository
import com.example.data.SettingsRepository
import com.example.data.db.AppDatabase
import com.example.data.db.ConversationEntity
import com.example.data.db.MessageEntity
import com.example.sync.CloudSync
import java.io.File
import java.io.FileOutputStream
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

@OptIn(ExperimentalCoroutinesApi::class)
class ChatViewModel(application: Application) : AndroidViewModel(application) {

  private val db = AppDatabase.get(application)
  private val repo = ChatRepository(db)
  private val settings = SettingsRepository(application)
  private val gemini = GeminiService()
  private val sync = CloudSync(application)

  val conversations: StateFlow<List<ConversationEntity>> =
    repo.conversations().stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

  val mode: StateFlow<AssistantMode> =
    settings.mode.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), AssistantMode.GENERAL)

  val cloudSyncEnabled: StateFlow<Boolean> =
    settings.cloudSyncEnabled.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), false)

  private val _activeConversationId = MutableStateFlow<String?>(null)
  val activeConversationId: StateFlow<String?> = _activeConversationId.asStateFlow()

  val messages: StateFlow<List<MessageEntity>> = _activeConversationId
    .flatMapLatest { id -> if (id == null) flowOf(emptyList()) else repo.messages(id) }
    .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

  private val _streamingText = MutableStateFlow<String?>(null)
  /** Non-null while a reply is streaming — the partial reply text. */
  val streamingText: StateFlow<String?> = _streamingText.asStateFlow()

  private val _generating = MutableStateFlow(false)
  val generating: StateFlow<Boolean> = _generating.asStateFlow()

  /** One-shot error surface for the UI (snackbar). */
  private val _error = MutableStateFlow<String?>(null)
  val error: StateFlow<String?> = _error.asStateFlow()

  val keyConfigured: Boolean get() = gemini.keyConfigured

  fun syncAvailability() = sync.availability()
  fun signedInEmail(): String? = sync.signedInEmail

  fun clearError() {
    _error.value = null
  }

  fun openConversation(id: String) {
    _activeConversationId.value = id
  }

  fun newConversation() {
    viewModelScope.launch {
      val conversation = repo.createConversation(mode.value)
      _activeConversationId.value = conversation.id
    }
  }

  fun deleteConversation(id: String) {
    viewModelScope.launch {
      repo.deleteConversation(id)
      if (_activeConversationId.value == id) _activeConversationId.value = null
      pushSync(id)
    }
  }

  fun renameConversation(id: String, title: String) {
    viewModelScope.launch {
      repo.renameConversation(id, title)
      pushSync(id)
    }
  }

  fun setMode(newMode: AssistantMode) {
    viewModelScope.launch { settings.setMode(newMode) }
  }

  fun setCloudSyncEnabled(enabled: Boolean) {
    viewModelScope.launch { settings.setCloudSyncEnabled(enabled) }
  }

  /** Copies a picked/captured image into app-private storage and returns its path. */
  fun stageImage(source: Bitmap): String {
    val dir = File(getApplication<Application>().filesDir, "images").apply { mkdirs() }
    val file = File(dir, "img_${System.currentTimeMillis()}.jpg")
    FileOutputStream(file).use { source.compress(Bitmap.CompressFormat.JPEG, 90, it) }
    return file.absolutePath
  }

  fun loadImage(path: String): Bitmap? = BitmapFactory.decodeFile(path)

  fun send(text: String, imagePath: String? = null) {
    val trimmed = text.trim()
    if (trimmed.isEmpty() && imagePath == null) return
    if (_generating.value) return

    viewModelScope.launch {
      var conversationId = _activeConversationId.value
      if (conversationId == null) {
        val conversation = repo.createConversation(mode.value)
        conversationId = conversation.id
        _activeConversationId.value = conversation.id
      }
      val cid = conversationId

      repo.addMessage(cid, "user", trimmed, imagePath = imagePath)
      repo.maybeAutoTitle(cid, trimmed.ifEmpty { "Photo analysis" })

      if (!gemini.keyConfigured) {
        repo.addMessage(
          cid, "model",
          "Gemini isn't configured yet — add your GEMINI_API_KEY to .env " +
            "(AI Studio: Secrets panel) and rebuild. Your messages are saved " +
            "and this conversation will continue once the key is in.",
          error = true,
        )
        return@launch
      }

      _generating.value = true
      _streamingText.value = ""
      val accumulated = StringBuilder()
      var failed: String? = null
      try {
        val history = repo.messageList(cid)
          .dropLast(1) // the user message we just added is passed as the prompt
          .takeLast(20)
          .map { m ->
            HistoryTurn(
              role = if (m.role == "user") "user" else "model",
              text = m.text,
              imageBase64 = m.imagePath?.let { path ->
                loadImage(path)?.let { GeminiService.bitmapToBase64(it) }
              },
            )
          }
        val image = imagePath?.let { loadImage(it) }
        val currentMode = repo.conversation(cid)?.modeId?.let { AssistantMode.byId(it) } ?: mode.value

        gemini.streamChat(currentMode.systemInstruction, history, trimmed, image)
          .collect { delta ->
            accumulated.append(delta)
            _streamingText.value = accumulated.toString()
          }
      } catch (e: Exception) {
        failed = friendlyError(e)
      } finally {
        val finalText = accumulated.toString()
        val display = when {
          finalText.isNotBlank() && failed == null -> finalText
          finalText.isNotBlank() -> finalText + "\n\n⚠ " + failed
          else -> "⚠ " + (failed ?: "empty reply")
        }
        repo.addMessage(cid, "model", display, error = failed != null)
        _streamingText.value = null
        _generating.value = false
        pushSync(cid)
      }
    }
  }

  /** Pushes one conversation to Firestore when sync is on and available. */
  private fun pushSync(conversationId: String) {
    if (!cloudSyncEnabled.value) return
    viewModelScope.launch {
      try {
        val conversation = repo.conversation(conversationId) ?: return@launch
        sync.pushConversation(conversation, repo.messageList(conversationId))
        repo.markSynced(conversationId)
      } catch (e: Exception) {
        CloudSync.logSyncError(e)
      }
    }
  }

  /** Pull-merge from the cloud: union by conversation id, newer updatedAt wins. */
  fun pullSync() {
    if (!cloudSyncEnabled.value) return
    viewModelScope.launch {
      try {
        for ((cloudConversation, cloudMessages) in sync.pullConversations()) {
          val local = repo.conversation(cloudConversation.id)
          if (local == null || cloudConversation.updatedAt > local.updatedAt) {
            val dbDao = db.chatDao()
            dbDao.upsertConversation(cloudConversation.copy(lastSyncedAt = System.currentTimeMillis()))
            for (m in cloudMessages) dbDao.upsertMessage(m)
          }
        }
        // Push anything local that's newer or missing upstream.
        for (local in repo.conversationList()) {
          if (local.lastSyncedAt == null || local.updatedAt > local.lastSyncedAt!!) {
            pushSync(local.id)
          }
        }
      } catch (e: Exception) {
        _error.value = "Cloud sync failed — will retry on next launch"
        CloudSync.logSyncError(e)
      }
    }
  }

  companion object {
    fun friendlyError(e: Throwable): String {
      val msg = e.message ?: "unknown error"
      return when {
        e is GeminiService.MissingKeyException -> msg
        msg.contains("Unable to resolve host", true) ||
          msg.contains("Failed to connect", true) ||
          msg.contains("timeout", true) -> "No network connection."
        msg.contains("429", true) -> "Rate limited — wait a moment and try again."
        msg.contains("400", true) && msg.contains("API key", true) ->
          "The Gemini API key looks invalid — check .env."
        else -> msg.take(160)
      }
    }
  }
}
