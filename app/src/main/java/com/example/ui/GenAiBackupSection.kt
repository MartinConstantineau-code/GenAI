package com.example.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.Button
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.example.data.backup.BackupValidationException
import com.example.data.backup.GenAiBackupRepository
import com.example.data.backup.GenAiLocalBackupCodec
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun GenAiBackupSection(backupRepository: GenAiBackupRepository) {
  val context = LocalContext.current
  val scope = rememberCoroutineScope()
  var exportPassphrase by remember { mutableStateOf("") }
  var exportConfirm by remember { mutableStateOf("") }
  var restorePassphrase by remember { mutableStateOf("") }
  var pendingExportPassphrase by remember { mutableStateOf<CharArray?>(null) }
  var pendingRestorePassphrase by remember { mutableStateOf<CharArray?>(null) }
  var busyAction by remember { mutableStateOf<String?>(null) }
  var message by remember { mutableStateOf<String?>(null) }
  var error by remember { mutableStateOf<String?>(null) }

  fun clearExportFields() {
    exportPassphrase = ""
    exportConfirm = ""
  }

  val createFile = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri: Uri? ->
    val secret = pendingExportPassphrase
    pendingExportPassphrase = null
    if (uri == null || secret == null) {
      secret?.fill('\u0000')
      busyAction = null
    } else {
      scope.launch {
        try {
          val encrypted = withContext(Dispatchers.Default) {
            val backup = backupRepository.collect()
            GenAiLocalBackupCodec.encrypt(backup, secret)
          }
          withContext(Dispatchers.IO) {
            requireNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { output ->
              output.write(encrypted.toByteArray(Charsets.US_ASCII))
            }
          }
          message = "Encrypted backup saved."
          error = null
        } catch (cancelled: CancellationException) {
          throw cancelled
        } catch (invalid: BackupValidationException) {
          error = invalid.message ?: "Backup contents are invalid."
          message = null
        } catch (_: Exception) {
          error = "Could not save the backup file."
          message = null
        } finally {
          secret.fill('\u0000')
          busyAction = null
        }
      }
    }
  }

  val openFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
    val secret = pendingRestorePassphrase
    pendingRestorePassphrase = null
    if (uri == null || secret == null) {
      secret?.fill('\u0000')
      busyAction = null
    } else {
      scope.launch {
        try {
          val encrypted = withContext(Dispatchers.IO) {
            requireNotNull(context.contentResolver.openInputStream(uri)).use { input ->
              readBounded(input, GenAiLocalBackupCodec.MAX_FILE_CHARS * 2)
            }
          }
          val backup = withContext(Dispatchers.Default) {
            GenAiLocalBackupCodec.decrypt(encrypted, secret)
          }
          val summary = backupRepository.restore(backup)
          val added = pluralCount(summary.restoredRows, "row added", "rows added")
          val kept = pluralCount(summary.existingRowsKept, "existing row kept", "existing rows kept")
          message = "Backup restored: $added, $kept."
          error = null
        } catch (cancelled: CancellationException) {
          throw cancelled
        } catch (invalid: BackupValidationException) {
          error = invalid.message ?: "Backup file is invalid."
          message = null
        } catch (_: Exception) {
          error = "Could not restore this backup."
          message = null
        } finally {
          secret.fill('\u0000')
          busyAction = null
        }
      }
    }
  }

  Column(modifier = Modifier.fillMaxWidth()) {
    Text("Encrypted backup", style = MaterialTheme.typography.titleSmall)
    Spacer(Modifier.height(4.dp))
    Text(
      "Save a passphrase-encrypted copy of conversations, messages, image attachments and non-secret settings. Sync credentials and the downloaded AI model are excluded; cloud sync stays off until you explicitly re-enable it.",
      style = MaterialTheme.typography.bodySmall,
      color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    if (busyAction != null) {
      Spacer(Modifier.height(6.dp))
      LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
    }
    message?.let {
      Spacer(Modifier.height(6.dp))
      Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
    }
    error?.let {
      Spacer(Modifier.height(6.dp))
      Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
    }
    Spacer(Modifier.height(8.dp))
    OutlinedTextField(
      value = exportPassphrase,
      onValueChange = {
        exportPassphrase = it
        error = null
      },
      label = { Text("Backup passphrase (12+ characters)") },
      visualTransformation = PasswordVisualTransformation(),
      singleLine = true,
      enabled = busyAction == null,
      modifier = Modifier.fillMaxWidth(),
    )
    OutlinedTextField(
      value = exportConfirm,
      onValueChange = {
        exportConfirm = it
        error = null
      },
      label = { Text("Repeat backup passphrase") },
      visualTransformation = PasswordVisualTransformation(),
      singleLine = true,
      enabled = busyAction == null,
      modifier = Modifier.fillMaxWidth(),
    )
    Spacer(Modifier.height(6.dp))
    Button(
      onClick = {
        when {
          exportPassphrase.length < 12 -> error = "Use at least 12 characters for the backup passphrase."
          exportPassphrase != exportConfirm -> error = "Backup passphrases do not match."
          else -> {
            pendingExportPassphrase = exportPassphrase.toCharArray()
            clearExportFields()
            error = null
            message = null
            busyAction = "export"
            createFile.launch("genai-backup-${SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())}.json")
          }
        }
      },
      enabled = busyAction == null,
      modifier = Modifier.fillMaxWidth(),
    ) {
      Text(if (busyAction == "export") "Preparing encrypted backup…" else "Create encrypted backup")
    }
    Spacer(Modifier.height(12.dp))
    OutlinedTextField(
      value = restorePassphrase,
      onValueChange = {
        restorePassphrase = it
        error = null
      },
      label = { Text("Passphrase for backup to restore") },
      visualTransformation = PasswordVisualTransformation(),
      singleLine = true,
      enabled = busyAction == null,
      modifier = Modifier.fillMaxWidth(),
    )
    Spacer(Modifier.height(6.dp))
    Button(
      onClick = {
        if (restorePassphrase.length < 12) {
          error = "Enter the backup passphrase."
        } else {
          pendingRestorePassphrase = restorePassphrase.toCharArray()
          restorePassphrase = ""
          error = null
          message = null
          busyAction = "restore"
          openFile.launch(arrayOf("*/*"))
        }
      },
      enabled = busyAction == null,
      modifier = Modifier.fillMaxWidth(),
    ) {
      Text(if (busyAction == "restore") "Restoring backup…" else "Open backup to restore")
    }
    Spacer(Modifier.height(6.dp))
    Text(
      "Restore is non-destructive: missing rows are added, identical rows are kept, and a conflicting row refuses the whole database restore.",
      style = MaterialTheme.typography.bodySmall,
      color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
  }
}

private fun pluralCount(count: Int, singular: String, plural: String): String =
  if (count == 1) "1 $singular" else "$count $plural"

private fun readBounded(input: InputStream, maxBytes: Int): String {
  val output = ByteArrayOutputStream()
  val buffer = ByteArray(16 * 1024)
  while (true) {
    val read = input.read(buffer)
    if (read < 0) break
    if (output.size() + read > maxBytes) throw BackupValidationException("Backup file is too large.")
    output.write(buffer, 0, read)
  }
  return output.toString(Charsets.UTF_8.name())
}
