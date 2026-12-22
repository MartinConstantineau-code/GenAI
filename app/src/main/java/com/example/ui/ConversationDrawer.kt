package com.example.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

/** The conversation list inside the navigation drawer. */
@Composable
fun ConversationDrawer(
  viewModel: ChatViewModel,
  onConversationOpened: () -> Unit,
) {
  val conversations by viewModel.conversations.collectAsState()
  val activeId by viewModel.activeConversationId.collectAsState()

  Column(modifier = Modifier.padding(8.dp)) {
    TextButton(
      onClick = {
        viewModel.newConversation()
        onConversationOpened()
      },
      modifier = Modifier.fillMaxWidth(),
    ) {
      Icon(Icons.Default.Add, contentDescription = null)
      Text("New conversation")
    }
    HorizontalDivider()
    LazyColumn {
      items(conversations, key = { it.id }) { conversation ->
        Row(
          modifier = Modifier
            .fillMaxWidth()
            .clickable {
              viewModel.openConversation(conversation.id)
              onConversationOpened()
            }
            .padding(vertical = 4.dp),
          verticalAlignment = Alignment.CenterVertically,
        ) {
          Column(modifier = Modifier.weight(1f)) {
            Text(
              conversation.title,
              maxLines = 1,
              overflow = TextOverflow.Ellipsis,
              style = MaterialTheme.typography.bodyLarge,
              color = if (conversation.id == activeId) {
                MaterialTheme.colorScheme.primary
              } else {
                MaterialTheme.colorScheme.onSurface
              },
            )
          }
          IconButton(onClick = { viewModel.deleteConversation(conversation.id) }) {
            Icon(
              Icons.Default.Delete,
              contentDescription = "Delete conversation",
              tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
          }
        }
      }
      if (conversations.isEmpty()) {
        item {
          Spacer(Modifier.height(16.dp))
          Text(
            "No conversations yet",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(8.dp),
          )
        }
      }
    }
  }
}
