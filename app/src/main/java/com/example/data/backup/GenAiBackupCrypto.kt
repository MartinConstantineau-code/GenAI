package com.example.data.backup

import android.util.Base64
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** Passphrase-encrypted export envelope using PBKDF2-HMAC-SHA256 and AES-256-GCM. */
object GenAiBackupCrypto {
  private const val PREFIX_V2 = "genai-enc-v2"
  private const val ITERATIONS_V2 = 600_000
  private const val MIN_ITERATIONS = 100_000
  private const val MAX_ITERATIONS = 2_000_000
  private const val SALT_BYTES = 16
  private const val IV_BYTES = 12
  private const val TAG_BITS = 128

  private val random = SecureRandom()

  fun isEncryptedBackup(payload: String): Boolean = payload.startsWith("$PREFIX_V2.")

  fun encrypt(plaintext: String, passphrase: CharArray): String {
    require(passphrase.size >= 12) { "Backup passphrase must be at least 12 characters." }
    val salt = ByteArray(SALT_BYTES).also(random::nextBytes)
    val iv = ByteArray(IV_BYTES).also(random::nextBytes)
    val ciphertext = cipher(Cipher.ENCRYPT_MODE, passphrase, salt, ITERATIONS_V2, iv)
      .doFinal(plaintext.toByteArray(Charsets.UTF_8))
    return listOf(
      PREFIX_V2,
      ITERATIONS_V2.toString(),
      encode(salt),
      encode(iv),
      encode(ciphertext),
    ).joinToString(".")
  }

  fun decrypt(payload: String, passphrase: CharArray): String? {
    if (!isEncryptedBackup(payload)) return null
    val parts = payload.trim().split('.')
    if (parts.size != 5) return null
    return try {
      val iterations = parts[1].toInt()
      if (iterations < MIN_ITERATIONS || iterations > MAX_ITERATIONS) return null
      val salt = decode(parts[2])
      val iv = decode(parts[3])
      val ciphertext = decode(parts[4])
      if (salt.size != SALT_BYTES || iv.size != IV_BYTES) return null
      val plain = cipher(Cipher.DECRYPT_MODE, passphrase, salt, iterations, iv).doFinal(ciphertext)
      String(plain, Charsets.UTF_8)
    } catch (_: Exception) {
      null
    }
  }

  private fun cipher(
    mode: Int,
    passphrase: CharArray,
    salt: ByteArray,
    iterations: Int,
    iv: ByteArray,
  ): Cipher {
    val spec = PBEKeySpec(passphrase, salt, iterations, 256)
    val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
    val keyBytes = factory.generateSecret(spec).encoded
    spec.clearPassword()
    return Cipher.getInstance("AES/GCM/NoPadding").apply {
      init(mode, SecretKeySpec(keyBytes, "AES"), GCMParameterSpec(TAG_BITS, iv))
    }
  }

  private fun encode(value: ByteArray): String = Base64.encodeToString(value, Base64.NO_WRAP)
  private fun decode(value: String): ByteArray = Base64.decode(value, Base64.DEFAULT)
}
