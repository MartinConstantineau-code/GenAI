package com.example.ui

import android.app.Activity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.AlertDialog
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
  var signingIn by remember { mutableStateOf(false) }
  var signInMessage by remember { mutableStateOf<String?>(null) }

  val availability = viewModel.syncAvailability()
  val email = viewModel.signedInEmail()

  AlertDialog(
    onDismissRequest = onDismiss,
    title = { Text("Settings") },
    text = {
      Column {
        // Gemini key status.
        Row(verticalAlignment = Alignment.CenterVertically) {
          Text(
            if (viewModel.keyConfigured) "● Gemini API key configured" else "● No Gemini API key",
            color = if (viewModel.keyConfigured) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.bodyMedium,
          )
        }
        if (!viewModel.keyConfigured) {
          Text(
            "Add GEMINI_API_KEY to .env (AI Studio injects it from the Secrets panel) and rebuild.",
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
      }
    },
    confirmButton = { TextButton(onClick = onDismiss) { Text("Close") } },
  )
}
