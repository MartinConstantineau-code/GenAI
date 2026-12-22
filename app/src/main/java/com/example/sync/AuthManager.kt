package com.example.sync

import android.content.Context
import androidx.credentials.CredentialManager
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialException
import com.google.android.libraries.identity.googleid.GetGoogleIdOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.GoogleAuthProvider
import kotlinx.coroutines.tasks.await

/**
 * Google sign-in through Credential Manager → Firebase Auth.
 * Only meaningful with a google-services.json present; every entry point
 * degrades to a no-op error state otherwise.
 */
class AuthManager(private val context: Context) {

  sealed class Result {
    object Success : Result()
    data class Failure(val message: String) : Result()
  }

  /**
   * Runs the Google sign-in flow. [serverClientId] is the Firebase project's
   * web client ID — read from the google-services resources when available.
   */
  suspend fun signIn(activity: android.app.Activity, serverClientId: String): Result {
    return try {
      val googleIdOption = GetGoogleIdOption.Builder()
        .setFilterByAuthorizedAccounts(false)
        .setServerClientId(serverClientId)
        .setAutoSelectEnabled(false)
        .build()
      val request = GetCredentialRequest.Builder()
        .addCredentialOption(googleIdOption)
        .build()
      val response = CredentialManager.create(activity).getCredential(activity, request)
      val credential = GoogleIdTokenCredential.createFrom(response.credential.data)
      val firebaseCredential = GoogleAuthProvider.getCredential(credential.idToken, null)
      FirebaseAuth.getInstance().signInWithCredential(firebaseCredential).await()
      Result.Success
    } catch (e: GetCredentialException) {
      Result.Failure(e.message ?: "sign-in cancelled")
    } catch (e: Exception) {
      Result.Failure(e.message ?: "sign-in failed")
    }
  }

  /** Reads the web client id the google-services plugin generates as a
   *  string resource; null when Firebase isn't configured. */
  fun defaultWebClientId(): String? {
    return try {
      val id = context.resources.getIdentifier("default_web_client_id", "string", context.packageName)
      if (id == 0) null else context.getString(id).takeIf { it.isNotBlank() }
    } catch (_: Exception) {
      null
    }
  }
}
