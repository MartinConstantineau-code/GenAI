package com.example.data

import android.content.Context
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

private val Context.dataStore by preferencesDataStore(name = "settings")

class SettingsRepository(private val context: Context) {
  private val modeKey = stringPreferencesKey("assistant_mode")
  private val cloudSyncKey = booleanPreferencesKey("cloud_sync_enabled")

  val mode: Flow<AssistantMode> = context.dataStore.data.map { prefs ->
    AssistantMode.byId(prefs[modeKey])
  }

  val cloudSyncEnabled: Flow<Boolean> = context.dataStore.data.map { prefs ->
    prefs[cloudSyncKey] ?: false
  }

  suspend fun setMode(mode: AssistantMode) {
    context.dataStore.edit { it[modeKey] = mode.id }
  }

  suspend fun setCloudSyncEnabled(enabled: Boolean) {
    context.dataStore.edit { it[cloudSyncKey] = enabled }
  }
}
