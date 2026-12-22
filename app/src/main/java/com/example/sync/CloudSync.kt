package com.example.sync

import android.content.Context
import android.util.Log
import com.example.data.db.ConversationEntity
import com.example.data.db.MessageEntity
import com.google.firebase.FirebaseApp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.tasks.await

/**
 * Cloud-synced conversation history through Firestore.
 *
 * Requires a google-services.json in app/ and a signed-in user — when either
 * is missing the sync is inert and the app is fully functional locally.
 * Layout: users/{uid}/conversations/{id} with a messages subcollection.
 */
class CloudSync(private val context: Context) {

  enum class Availability { READY, NO_FIREBASE_CONFIG, NOT_SIGNED_IN }

  fun availability(): Availability {
    val apps = try {
      FirebaseApp.getApps(context)
    } catch (e: Exception) {
      emptyList()
    }
    if (apps.isEmpty()) return Availability.NO_FIREBASE_CONFIG
    val user = try {
      FirebaseAuth.getInstance().currentUser
    } catch (e: Exception) {
      null
    }
    return if (user == null) Availability.NOT_SIGNED_IN else Availability.READY
  }

  val signedInEmail: String?
    get() = try {
      FirebaseAuth.getInstance().currentUser?.email
    } catch (_: Exception) {
      null
    }

  suspend fun signOut() {
    try {
      FirebaseAuth.getInstance().signOut()
    } catch (_: Exception) {
    }
  }

  /** Pushes one conversation and its messages. Last-write-wins per document;
   *  intended as a personal sync, not collaboration. */
  suspend fun pushConversation(conversation: ConversationEntity, messages: List<MessageEntity>) {
    if (availability() != Availability.READY) return
    val uid = FirebaseAuth.getInstance().currentUser!!.uid
    val db = FirebaseFirestore.getInstance()
    val ref = db.collection("users").document(uid)
      .collection("conversations").document(conversation.id)

    val data = hashMapOf(
      "title" to conversation.title,
      "modeId" to conversation.modeId,
      "createdAt" to conversation.createdAt,
      "updatedAt" to conversation.updatedAt,
      "deleted" to conversation.deleted,
    )
    ref.set(data).await()

    val batch = db.batch()
    for (message in messages) {
      val mref = ref.collection("messages").document(message.id)
      batch.set(
        mref,
        hashMapOf(
          "role" to message.role,
          "text" to message.text,
          "createdAt" to message.createdAt,
          "error" to message.error,
          // Images stay local — their paths are meaningless across devices.
        ),
      )
    }
    batch.commit().await()
  }

  /** Pulls all cloud conversations; returns pairs the caller merges into Room. */
  suspend fun pullConversations(): List<Pair<ConversationEntity, List<MessageEntity>>> {
    if (availability() != Availability.READY) return emptyList()
    val uid = FirebaseAuth.getInstance().currentUser!!.uid
    val ref = FirebaseFirestore.getInstance()
      .collection("users").document(uid).collection("conversations")
    val snapshot = ref.get().await()
    val out = mutableListOf<Pair<ConversationEntity, List<MessageEntity>>>()
    for (doc in snapshot.documents) {
      val conversation = ConversationEntity(
        id = doc.id,
        title = doc.getString("title") ?: "Conversation",
        modeId = doc.getString("modeId") ?: "general",
        createdAt = doc.getLong("createdAt") ?: 0L,
        updatedAt = doc.getLong("updatedAt") ?: 0L,
        deleted = doc.getBoolean("deleted") ?: false,
      )
      val messages = doc.reference.collection("messages").get().await().documents.map { m ->
        MessageEntity(
          id = m.id,
          conversationId = doc.id,
          role = m.getString("role") ?: "user",
          text = m.getString("text") ?: "",
          createdAt = m.getLong("createdAt") ?: 0L,
          error = m.getBoolean("error") ?: false,
        )
      }
      out.add(conversation to messages)
    }
    return out
  }

  companion object {
    private const val TAG = "CloudSync"

    fun logSyncError(e: Exception) {
      Log.w(TAG, "sync failed: ${e.message}")
    }
  }
}
