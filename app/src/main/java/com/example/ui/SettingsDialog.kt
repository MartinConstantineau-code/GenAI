package com.example.ui

import android.app.Activity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.example.sync.AuthManager
import com.example.sync.CloudSync
import kotlinx.coroutines.launch

/**
 * Settings: cloud sync toggle, Google sign-in, key/configuration status.
 * Deliberately compact — the app is chat-first.
 */
@Composable
fun SettingsDialog(viewModel: ChatViewModel, onDismiss: () -> Unit) {
  val context = LocalContext.current
  val scope = rememberCoroutineScope()
  val cloudSyncEnabled by viewModel.cloudSyncEnabled.collectAsState()
  val preferLocalAi by viewModel.preferLocalAi.collectAsState()
  val localModelState by viewModel.localModelState.collectAsState()
  var signingIn by remember { mutableStateOf(false) }
  var signInMessage by remember { mutableStateOf<String?>(null) }

  val availability = viewModel.syncAvailability()
  val email = viewModel.signedInEmail()

  AlertDialog(
    onDismissRequest = onDismiss,
    title = { Text("Settings") },
    text = {
      Column(modifier = Modifier.verticalScroll(rememberScrollState())) {
        // On-device model and routing preference.
        Row(
          modifier = Modifier.fillMaxWidth(),
          verticalAlignment = Alignment.CenterVertically,
        ) {
          Column(modifier = Modifier.weight(1f)) {
            Text("On-device AI first", style = MaterialTheme.typography.titleSmall)
            Text(
              localModelState.presetLabel,
              style = MaterialTheme.typography.bodySmall,
              color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
          }
          Switch(
            checked = preferLocalAi,
            onCheckedChange = { viewModel.setPreferLocalAi(it) },
          )
        }
        Text(
          when {
            localModelState.downloading ->
              "Downloading on-device model — ${((localModelState.progress ?: 0f) * 100).toInt()}%"
            localModelState.downloaded -> "Local model installed. Text and photo chat work without network."
            localModelState.canResume -> "Partial download saved. Resume it, or discard it to free storage."
            else -> "Download once (~1.7 GB) for offline text and photo chat. Gemini remains the cloud fallback."
          },
          style = MaterialTheme.typography.bodySmall,
          color = if (localModelState.downloaded) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (localModelState.downloading) {
          LinearProgressIndicator(
            progress = { localModelState.progress ?: 0f },
            modifier = Modifier.fillMaxWidth(),
          )
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
          TextButton(
            onClick = {
              if (localModelState.downloaded) viewModel.deleteLocalModel() else viewModel.downloadLocalModel()
            },
            enabled = !localModelState.downloading,
          ) {
            Text(
              when {
                localModelState.downloading -> "Downloading…"
                localModelState.downloaded -> "Remove local model"
                localModelState.canResume -> "Resume download"
                else -> "Download local model"
              }
            )
          }
          if (localModelState.downloading) {
            TextButton(onClick = { viewModel.cancelLocalModelDownload() }) {
              Text("Cancel")
            }
          } else if (localModelState.canResume) {
            TextButton(onClick = { viewModel.discardPartialModelDownload() }) {
              Text("Discard partial")
            }
          }
        }
        localModelState.error?.let {
          Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }

        Spacer(Modifier.height(16.dp))

        // Gemini key status.
        Row(verticalAlignment = Alignment.CenterVertically) {
          Text(
            if (viewModel.keyConfigured) "● Gemini cloud fallback configured" else "● No Gemini cloud fallback key",
            color = if (viewModel.keyConfigured) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.bodyMedium,
          )
        }
        if (!viewModel.keyConfigured) {
          Text(
            "Optional fallback: add GEMINI_API_KEY to .env (AI Studio injects it from the Secrets panel) and rebuild.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
          )
        }

        Spacer(Modifier.height(16.dp))

        // Cloud sync.
        Row(
          modifier = Modifier.fillMaxWidth(),
          verticalAlignment = Alignment.CenterVertically,
        ) {
          Column(modifier = Modifier.weight(1f)) {
            Text("Cloud sync", style = MaterialTheme.typography.titleSmall)
            Text(
              when (availability) {
                CloudSync.Availability.READY ->
                  if (email != null) "Signed in as $email" else "Ready"
                CloudSync.Availability.NO_FIREBASE_CONFIG ->
                  "Needs google-services.json in app/ — see README"
                CloudSync.Availability.NOT_SIGNED_IN ->
                  "Sign in with Google to enable"
              },
              style = MaterialTheme.typography.bodySmall,
              color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
          }
          Switch(
            checked = cloudSyncEnabled && availability == CloudSync.Availability.READY,
            enabled = availability == CloudSync.Availability.READY,
            onCheckedChange = { enabled ->
              viewModel.setCloudSyncEnabled(enabled)
              if (enabled) viewModel.pullSync()
            },
          )
        }

        if (availability == CloudSync.Availability.NOT_SIGNED_IN) {
          Spacer(Modifier.height(8.dp))
          TextButton(
            onClick = {
              val activity = context as? Activity ?: return@TextButton
              val auth = AuthManager(context)
              val clientId = auth.defaultWebClientId()
              if (clientId == null) {
                signInMessage = "Missing web client id — check google-services.json"
                return@TextButton
              }
              signingIn = true
              scope.launch {
                val result = auth.signIn(activity, clientId)
                signingIn = false
                signInMessage = when (result) {
                  is AuthManager.Result.Success -> "Signed in"
                  is AuthManager.Result.Failure -> result.message
                }
              }
            },
            enabled = !signingIn,
          ) {
            Text(if (signingIn) "Signing in…" else "Sign in with Google")
          }
        }

        signInMessage?.let {
          Text(it, style = MaterialTheme.typography.bodySmall)
        }

        Spacer(Modifier.height(16.dp))
        GenAiBackupSection(backupRepository = viewModel.backupRepository)
      }
    },
    confirmButton = { TextButton(onClick = onDismiss) { Text("Close") } },
  )
}
