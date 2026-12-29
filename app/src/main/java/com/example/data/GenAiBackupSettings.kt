package com.example.data

/** Portable, non-secret preferences included in an encrypted local backup. */
data class GenAiBackupSettings(
  val modeId: String,
  val cloudSyncEnabled: Boolean,
  val preferLocalAi: Boolean,
)
