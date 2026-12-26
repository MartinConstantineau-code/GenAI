package com.example.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.AddPhotoAlternate
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.Psychology
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.AlertDialog
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.example.data.AssistantMode
import com.example.data.db.MessageEntity
import java.io.File

/**
 * The main chat surface: streaming messages, image attach (gallery/camera),
 * composer, mode and settings access.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatScreen(
  viewModel: ChatViewModel,
  onOpenDrawer: () -> Unit,
) {
  val messages by viewModel.messages.collectAsState()
  val streaming by viewModel.streamingText.collectAsState()
  val generating by viewModel.generating.collectAsState()
  val mode by viewModel.mode.collectAsState()
  val error by viewModel.error.collectAsState()
  val listState = rememberLazyListState()
  val context = LocalContext.current

  var input by remember { mutableStateOf("") }
  var stagedImagePath by remember { mutableStateOf<String?>(null) }
  var stagedBitmap by remember { mutableStateOf<Bitmap?>(null) }
  var showSettings by remember { mutableStateOf(false) }
  var showModes by remember { mutableStateOf(false) }

  fun stage(bitmap: Bitmap) {
    stagedBitmap = bitmap
    stagedImagePath = viewModel.stageImage(bitmap)
  }

  val galleryLauncher = rememberLauncherForActivityResult(
    ActivityResultContracts.PickVisualMedia(),
  ) { uri: Uri? ->
    uri?.let {
      try {
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
          val source = ImageDecoder.createSource(context.contentResolver, it)
          ImageDecoder.decodeBitmap(source) { decoder, _, _ ->
            decoder.isMutableRequired = false
          }
        } else {
          context.contentResolver.openInputStream(it)?.use { input -> BitmapFactory.decodeStream(input) }
        }
        bitmap?.let(::stage)
      } catch (e: Exception) {
        // Unsupported/corrupt image — ignore quietly.
      }
    }
  }

  var cameraFile by remember { mutableStateOf<File?>(null) }
  val cameraLauncher = rememberLauncherForActivityResult(
    ActivityResultContracts.TakePicture(),
  ) { success ->
    if (success) {
      cameraFile?.let { file ->
        val bitmap = android.graphics.BitmapFactory.decodeFile(file.absolutePath)
        if (bitmap != null) stage(bitmap)
      }
    }
  }

  fun launchCamera() {
    val dir = File(context.cacheDir, "camera").apply { mkdirs() }
    val file = File(dir, "capture_${System.currentTimeMillis()}.jpg")
    cameraFile = file
    val uri = FileProvider.getUriForFile(context, context.packageName + ".fileprovider", file)
    cameraLauncher.launch(uri)
  }

  // Follow the stream as it grows.
  LaunchedEffect(messages.size, streaming) {
    if (messages.isNotEmpty() || streaming != null) {
      val count = messages.size + if (streaming != null) 1 else 0
      if (count > 0) listState.animateScrollToItem(count - 1)
    }
  }

  error?.let { err ->
    AlertDialog(
      onDismissRequest = { viewModel.clearError() },
      confirmButton = { TextButton(onClick = { viewModel.clearError() }) { Text("OK") } },
      text = { Text(err) },
    )
  }

  if (showModes) {
    ModePickerDialog(
      current = mode,
      onPick = {
        viewModel.setMode(it)
        showModes = false
      },
      onDismiss = { showModes = false },
    )
  }

  if (showSettings) {
    SettingsDialog(viewModel = viewModel, onDismiss = { showSettings = false })
  }

  Scaffold(
    topBar = {
      TopAppBar(
        title = { Text("GenAI Assistant") },
        navigationIcon = {
          IconButton(onClick = onOpenDrawer) {
            Icon(Icons.Default.Menu, contentDescription = "Conversations")
          }
        },
        actions = {
          IconButton(onClick = { showModes = true }) {
            Icon(Icons.Default.Psychology, contentDescription = "Assistant mode")
          }
          IconButton(onClick = { showSettings = true }) {
            Icon(Icons.Default.Settings, contentDescription = "Settings")
          }
        },
      )
    },
  ) { padding ->
    Column(
      modifier = Modifier
        .fillMaxSize()
        .padding(padding),
    ) {
      LazyColumn(
        state = listState,
        modifier = Modifier
          .weight(1f)
          .fillMaxWidth(),
        contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
      ) {
        if (messages.isEmpty() && streaming == null) {
          item {
            Column(
              modifier = Modifier
                .fillMaxWidth()
                .padding(top = 80.dp),
              horizontalAlignment = Alignment.CenterHorizontally,
            ) {
              Text("Ask anything.", style = MaterialTheme.typography.titleMedium)
              Spacer(Modifier.height(4.dp))
              Text(
                "Mode: ${mode.label} — tap the brain icon to change it",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
              )
            }
          }
        }
        items(messages, key = { it.id }) { message ->
          MessageBubble(message = message, viewModel = viewModel)
        }
        streaming?.let { partial ->
          item {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Start) {
              Surface(
                color = MaterialTheme.colorScheme.surfaceVariant,
                shape = RoundedCornerShape(16.dp, 16.dp, 16.dp, 4.dp),
                modifier = Modifier.widthIn(max = 300.dp),
              ) {
                if (partial.isEmpty()) {
                  Row(modifier = Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.size(8.dp))
                    Text("Thinking…", style = MaterialTheme.typography.bodySmall)
                  }
                } else {
                  SelectionContainer {
                    Text(partial, modifier = Modifier.padding(12.dp))
                  }
                }
              }
            }
          }
        }
      }

      // Staged image preview.
      stagedBitmap?.let { bitmap ->
        Row(modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp)) {
          Box {
            Image(
              bitmap = bitmap.asImageBitmap(),
              contentDescription = "Attached image",
              modifier = Modifier
                .size(72.dp)
                .clip(RoundedCornerShape(8.dp)),
              contentScale = ContentScale.Crop,
            )
            IconButton(
              onClick = {
                stagedBitmap = null
                stagedImagePath = null
              },
              modifier = Modifier
                .align(Alignment.TopEnd)
                .size(24.dp),
            ) {
              Icon(Icons.Default.Close, contentDescription = "Remove image", modifier = Modifier.size(16.dp))
            }
          }
        }
      }

      // Composer.
      Row(
        modifier = Modifier
          .fillMaxWidth()
          .padding(8.dp),
        verticalAlignment = Alignment.Bottom,
      ) {
        IconButton(onClick = {
          galleryLauncher.launch(
            PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
          )
        }) {
          Icon(Icons.Default.AddPhotoAlternate, contentDescription = "Attach photo")
        }
        IconButton(onClick = { launchCamera() }) {
          Icon(Icons.Default.CameraAlt, contentDescription = "Take photo")
        }
        OutlinedTextField(
          value = input,
          onValueChange = { input = it },
          modifier = Modifier
            .weight(1f)
            .heightIn(max = 130.dp),
          placeholder = { Text("Message") },
          maxLines = 5,
        )
        IconButton(
          onClick = {
            val text = input
            val imagePath = stagedImagePath
            if (text.isNotBlank() || imagePath != null) {
              viewModel.send(text, imagePath)
              input = ""
              stagedBitmap = null
              stagedImagePath = null
            }
          },
          enabled = !generating && (input.isNotBlank() || stagedImagePath != null),
        ) {
          Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "Send")
        }
      }
    }
  }
}

@Composable
fun MessageBubble(message: MessageEntity, viewModel: ChatViewModel) {
  val isUser = message.role == "user"
  Row(
    modifier = Modifier.fillMaxWidth(),
    horizontalArrangement = if (isUser) Arrangement.End else Arrangement.Start,
  ) {
    Surface(
      color = when {
        message.error -> MaterialTheme.colorScheme.errorContainer
        isUser -> MaterialTheme.colorScheme.primaryContainer
        else -> MaterialTheme.colorScheme.surfaceVariant
      },
      shape = if (isUser) {
        RoundedCornerShape(16.dp, 16.dp, 4.dp, 16.dp)
      } else {
        RoundedCornerShape(16.dp, 16.dp, 16.dp, 4.dp)
      },
      modifier = Modifier.widthIn(max = 300.dp),
    ) {
      Column(modifier = Modifier.padding(12.dp)) {
        message.imagePath?.let { path ->
          val bitmap = remember(path) { viewModel.loadImage(path) }
          bitmap?.let {
            Image(
              bitmap = it.asImageBitmap(),
              contentDescription = "Attached image",
              modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = 200.dp)
                .clip(RoundedCornerShape(8.dp)),
              contentScale = ContentScale.Crop,
            )
            Spacer(Modifier.height(6.dp))
          }
        }
        if (message.text.isNotEmpty()) {
          SelectionContainer {
            Text(message.text)
          }
        }
      }
    }
  }
}

@Composable
fun ModePickerDialog(
  current: AssistantMode,
  onPick: (AssistantMode) -> Unit,
  onDismiss: () -> Unit,
) {
  AlertDialog(
    onDismissRequest = onDismiss,
    title = { Text("Assistant mode") },
    text = {
      Column {
        AssistantMode.entries.forEach { m ->
          TextButton(
            onClick = { onPick(m) },
            modifier = Modifier.fillMaxWidth(),
          ) {
            Column(
              modifier = Modifier.fillMaxWidth(),
              horizontalAlignment = Alignment.Start,
            ) {
              Text(
                (if (m == current) "● " else "") + m.label,
                style = MaterialTheme.typography.titleSmall,
                color = if (m == current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
              )
              Text(m.tagline, style = MaterialTheme.typography.bodySmall)
            }
          }
        }
        Spacer(Modifier.height(4.dp))
        Text(
          "Applies to new conversations.",
          style = MaterialTheme.typography.bodySmall,
          color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
      }
    },
    confirmButton = { TextButton(onClick = onDismiss) { Text("Close") } },
  )
}
