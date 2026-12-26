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
import com.example.data.backup.GenAiBackupRepository
import com.example.data.db.AppDatabase
import com.example.data.db.ConversationEntity
import com.example.data.db.MessageEntity
import com.example.ondevice.MODEL_PRESETS
import com.example.ondevice.OnDeviceEngine
import com.example.ondevice.HistoryTurn as LocalHistoryTurn
import com.example.sync.CloudSync
import java.io.File
import java.io.FileOutputStream
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

data class LocalModelUiState(
  val presetLabel: String,
  val downloaded: Boolean,
  val downloading: Boolean = false,
  val progress: Float? = null,
  val error: String? = null,
  val canResume: Boolean = false,
)

@OptIn(ExperimentalCoroutinesApi::class)
class ChatViewModel(application: Application) : AndroidViewModel(application) {

  private val db = AppDatabase.get(application)
  private val repo = ChatRepository(db)
  private val settings = SettingsRepository(application)
  private val gemini = GeminiService()
  private val onDevice = OnDeviceEngine(application)
  private val sync = CloudSync(application)
  internal val backupRepository = GenAiBackupRepository(db, settings, application.filesDir)

  val conversations: StateFlow<List<ConversationEntity>> =
    repo.conversations().stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), emptyList())

  val mode: StateFlow<AssistantMode> =
    settings.mode.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), AssistantMode.GENERAL)

  val cloudSyncEnabled: StateFlow<Boolean> =
    settings.cloudSyncEnabled.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), false)

  val preferLocalAi: StateFlow<Boolean> =
    settings.preferLocalAi.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5000), true)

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

  private val _localModelState = MutableStateFlow(currentLocalModelState())
  val localModelState: StateFlow<LocalModelUiState> = _localModelState.asStateFlow()
  private var downloadJob: Job? = null

  val keyConfigured: Boolean get() = gemini.keyConfigured

  init {
    refreshLocalModelState()
  }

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

  fun setPreferLocalAi(enabled: Boolean) {
    viewModelScope.launch { settings.setPreferLocalAi(enabled) }
  }

  private fun currentLocalModelState(
    downloading: Boolean = false,
    progress: Float? = null,
    error: String? = null,
  ): LocalModelUiState {
    val preset = MODEL_PRESETS.first()
    val partial = File(onDevice.modelsDir(), preset.fileName + ".part")
    return LocalModelUiState(
      presetLabel = preset.label,
      downloaded = onDevice.downloadedPreset() != null,
      downloading = downloading,
      progress = progress,
      error = error,
      canResume = onDevice.downloadedPreset() == null && partial.exists() && partial.length() > 0,
    )
  }

  fun refreshLocalModelState() {
    _localModelState.value = currentLocalModelState()
  }

  fun downloadLocalModel() {
    if (_localModelState.value.downloading || onDevice.downloadedPreset() != null) return
    val preset = MODEL_PRESETS.first()
    var job: Job? = null
    job = viewModelScope.launch {
      try {
        val partial = File(onDevice.modelsDir(), preset.fileName + ".part")
        val initialProgress = if (partial.exists()) {
          (partial.length().toFloat() / preset.expectedBytes).coerceIn(0f, 1f)
        } else {
          0f
        }
        _localModelState.value = currentLocalModelState(downloading = true, progress = initialProgress)
        val result = onDevice.download(preset) { progress ->
          _localModelState.value = currentLocalModelState(downloading = true, progress = progress)
        }
        if (!isActive) return@launch
        _localModelState.value = if (result.isSuccess) {
          currentLocalModelState()
        } else {
          currentLocalModelState(error = friendlyError(result.exceptionOrNull() ?: Exception("download failed")))
        }
      } finally {
        if (downloadJob === job) downloadJob = null
      }
    }
    downloadJob = job
  }

  fun cancelLocalModelDownload() {
    downloadJob?.cancel()
    onDevice.cancelDownload()
    downloadJob = null
    val partial = File(onDevice.modelsDir(), MODEL_PRESETS.first().fileName + ".part")
    _localModelState.value = currentLocalModelState(
      error = if (partial.exists() && partial.length() > 0) {
        "Download cancelled — the partial file is kept so it can resume."
      } else {
        "Download cancelled."
      }
    )
  }

  fun deleteLocalModel() {
    onDevice.downloadedPreset()?.let { onDevice.deleteModel(it) }
    refreshLocalModelState()
  }

  fun discardPartialModelDownload() {
    onDevice.deletePartialDownload(MODEL_PRESETS.first())
    refreshLocalModelState()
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

      _generating.value = true
      _streamingText.value = ""
      val accumulated = StringBuilder()
      var failure: String? = null

      try {
        val storedHistory = repo.messageList(cid)
          .dropLast(1) // the user message we just added is passed as the prompt
          .takeLast(20)
        val cloudHistory = storedHistory.map { m ->
          HistoryTurn(
            role = if (m.role == "user") "user" else "model",
            text = m.text,
            imageBase64 = m.imagePath?.let { path ->
              loadImage(path)?.let { GeminiService.bitmapToBase64(it) }
            },
          )
        }
        val localHistory = storedHistory.map { m ->
          LocalHistoryTurn(
            role = if (m.role == "user") "user" else "model",
            text = m.text,
            imagePath = m.imagePath,
          )
        }
        val image = imagePath?.let { loadImage(it) }
        val currentMode = repo.conversation(cid)?.modeId?.let { AssistantMode.byId(it) } ?: mode.value

        /** Returns true when any model text was emitted. A late stream error after partial
         * output still counts as produced so we do not duplicate the answer in a fallback. */
        suspend fun runCloudGeneration(): Boolean {
          var emitted = false
          val error = try {
            gemini.streamChat(currentMode.systemInstruction, cloudHistory, trimmed, image)
              .collect { delta ->
                emitted = true
                accumulated.append(delta)
                _streamingText.value = accumulated.toString()
              }
            null
          } catch (e: Exception) {
            friendlyError(e)
          }
          if (error != null) failure = error
          return emitted || error == null
        }

        /** LiteRT-LM emits cumulative snapshots rather than deltas. */
        suspend fun runLocalGeneration(modelPath: String): Boolean {
          var emitted = false
          val error = try {
            onDevice.streamChat(
              modelPath = modelPath,
              systemInstruction = currentMode.systemInstruction,
              history = localHistory,
              prompt = trimmed,
              imagePath = imagePath,
            )
              .collect { snapshot ->
                emitted = true
                accumulated.clear()
                accumulated.append(snapshot)
                _streamingText.value = snapshot
              }
            null
          } catch (e: Exception) {
            friendlyError(e)
          }
          if (error != null) failure = error
          return emitted || error == null
        }

        val localPreset = onDevice.downloadedPreset()
        val canUseLocal = localPreset != null
        val preferLocal = preferLocalAi.value
        var produced = false

        if (canUseLocal && preferLocal) {
          produced = runLocalGeneration(File(onDevice.modelsDir(), localPreset.fileName).absolutePath)
          if (!produced && gemini.keyConfigured) {
            failure = null
            produced = runCloudGeneration()
            if (produced) _error.value = "On-device AI unavailable — used Gemini cloud fallback"
          }
        } else if (gemini.keyConfigured) {
          produced = runCloudGeneration()
          if (!produced && canUseLocal) {
            failure = null
            produced = runLocalGeneration(File(onDevice.modelsDir(), localPreset.fileName).absolutePath)
            if (produced) _error.value = "Gemini unavailable — used on-device AI fallback"
          }
        }

        if (!produced && failure == null) {
          failure = when {
            image != null && !canUseLocal && !gemini.keyConfigured ->
              "Photo analysis needs the local model or the cloud Gemini fallback. Download the local model in Settings, or add GEMINI_API_KEY to .env and rebuild."
            canUseLocal && !preferLocal && !gemini.keyConfigured ->
              "Gemini isn't configured. Turn on-device AI back on in Settings, or add GEMINI_API_KEY to .env."
            else ->
              "On-device AI isn't downloaded yet. Open Settings and download the local model, or add GEMINI_API_KEY to .env for cloud fallback."
          }
        }
      } catch (e: Exception) {
        failure = friendlyError(e)
      } finally {
        val finalText = accumulated.toString()
        val display = when {
          finalText.isNotBlank() && failure == null -> finalText
          finalText.isNotBlank() -> finalText + "\n\n⚠ " + failure
          else -> "⚠ " + (failure ?: "empty reply")
        }
        repo.addMessage(cid, "model", display, error = failure != null)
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
