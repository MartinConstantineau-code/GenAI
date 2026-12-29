package com.example.data

import android.content.Context
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

private val Context.dataStore by preferencesDataStore(name = "settings")

class SettingsRepository(private val context: Context) {
  private val modeKey = stringPreferencesKey("assistant_mode")
  private val cloudSyncKey = booleanPreferencesKey("cloud_sync_enabled")
  private val preferLocalAiKey = booleanPreferencesKey("prefer_local_ai")

  val mode: Flow<AssistantMode> = context.dataStore.data.map { prefs ->
    AssistantMode.byId(prefs[modeKey])
  }

  val cloudSyncEnabled: Flow<Boolean> = context.dataStore.data.map { prefs ->
    prefs[cloudSyncKey] ?: false
  }

  /** On-device inference is the default; Gemini remains the fallback when local
   * inference is unavailable or cannot complete. */
  val preferLocalAi: Flow<Boolean> = context.dataStore.data.map { prefs ->
    prefs[preferLocalAiKey] ?: true
  }

  suspend fun setMode(mode: AssistantMode) {
    context.dataStore.edit { it[modeKey] = mode.id }
  }

  suspend fun setCloudSyncEnabled(enabled: Boolean) {
    context.dataStore.edit { it[cloudSyncKey] = enabled }
  }

  suspend fun setPreferLocalAi(enabled: Boolean) {
    context.dataStore.edit { it[preferLocalAiKey] = enabled }
  }

  suspend fun collectBackupSettings(): GenAiBackupSettings {
    val prefs = context.dataStore.data.first()
    return GenAiBackupSettings(
      modeId = prefs[modeKey] ?: AssistantMode.GENERAL.id,
      cloudSyncEnabled = prefs[cloudSyncKey] ?: false,
      preferLocalAi = prefs[preferLocalAiKey] ?: true,
    )
  }

  suspend fun restoreBackupSettings(settings: GenAiBackupSettings) {
    context.dataStore.edit { prefs ->
      prefs[modeKey] = settings.modeId
      // Sync credentials are never portable backup contents. Re-enable sync explicitly after restore.
      prefs[cloudSyncKey] = false
      prefs[preferLocalAiKey] = settings.preferLocalAi
    }
  }
}
